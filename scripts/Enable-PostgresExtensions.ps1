<#
.SYNOPSIS
    Enables the PostgreSQL extensions recommended by the Oracle conversion tool (chapter 13) on the flexible server.

.DESCRIPTION
    Idempotent. The VS Code PostgreSQL extension checks the schema validation database for 13 extensions
    (orafce, uuid-ossp, pgcrypto, ...). This script:
      - adds them, plus pg_cron, to the server allowlist (azure.extensions);
      - keeps pg_cron and pg_stat_statements in shared_preload_libraries and points cron.database_name to the
        timeclock database (pg_cron replaces the Oracle DBMS_SCHEDULER job); restarts the server only if a
        static parameter changed;
      - runs CREATE EXTENSION IF NOT EXISTS in schema_validation and timeclock (pg_cron only in timeclock).
    Needs Python 3 (installs the pure-Python pg8000 driver if missing) and the firewall rule for your IP that
    New-PostgresTarget.ps1 / Repair-LabStorageAccess.ps1 create.
#>
[CmdletBinding()]
param(
    [string[]] $Extensions = @('orafce', 'uuid-ossp', 'pgcrypto', 'pg_trgm', 'tablefunc', 'fuzzystrmatch', 'postgis',
        'postgis_topology', 'postgis_tiger_geocoder', 'pg_partman', 'pg_stat_statements', 'plpgsql_check', 'dblink'),
    [string[]] $Databases = @('schema_validation', 'timeclock'),
    [string] $CronDatabase = 'timeclock'
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }

$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$sec = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json') -Raw | ConvertFrom-Json
if (-not $t.postgresServer) { throw 'Run ./scripts/New-PostgresTarget.ps1 first.' }
$rg = $t.resourceGroup; $pg = $t.postgresServer

function Get-Param($name) { az postgres flexible-server parameter show -g $rg -s $pg -n $name --query value -o tsv }
function Set-Param($name, $value) {
    $current = Get-Param $name
    $want = ($value -split ',' | Sort-Object) -join ','
    $have = ($current -split ',' | Where-Object { $_ } | Sort-Object) -join ','
    if ($want -ieq $have) { Write-Host "$name already set"; return $false }
    az postgres flexible-server parameter set -g $rg -s $pg -n $name --value $value -o none
    if ($LASTEXITCODE) { throw "Could not set $name" }
    Write-Host "$name = $value" -ForegroundColor Yellow
    return $true
}

Step 'Server allowlist (azure.extensions)'
$allow = @((Get-Param 'azure.extensions') -split ',' | Where-Object { $_ }) + $Extensions + 'pg_cron' |
    ForEach-Object { $_.ToLower() } | Sort-Object -Unique
$null = Set-Param 'azure.extensions' ($allow -join ',')

Step 'Preloaded libraries and pg_cron database (static - restart if changed)'
$preload = @((Get-Param 'shared_preload_libraries') -split ',' | Where-Object { $_ }) + 'pg_cron', 'pg_stat_statements' |
    Sort-Object -Unique
$restart = Set-Param 'shared_preload_libraries' ($preload -join ',')
$restart = (Set-Param 'cron.database_name' $CronDatabase) -or $restart
if ($restart) {
    Write-Host 'Restarting the server...' -ForegroundColor Yellow
    az postgres flexible-server restart -g $rg -n $pg -o none
}

Step "CREATE EXTENSION in $($Databases -join ', ')"
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn
$env:CATJS_PG_USER = $sec.adminLogin
$env:CATJS_PG_PASSWORD = $sec.adminPassword
$env:CATJS_PG_DBS = $Databases -join ','
$env:CATJS_PG_EXTS = $Extensions -join ','
$env:CATJS_PG_CRONDB = $CronDatabase
try {
    @'
import os, ssl, pg8000.native as pg
ctx = ssl.create_default_context()
for db in os.environ["CATJS_PG_DBS"].split(","):
    exts = os.environ["CATJS_PG_EXTS"].split(",")
    if db == os.environ["CATJS_PG_CRONDB"]:
        exts.append("pg_cron")
    c = pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database=db,
                      password=os.environ["CATJS_PG_PASSWORD"], ssl_context=ctx)
    for e in exts:
        c.run(f'CREATE EXTENSION IF NOT EXISTS "{e}" CASCADE')
    have = sorted(r[0] for r in c.run("SELECT extname FROM pg_extension"))
    missing = [e for e in exts if e not in have]
    print(f"{db}: {len(have)} extensions installed" + (f", MISSING {missing}" if missing else ""))
    c.close()
    if missing:
        raise SystemExit(1)
'@ | python -
    if ($LASTEXITCODE) { throw 'CREATE EXTENSION failed' }
} finally {
    Remove-Item Env:CATJS_PG_PASSWORD -ErrorAction SilentlyContinue
}
