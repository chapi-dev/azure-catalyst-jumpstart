<#
.SYNOPSIS
    Applies the post-migration security baseline found by Defender for Cloud and SQL vulnerability assessment
    (chapter 14) to the migrated workloads - only changes that do not break the lab.

.DESCRIPTION
    Idempotent. Uses the Log Analytics workspace of the migrated resource group (created with Container Apps).
      SQL Managed Instance
        - TDE on for databases restored from SQL Server (a restore keeps the source's "not encrypted" state)
        - drops orphaned SQL users brought from on-premises (their SQL logins do not exist - Entra-only MI)
        - aligns the database owner with master (ALTER AUTHORIZATION to the MI admin login)
        - server audit to Log Analytics (logins, permission and principal changes, schema changes)
        - re-runs the SQL vulnerability assessment (express configuration) and prints the findings
      Azure Database for PostgreSQL: pgaudit (role, ddl, misc), log_statement_once, log retention 7 days,
        connection throttling, server logs to Log Analytics. Restarts the server only if pgaudit was not preloaded.
      App Service (Rostering): HTTP, application and detailed error logs to the file system and Log Analytics.
    SQL statements go through the MI public endpoint, opened for your IP only and always closed again.
    Requires New-MigrationTarget.ps1 state and go-sqlcmd.
#>
[CmdletBinding()]
param(
    [string[]] $Databases = @('ContosoRoster', 'ContosoRosterArchive'),
    [switch] $SkipSql,
    [switch] $SkipPostgres,
    [switch] $SkipAppService
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$rg = $t.resourceGroup
# az.cmd splits arguments at '&' (query strings): call the CLI's Python directly for REST calls with '&'.
$azPy = Join-Path (Split-Path (Split-Path (Get-Command az -CommandType Application | Select-Object -First 1).Source)) 'python.exe'
function AzRest { $env:PYTHONWARNINGS = 'ignore'; & $azPy -IBm azure.cli rest @args 2>$null }
function Set-Diagnostics($resourceId, [string[]] $categories) {
    $f = Join-Path ([IO.Path]::GetTempPath()) 'catjs-diag.json'
    ConvertTo-Json -Compress @($categories | ForEach-Object { @{ category = $_; enabled = $true } }) | Set-Content $f
    az monitor diagnostic-settings create --name catjs-security --resource $resourceId --workspace $ws --logs "@$f" -o none
    if ($LASTEXITCODE) { throw "diagnostic settings failed on $resourceId" }
}

$ws = az monitor log-analytics workspace list -g $rg --query '[0].id' -o tsv
if (-not $ws) {
    az monitor log-analytics workspace create -g $rg -n log-catjs -l $t.location -o none
    $ws = az monitor log-analytics workspace show -g $rg -n log-catjs --query id -o tsv
}
Write-Host "    Log Analytics: $($ws -replace '.*/')"

if (-not $SkipSql) {
    if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue) -and (Test-Path "$env:ProgramFiles\SqlCmd\sqlcmd.exe")) { $env:Path = "$env:ProgramFiles\SqlCmd;$env:Path" }
    if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) { throw 'go-sqlcmd not found: winget install Microsoft.Sqlcmd' }
    Step "SQL MI $($t.sqlMi): audit destination"
    Set-Diagnostics $t.sqlMiId @('SQLSecurityAuditEvents')
    $owner = az sql mi show --ids $t.sqlMiId --query administratorLogin -o tsv

    Step 'SQL MI: TDE, orphaned users, database owner, server audit (temporary public endpoint, your IP only)'
    $ip = (Invoke-RestMethod https://api.ipify.org).Trim()
    $publicHost = $t.sqlMiFqdn -replace "^$($t.sqlMi)\.", "$($t.sqlMi).public."
    $sqlArgs = @('-S', "tcp:$publicHost,3342", '--authentication-method', 'ActiveDirectoryAzCli', '-b', '-h', '-1', '-W')
    function Sql($db, $q) { $o = & sqlcmd @sqlArgs -d $db -Q $q; if ($LASTEXITCODE) { throw "SQL failed on ${db}: $o" }; $o }
    try {
        az network nsg rule create -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 --priority 300 --direction Inbound `
            --access Allow --protocol Tcp --source-address-prefixes $ip --destination-port-ranges 3342 -o none
        az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled true -o none
        if ($LASTEXITCODE) { throw 'Enabling the public endpoint failed (is the MI running?)' }
        foreach ($db in $Databases) {
            Sql master "IF (SELECT is_encrypted FROM sys.databases WHERE name = N'$db') = 0 ALTER DATABASE [$db] SET ENCRYPTION ON;" | Out-Null
            $orphans = Sql $db @"
SET NOCOUNT ON;
SELECT dp.name FROM sys.database_principals dp
LEFT JOIN sys.server_principals sp ON sp.sid = dp.sid
WHERE dp.type = 'S' AND dp.authentication_type = 1 AND sp.sid IS NULL
  AND dp.name NOT IN ('dbo', 'guest', 'sys', 'INFORMATION_SCHEMA');
"@ | Where-Object { $_ -and $_.Trim() }
            foreach ($u in $orphans) {
                Sql $db "DECLARE @s sysname; SELECT @s = name FROM sys.schemas WHERE principal_id = USER_ID(N'$u'); IF @s IS NOT NULL EXEC('ALTER AUTHORIZATION ON SCHEMA::[' + @s + '] TO dbo'); DROP USER [$u];" | Out-Null
            }
            Sql master "ALTER AUTHORIZATION ON DATABASE::[$db] TO [$owner];" | Out-Null
            $enc = (Sql master "SET NOCOUNT ON; SELECT CAST(is_encrypted AS varchar(1)) FROM sys.databases WHERE name = N'$db'" | Select-Object -First 1).Trim()
            Write-Host "    ${db}: encrypted=$enc, orphaned users dropped: $(if ($orphans) { $orphans -join ', ' } else { 'none' }), owner=$owner"
        }
        Sql master @"
IF NOT EXISTS (SELECT 1 FROM sys.server_audits WHERE name = N'catjs-audit')
    CREATE SERVER AUDIT [catjs-audit] TO EXTERNAL_MONITOR;
IF NOT EXISTS (SELECT 1 FROM sys.server_audit_specifications WHERE name = N'catjs-audit-spec')
    CREATE SERVER AUDIT SPECIFICATION [catjs-audit-spec] FOR SERVER AUDIT [catjs-audit]
        ADD (SUCCESSFUL_LOGIN_GROUP), ADD (FAILED_LOGIN_GROUP),
        ADD (SERVER_PRINCIPAL_CHANGE_GROUP), ADD (SERVER_ROLE_MEMBER_CHANGE_GROUP),
        ADD (DATABASE_PRINCIPAL_CHANGE_GROUP), ADD (DATABASE_ROLE_MEMBER_CHANGE_GROUP),
        ADD (DATABASE_PERMISSION_CHANGE_GROUP), ADD (SCHEMA_OBJECT_CHANGE_GROUP)
        WITH (STATE = ON);
ALTER SERVER AUDIT [catjs-audit] WITH (STATE = ON);
"@ | Out-Null
        Write-Host '    server audit catjs-audit -> Log Analytics (SQLSecurityAuditEvents)'
    } finally {
        Write-Host '    closing the public endpoint'
        az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled false -o none 2>$null
        az network nsg rule delete -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 -o none 2>$null
    }

    Step 'SQL vulnerability assessment (express): re-scan'
    $va = "https://management.azure.com$($t.sqlMiId)/providers/Microsoft.Security/sqlVulnerabilityAssessments/default"
    $scanDbs = @('master') + $Databases
    foreach ($db in $scanDbs) { AzRest --method post --url "$va/scans/initiateScan?api-version=2026-04-01-preview&databaseName=$db" -o none }
    Start-Sleep 120
    foreach ($db in $scanDbs) {
        $r = AzRest --method get --url "$va/scans/latest/scanResults?api-version=2026-04-01-preview&databaseName=$db" -o json | Out-String
        $f = @(($r | ConvertFrom-Json).value | Where-Object { $_.properties.status -eq 'Finding' })
        Write-Host "    ${db}: $($f.Count) finding(s)"
        $f | ForEach-Object { Write-Host "      [$($_.properties.ruleMetadata.severity)] $($_.properties.ruleId) $($_.properties.ruleMetadata.title)" }
    }
}

if (-not $SkipPostgres) {
    $pg = $t.postgresServer
    Step "PostgreSQL $pg`: pgaudit, logging, connection throttling"
    function Get-PgParam($n) { az postgres flexible-server parameter show -g $rg -s $pg -n $n --query value -o tsv }
    function Set-PgParam($n, $v) {
        if ((Get-PgParam $n) -ne $v) { az postgres flexible-server parameter set -g $rg -s $pg -n $n --value $v -o none; if ($LASTEXITCODE) { throw "set $n failed" }; return $true }
        $false
    }
    $preload = @((Get-PgParam 'shared_preload_libraries') -split ',' | Where-Object { $_ }) + 'pgaudit' | Select-Object -Unique
    $restart = Set-PgParam 'shared_preload_libraries' ($preload -join ',')
    $null = Set-PgParam 'pgaudit.log' 'ROLE,DDL,MISC'
    $null = Set-PgParam 'pgaudit.log_statement_once' 'ON'
    $null = Set-PgParam 'logfiles.retention_days' '7'
    $null = Set-PgParam 'connection_throttle.enable' 'ON'
    if ($restart) { Write-Host '    restarting (pgaudit preload)'; az postgres flexible-server restart -g $rg -n $pg -o none }
    Set-Diagnostics $t.postgresId @('PostgreSQLLogs')
    Write-Host '    pgaudit ROLE,DDL,MISC; log_statement_once ON; retention 7 days; connection_throttle ON; logs -> Log Analytics'
}

if (-not $SkipAppService) {
    $app = az webapp list -g $rg --query "[?starts_with(name,'app-catjs-rostering')].name | [0]" -o tsv
    if ($app) {
        Step "App Service $app`: diagnostic logs"
        az webapp log config -g $rg -n $app --application-logging filesystem --level information --web-server-logging filesystem `
            --detailed-error-messages true --failed-request-tracing true -o none
        Set-Diagnostics (az webapp show -g $rg -n $app --query id -o tsv) @('AppServiceHTTPLogs', 'AppServiceConsoleLogs', 'AppServiceAppLogs')
        Write-Host '    HTTP, console and application logs -> file system + Log Analytics'
    }
}
Write-Host "`nDone. Defender for Cloud re-evaluates recommendations within 24 hours." -ForegroundColor Green
