<#
.SYNOPSIS
    Freezes writes before the offline Oracle-to-PostgreSQL data migration (chapter 13), or undoes it with -Undo.

.DESCRIPTION
    Idempotent. DMS copies a point-in-time snapshot; anything written to Oracle afterwards is lost, so every writer
    stops first - as in a production cutover window:
      - JAVA01: stops the TimeClock application (tomcat8) and the badge terminal simulator (contoso-terminal-sync);
      - ORA01: disables the DBMS_SCHEDULER job TIMECLOCK.JOB_HOURLY_COMPLIANCE (the Oracle database and listener
        keep running - DMS reads from them);
      - PostgreSQL: pauses the pg_cron job job_hourly_compliance so it does not recalculate while data loads.
    Then it prints the Oracle row counts (keep them to compare after the copy) and checks the target tables are empty.
    -ResetTarget empties the target tables first (TRUNCATE ... CASCADE) - for a rehearsal or when test rows exist.
    -Undo restarts the Oracle side (application, simulator, job) - use it to roll back if the migration is abandoned.
#>
[CmdletBinding()]
param(
    [switch] $Undo,
    [switch] $ResetTarget,
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $OracleGuestIp = '192.168.100.32',
    [string] $JavaGuestIp = '192.168.100.31'
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force
$g = @{ ResourceGroupName = $LabResourceGroup; VmName = $HostVm }

$action = if ($Undo) { 'start' } else { 'stop' }
Step "JAVA01: $action TimeClock (tomcat8) and the terminal simulator"
$order = if ($Undo) { 'tomcat8 contoso-terminal-sync' } else { 'contoso-terminal-sync tomcat8' }
Invoke-GuestBash @g -GuestIp $JavaGuestIp -Bash "systemctl $action $order; for s in $order; do echo `"`$s: `$(systemctl is-active `$s)`"; done"

$jobCall = if ($Undo) { "DBMS_SCHEDULER.ENABLE('TIMECLOCK.JOB_HOURLY_COMPLIANCE')" } else { "DBMS_SCHEDULER.DISABLE('TIMECLOCK.JOB_HOURLY_COMPLIANCE', force => TRUE)" }
Step "ORA01: $(if ($Undo) {'enable'} else {'disable'}) JOB_HOURLY_COMPLIANCE, row counts"
$ora = Invoke-GuestBash @g -GuestIp $OracleGuestIp -Bash @"
S=`$(find /opt/oracle/product -type f -name sqlplus -path '*/bin/*' | head -1)
H=`$(dirname "`$(dirname "`$S")")
su oracle -c "ORACLE_HOME=`$H ORACLE_SID=FREE `$S -s / as sysdba" <<'SQL'
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET FEEDBACK OFF
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON
BEGIN
  $jobCall;
END;
/
DECLARE n NUMBER;
BEGIN
  FOR j IN (SELECT enabled, state FROM dba_scheduler_jobs WHERE owner = 'TIMECLOCK' AND job_name = 'JOB_HOURLY_COMPLIANCE') LOOP
    DBMS_OUTPUT.PUT_LINE('job JOB_HOURLY_COMPLIANCE enabled=' || j.enabled || ' state=' || j.state);
  END LOOP;
  FOR t IN (SELECT table_name FROM dba_tables WHERE owner = 'TIMECLOCK' ORDER BY table_name) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM TIMECLOCK."' || t.table_name || '"' INTO n;
    DBMS_OUTPUT.PUT_LINE('oracle ' || LOWER(t.table_name) || '=' || n);
  END LOOP;
END;
/
EXIT
SQL
"@
$ora
if ($ora -notmatch 'job JOB_HOURLY_COMPLIANCE') { throw 'Oracle step failed' }

Step "PostgreSQL: $(if ($Undo) {'leave'} else {'pause'}) the pg_cron job, check target tables"
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$sec = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json') -Raw | ConvertFrom-Json
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn; $env:CATJS_PG_USER = $sec.adminLogin; $env:CATJS_PG_PASSWORD = $sec.adminPassword
$env:CATJS_UNDO = [string][bool]$Undo
$env:CATJS_RESET = [string][bool]$ResetTarget
try {
    @'
import os, ssl, pg8000.native as pg
c = pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database="timeclock",
                  password=os.environ["CATJS_PG_PASSWORD"], ssl_context=ssl.create_default_context())
if os.environ["CATJS_UNDO"] != "True":
    c.run("SELECT cron.alter_job(jobid, active := false) FROM cron.job WHERE jobname = 'job_hourly_compliance'")
print("pg_cron:", c.run("SELECT jobname, active FROM cron.job"))
tables = [t for (t,) in c.run("SELECT table_name FROM information_schema.tables WHERE table_schema = 'timeclock' AND table_type = 'BASE TABLE' ORDER BY 1")]
if os.environ["CATJS_RESET"] == "True":
    c.run("TRUNCATE " + ", ".join("timeclock." + t for t in tables) + " CASCADE")
    c.run("REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit")
    print("target tables truncated")
for t in tables:
    print(f"postgres {t}={c.run(f'SELECT count(*) FROM timeclock.{t}')[0][0]}")
'@ | python -
    if ($LASTEXITCODE) { throw 'PostgreSQL step failed' }
} finally { Remove-Item Env:CATJS_PG_PASSWORD -ErrorAction SilentlyContinue }
if (-not $Undo) { Write-Host "`nWriters stopped. Start the DMS migration now; keep the Oracle counts above to compare." -ForegroundColor Green }
