<#
.SYNOPSIS
    Runs the TimeClock post-migration integration tests against a disposable PostgreSQL container.
.DESCRIPTION
    Starts postgres:17 (the Azure server version), loads database/postgres/timeclock-schema.sql, runs
    `mvn clean verify` with DB_URL / DB_USER / DB_PASSWORD pointing at the container and the application clock
    (timeclock.app_now) frozen to the fixtures' date, then removes the container even on failure.
    Needs Docker, JDK 21 and Maven. No Azure or Oracle access.
#>
[CmdletBinding()]
param([string] $Image = 'postgres:17', [string] $AppNow = '2026-12-02T23:15:00')
$ErrorActionPreference = 'Stop'
$name = "timeclock-it-$(Get-Random)"
$pwd = [guid]::NewGuid().ToString('N')
try {
    docker run -d --rm --name $name -e POSTGRES_DB=timeclock -e POSTGRES_USER=timeclock_it -e "POSTGRES_PASSWORD=$pwd" -p 127.0.0.1::5432 $Image | Out-Null
    for ($i = 0; $i -lt 60 -and -not (docker exec $name pg_isready -U timeclock_it -d timeclock 2>$null | Select-String 'accepting'); $i++) { Start-Sleep 1 }
    Start-Sleep 2
    Get-Content -Raw (Join-Path $PSScriptRoot 'database/postgres/timeclock-schema.sql') |
        docker exec -i $name psql -q -v ON_ERROR_STOP=1 -U timeclock_it -d timeclock | Out-Null
    if ($LASTEXITCODE) { throw 'Could not load the schema contract' }
    $port = ((docker port $name 5432) -split ':')[-1]
    $env:DB_URL = "jdbc:postgresql://127.0.0.1:$port/timeclock?options=-c%20timeclock.app_now=$AppNow"
    $env:DB_USER = 'timeclock_it'
    $env:DB_PASSWORD = $pwd
    Push-Location $PSScriptRoot
    try { mvn -B -ntp clean verify; $rc = $LASTEXITCODE } finally { Pop-Location }
    if ($rc) { throw "mvn verify failed (exit $rc)" }
} finally {
    Remove-Item Env:DB_PASSWORD -ErrorAction SilentlyContinue
    docker rm -f -v $name 2>$null | Out-Null
}
