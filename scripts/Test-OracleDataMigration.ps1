<#
.SYNOPSIS
    Validates the Oracle-to-PostgreSQL data migration and finishes the cutover (chapter 13).

.DESCRIPTION
    Idempotent. Run after the DMS migration succeeds:
      - compares row counts table by table (Oracle TIMECLOCK vs. PostgreSQL timeclock) and fails on a mismatch;
      - moves each PostgreSQL sequence past the highest key it feeds - DMS copies rows, not sequence values
        (pre-migration warning SequenceSyncCheck), so new rows would otherwise collide with migrated ones;
      - refreshes mv_hours_by_unit (materialized views are not copied as data);
      - resumes the pg_cron job paused by Start-OracleDataCutover.ps1.
    The Oracle side stays frozen: the application moves to PostgreSQL next.
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $OracleGuestIp = '192.168.100.32'
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

Step 'Oracle row counts'
$ora = Invoke-GuestBash -ResourceGroupName $LabResourceGroup -VmName $HostVm -GuestIp $OracleGuestIp -Bash @'
S=$(find /opt/oracle/product -type f -name sqlplus -path '*/bin/*' | head -1)
H=$(dirname "$(dirname "$S")")
su oracle -c "ORACLE_HOME=$H ORACLE_SID=FREE $S -s / as sysdba" <<'SQL'
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET FEEDBACK OFF
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON
DECLARE n NUMBER;
BEGIN
  FOR t IN (SELECT table_name FROM dba_tables WHERE owner = 'TIMECLOCK' AND table_name <> 'MV_HOURS_BY_UNIT' ORDER BY table_name) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM TIMECLOCK."' || t.table_name || '"' INTO n;
    DBMS_OUTPUT.PUT_LINE('count ' || LOWER(t.table_name) || '=' || n);
  END LOOP;
END;
/
EXIT
SQL
'@
$counts = [ordered]@{}
foreach ($m in [regex]::Matches($ora, 'count (\w+)=(\d+)')) { $counts[$m.Groups[1].Value] = [int64]$m.Groups[2].Value }
if (-not $counts.Count) { throw "Could not read Oracle counts: $ora" }

Step 'PostgreSQL: compare, sync sequences, refresh, resume pg_cron'
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$sec = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json') -Raw | ConvertFrom-Json
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn; $env:CATJS_PG_USER = $sec.adminLogin; $env:CATJS_PG_PASSWORD = $sec.adminPassword
$env:CATJS_ORA_COUNTS = ($counts | ConvertTo-Json -Compress)
try {
    @'
import os, ssl, json, pg8000.native as pg
ora = json.loads(os.environ["CATJS_ORA_COUNTS"])
c = pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database="timeclock",
                  password=os.environ["CATJS_PG_PASSWORD"], ssl_context=ssl.create_default_context())
bad = 0
print(f"{'table':<20}{'oracle':>10}{'postgres':>10}")
for t, n in ora.items():
    p = c.run(f"SELECT count(*) FROM timeclock.{t}")[0][0]
    bad += p != n
    print(f"{t:<20}{n:>10}{p:>10}  {'OK' if p == n else 'MISMATCH'}")
# Each sequence feeds the single-column primary key of the table its trigger inserts into.
seqs = {"seq_clock": ("clock_events", "event_id"), "seq_alert": ("compliance_alerts", "alert_id"),
        "seq_log": ("app_log", "log_id"), "seq_org_unit": ("org_units", "unit_id")}
for s, (tbl, col) in seqs.items():
    mx = c.run(f"SELECT coalesce(max({col}), 0) FROM timeclock.{tbl}")[0][0]
    c.run(f"SELECT setval('timeclock.{s}', :v, true)", v=int(mx) if mx else 1)
    print(f"sequence {s} -> {c.run(f'SELECT last_value FROM timeclock.{s}')[0][0]} (max {tbl}.{col} = {mx})")
c.run("REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit")
print("mv_hours_by_unit rows:", c.run("SELECT count(*) FROM timeclock.mv_hours_by_unit")[0][0])
c.run("SELECT cron.alter_job(jobid, active := true) FROM cron.job WHERE jobname = 'job_hourly_compliance'")
print("pg_cron:", c.run("SELECT jobname, active FROM cron.job"))
raise SystemExit(1 if bad else 0)
'@ | python -
    if ($LASTEXITCODE) { throw 'Row counts differ between Oracle and PostgreSQL' }
} finally { Remove-Item Env:CATJS_PG_PASSWORD -ErrorAction SilentlyContinue }
Write-Host "`nData validated. TimeClock can move to PostgreSQL." -ForegroundColor Green
