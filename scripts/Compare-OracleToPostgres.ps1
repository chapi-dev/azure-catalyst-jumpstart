<#
.SYNOPSIS
    Side-by-side check: runs TimeClock's business logic in Oracle and in PostgreSQL on the same migrated data
    (chapter 13) and compares the results value by value.

.DESCRIPTION
    Read-only on both sides. The source is frozen (Start-OracleDataCutover.ps1) and the data was copied by DMS, so
    any difference comes from the conversion, not from the data. Compared, for every employee:
      - week_minutes on three dates; can_work_shift for the M, E and N shifts on two dates;
      - shift_for over eight consecutive days (the rotation);
    and the CONNECT BY view v_org_tree and the weekly view v_employee_week (hierarchy, aggregates).
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $OracleGuestIp = '192.168.100.32',
    [string[]] $Dates = @('2026-11-20', '2026-12-02', '2026-12-05'),
    [string[]] $ShiftDates = @('2026-11-25', '2026-12-03'),
    [int] $BatchSize = 40
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$sec = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json') -Raw | ConvertFrom-Json
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn; $env:CATJS_PG_USER = $sec.adminLogin; $env:CATJS_PG_PASSWORD = $sec.adminPassword
$env:CATJS_DATES = $Dates -join ','; $env:CATJS_SHIFT_DATES = $ShiftDates -join ','

# One line per employee: emp|week_minutes x dates|can_work_shift M,E,N x shift dates|shift_for x 8 days
$oraRow = "e.employee_no" +
    (($Dates | ForEach-Object { " || '|' || pkg_timeclock.week_minutes(e.employee_no, DATE '$_')" }) -join '') +
    (($ShiftDates | ForEach-Object { $d = $_; ('M', 'E', 'N' | ForEach-Object { " || '|' || pkg_timeclock.can_work_shift(e.employee_no, DATE '$d', '$_')" }) -join '' }) -join '') +
    " || '|' || (SELECT LISTAGG(pkg_timeclock.shift_for(e.rotation_seq, DATE '$($ShiftDates[0])' + LEVEL - 1), '') WITHIN GROUP (ORDER BY LEVEL) FROM dual CONNECT BY LEVEL <= 8)"
$pgRow = "e.employee_no" +
    (($Dates | ForEach-Object { " || '|' || timeclock.""pkg_timeclock`$week_minutes""(e.employee_no, TIMESTAMP '$_')" }) -join '') +
    (($ShiftDates | ForEach-Object { $d = $_; ('M', 'E', 'N' | ForEach-Object { " || '|' || timeclock.""pkg_timeclock`$can_work_shift""(e.employee_no, TIMESTAMP '$d', '$_')" }) -join '' }) -join '') +
    " || '|' || (SELECT string_agg(timeclock.""pkg_timeclock`$shift_for""(e.rotation_seq, TIMESTAMP '$($ShiftDates[0])' + make_interval(days => d)), '' ORDER BY d) FROM generate_series(0, 7) d)"

function Invoke-OracleQuery([string] $Select) {
    $out = Invoke-GuestBash -ResourceGroupName $LabResourceGroup -VmName $HostVm -GuestIp $OracleGuestIp -Bash @"
S=`$(find /opt/oracle/product -type f -name sqlplus -path '*/bin/*' | head -1)
H=`$(dirname "`$(dirname "`$S")")
su oracle -c "ORACLE_HOME=`$H ORACLE_SID=FREE `$S -s / as sysdba" <<'SQL' | gzip -c | base64 -w0
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET FEEDBACK OFF HEADING OFF PAGESIZE 0 LINESIZE 32767 TRIMSPOOL ON
ALTER SESSION SET CONTAINER = FREEPDB1;
ALTER SESSION SET CURRENT_SCHEMA = TIMECLOCK;
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';
$Select
EXIT
SQL
"@
    # Output is gzip + base64: run-command keeps only ~4 KB of stdout.
    $gz = New-Object IO.Compression.GZipStream ([IO.MemoryStream]::new([Convert]::FromBase64String(($out -join '').Trim()))), ([IO.Compression.CompressionMode]::Decompress)
    $text = (New-Object IO.StreamReader $gz).ReadToEnd()
    @($text -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^ROW\|' } | ForEach-Object { $_.Substring(4) })
}

Step 'Oracle (ORA01)'
$employees = Invoke-OracleQuery "SELECT 'ROW|' || employee_no FROM employees ORDER BY employee_no;"
$ora = @()
for ($i = 0; $i -lt $employees.Count; $i += $BatchSize) {
    $first = $employees[$i]; $last = $employees[[Math]::Min($i + $BatchSize, $employees.Count) - 1]
    $ora += Invoke-OracleQuery "SELECT 'ROW|' || $oraRow FROM employees e WHERE e.employee_no BETWEEN '$first' AND '$last' ORDER BY e.employee_no;"
}
$oraTree = Invoke-OracleQuery "SELECT 'ROW|' || code || '|' || depth || '|' || path || '|' || is_leaf FROM v_org_tree ORDER BY path;"
$oraWeek = Invoke-OracleQuery "SELECT 'ROW|' || TO_CHAR(week_start, 'YYYY-MM-DD') || '|' || COUNT(*) || '|' || SUM(hours_worked) || '|' || SUM(overtime_hours) || '|' || SUM(night_hours) FROM v_employee_week GROUP BY week_start ORDER BY week_start;"
Write-Host "$($ora.Count) employees, $($oraTree.Count) org units, $($oraWeek.Count) weeks"

Step 'PostgreSQL (Azure) and comparison'
$env:CATJS_PG_ROW = $pgRow
@{ employees = $ora; tree = $oraTree; week = $oraWeek } | ConvertTo-Json -Depth 3 | Set-Content "$env:TEMP\catjs-oracle-side.json" -Encoding utf8
$env:CATJS_ORA_FILE = "$env:TEMP\catjs-oracle-side.json"
try {
    @'
import os, ssl, json, decimal, pg8000.native as pg
ora = json.load(open(os.environ["CATJS_ORA_FILE"], encoding="utf-8-sig"))
c = pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database="timeclock",
                  password=os.environ["CATJS_PG_PASSWORD"], ssl_context=ssl.create_default_context())
def norm(v):
    # Oracle prints NUMBER without trailing zeros (8.5, .5); PostgreSQL numeric keeps scale (8.50, 0.50)
    try:
        return format(decimal.Decimal(v).normalize(), "f")
    except Exception:
        return v
def rows(lst): return {r.split("|")[0]: [norm(x) for x in r.split("|")] for r in lst}
pg_emp = [r[0] for r in c.run(f"SELECT {os.environ['CATJS_PG_ROW']} FROM timeclock.employees e ORDER BY e.employee_no")]
pg_tree = [f"{r[0]}|{r[1]}|{r[2]}|{r[3]}" for r in c.run("SELECT code, depth, path, is_leaf FROM timeclock.v_org_tree ORDER BY path")]
pg_week = [f"{r[0]}|{r[1]}|{r[2]}|{r[3]}|{r[4]}" for r in c.run("SELECT to_char(week_start, 'YYYY-MM-DD'), count(*), sum(hours_worked), sum(overtime_hours), sum(night_hours) FROM timeclock.v_employee_week GROUP BY week_start ORDER BY week_start")]
total = diffs = 0
for name, o, p in (("employees", ora["employees"], pg_emp), ("v_org_tree", ora["tree"], pg_tree), ("v_employee_week", ora["week"], pg_week)):
    a, b = rows(o), rows(p)
    keys = sorted(set(a) | set(b))
    bad = [k for k in keys if a.get(k) != b.get(k)]
    values = sum(len(v) - 1 for v in a.values())
    total += values; diffs += len(bad)
    print(f"{name:<16} rows oracle={len(a):>4} postgres={len(b):>4} values={values:>5} different rows={len(bad)}")
    for k in bad[:10]:
        print(f"   {k}: oracle={a.get(k)}\n   {' ' * len(k)}  postgres={b.get(k)}")
print(f"\n{total} values compared, {diffs} rows differ")
raise SystemExit(1 if diffs else 0)
'@ | python -
    if ($LASTEXITCODE) { throw 'Oracle and PostgreSQL results differ' }
} finally { Remove-Item Env:CATJS_PG_PASSWORD -ErrorAction SilentlyContinue }
Write-Host "`nOracle and PostgreSQL return the same results." -ForegroundColor Green
