<#
.SYNOPSIS
    Post-deployment steps for the converted TimeClock schema (chapter 13).

.DESCRIPTION
    Idempotent. Run after the generated setup.ps1 has deployed the schema to the timeclock database.
      - search_path: setup leaves an existing database unchanged; converted code (and the application) name
        objects without the schema, as in Oracle, so timeclock is added to the database default.
      - apps/database/postgres/timeclock-app-support.sql: timeclock.app_now() and the routines the application
        conversion changed (simulate_terminals fix included) - see the file header.
      - pg_cron replaces the Oracle DBMS_SCHEDULER job JOB_HOURLY_COMPLIANCE (not supported by the conversion):
        timeclock.job_hourly_compliance() recalculates the last two days, checks compliance and refreshes
        mv_hours_by_unit, scheduled every hour. The routines commit, so the job runs as a top-level CALL.
    Needs Enable-PostgresExtensions.ps1 (pg_cron with cron.database_name = timeclock).
#>
[CmdletBinding()]
param(
    [string] $Database = 'timeclock',
    [string] $Schedule = '0 * * * *'
)
$ErrorActionPreference = 'Stop'
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$sec = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json') -Raw | ConvertFrom-Json
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn; $env:CATJS_PG_USER = $sec.adminLogin; $env:CATJS_PG_PASSWORD = $sec.adminPassword
$env:CATJS_PG_DB = $Database; $env:CATJS_CRON = $Schedule
$env:CATJS_APP_SQL = Join-Path $PSScriptRoot '..\apps\database\postgres\timeclock-app-support.sql'
try {
    @'
import os, ssl, pg8000.native as pg
db = os.environ["CATJS_PG_DB"]
c = pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database=db,
                  password=os.environ["CATJS_PG_PASSWORD"], ssl_context=ssl.create_default_context())
c.run(f'ALTER DATABASE "{db}" SET search_path = "$user", timeclock, public, topology, tiger')
print("search_path:", c.run("select setconfig from pg_db_role_setting s join pg_database d on d.oid = s.setdatabase where d.datname = :d", d=db)[0][0])
c.run(open(os.environ["CATJS_APP_SQL"], encoding="utf-8").read())
print("timeclock-app-support.sql: applied")
c.run("CALL timeclock.job_hourly_compliance()")
print("job_hourly_compliance: runs OK")
c.run("SELECT cron.schedule('job_hourly_compliance', :s, 'CALL timeclock.job_hourly_compliance()')", s=os.environ["CATJS_CRON"])
print("pg_cron:", c.run("select jobname, schedule, command, database, active from cron.job where jobname = 'job_hourly_compliance'"))
'@ | python -
    if ($LASTEXITCODE) { throw 'Post-deployment steps failed' }
} finally {
    Remove-Item Env:CATJS_PG_PASSWORD -ErrorAction SilentlyContinue
}
