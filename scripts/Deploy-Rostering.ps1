<#
.SYNOPSIS
    Deploys the modernized Rostering app (.NET 10, chapter 11) to Azure App Service and connects it to SQL Managed
    Instance with its managed identity - no passwords.

.DESCRIPTION
    1. App Service plan (Linux; tries SKUs in order until one has capacity) + web app with system identity,
       VNet integration into snet-appsvc, HTTPS only, Always On.
    2. App settings: connection string with 'Active Directory Managed Identity', Data Protection key ring on /home.
    3. Database access: Directory Readers for the SQL MI identity (needs Global Admin / Privileged Role Admin),
       a SERVER login for the web app (required by the cross-database query) mapped in both databases. Opens the
       MI public endpoint for your IP only during this step and always closes it again.
    4. dotnet publish + zip deploy + smoke test of the four pages.

    Requires New-MigrationTarget.ps1, the SQL migration finished (chapter 09), the .NET SDK and go-sqlcmd
    (winget install Microsoft.Sqlcmd). The modernized code is taken from -SourceRef (default
    origin/rostering-appservice, the branch the cloud agent's PR was merged into) through a temporary git worktree,
    so the script can be run from main.

.EXAMPLE
    ./scripts/Deploy-Rostering.ps1
    ./scripts/Deploy-Rostering.ps1 -SkipDatabaseAccess        # redeploy code only
#>
[CmdletBinding()]
param(
    [string] $AppName,
    [string] $ProjectPath,
    [string] $SourceRef = 'origin/rostering-appservice',
    [string] $TimeClockApiBase,
    [string[]] $Skus = @('B1', 'P0v3', 'S1', 'P1v3'),
    [switch] $SkipDatabaseAccess
)
$ErrorActionPreference = 'Stop'
$script:AzExe = (Get-Command az -CommandType Application | Select-Object -First 1).Source
function Az { $out = & $script:AzExe @args 2>&1; if ($LASTEXITCODE) { throw "az $($args -join ' '): $out" }; $out }
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Exists { & $script:AzExe @args -o none 2>$null; $LASTEXITCODE -eq 0 }
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$rg = $t.resourceGroup
# TimeClock on Container Apps (Deploy-TimeClock.ps1) once deployed; a placeholder before that.
if (-not $TimeClockApiBase) { $TimeClockApiBase = if ($t.timeClockUrl) { $t.timeClockUrl } else { 'http://timeclock.pending.invalid' } }
if (-not $AppName) {
    $AppName = Az webapp list -g $rg --query "[?starts_with(name,'app-catjs-rostering')].name | [0]" -o tsv
    if (-not $AppName) { $AppName = 'app-catjs-rostering-' + (Get-Random -Maximum 9999) }
}

Step "App Service plan and web app $AppName"
if (-not (Exists appservice plan show -g $rg -n asp-catjs-rostering)) {
    foreach ($sku in $Skus) {
        az appservice plan create -g $rg -n asp-catjs-rostering -l $t.location --is-linux --sku $sku -o none 2>$null
        if ($LASTEXITCODE -eq 0) { Write-Host "    plan created with $sku"; break }
        Write-Host "    ${sku}: no capacity, trying the next SKU" -ForegroundColor Yellow
    }
}
if (-not (Exists webapp show -g $rg -n $AppName)) {
    Az webapp create -g $rg -p asp-catjs-rostering -n $AppName --runtime 'DOTNETCORE:10.0' --assign-identity '[system]' -o none
}
Az webapp vnet-integration add -g $rg -n $AppName --vnet $t.vnet --subnet snet-appsvc -o none
Az webapp config set -g $rg -n $AppName --always-on true --vnet-route-all-enabled true --min-tls-version 1.2 --ftps-state Disabled `
    --startup-file 'mkdir -p /home/data/keys && dotnet ContosoRostering.Web.dll' -o none
Az webapp update -g $rg -n $AppName --https-only true -o none
$appMi = Az webapp show -g $rg -n $AppName --query identity.principalId -o tsv

Step 'App settings (managed identity connection string, key ring on /home)'
$cs = "Server=tcp:$($t.sqlMiFqdn),1433;Database=ContosoRoster;Authentication=Active Directory Managed Identity;Encrypt=True;Connect Timeout=30"
Az webapp config connection-string set -g $rg -n $AppName -t SQLAzure --settings "ContosoRoster=$cs" -o none
Az webapp config appsettings set -g $rg -n $AppName --settings ASPNETCORE_ENVIRONMENT=Production `
    'DataProtection__KeyRingPath=/home/data/keys' "TimeClockApiBase=$TimeClockApiBase" WEBSITES_ENABLE_APP_SERVICE_STORAGE=true -o none

if (-not $SkipDatabaseAccess) {
    Step 'Entra Directory Readers for the SQL MI identity'
    $dr = '88d8e3e3-8f55-4a1e-953a-9b9898b8876b'
    $has = az rest --method get --url "https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$($t.sqlMiPrincipalId)' and roleDefinitionId eq '$dr'" --query 'length(value)' -o tsv 2>$null
    if ($has -ne '1') {
        $body = Join-Path ([IO.Path]::GetTempPath()) 'catjs-dr.json'
        @{ principalId = $t.sqlMiPrincipalId; roleDefinitionId = $dr; directoryScopeId = '/' } | ConvertTo-Json | Set-Content $body
        az rest --method post --url https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments --body "@$body" -o none 2>$null
        if ($LASTEXITCODE) {
            throw "Cannot assign Directory Readers. Activate Global Administrator or Privileged Role Administrator (PIM), or ask an admin to assign 'Directory Readers' to the SQL MI identity $($t.sqlMiPrincipalId), then re-run."
        }
        Write-Host '    assigned - waiting 60 s for propagation'; Start-Sleep 60
    }

    Step 'Server login + database users for the web app (temporary public endpoint, your IP only)'
    if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) { throw 'go-sqlcmd not found: winget install Microsoft.Sqlcmd' }
    $ip = (Invoke-RestMethod https://api.ipify.org).Trim()
    $publicHost = $t.sqlMiFqdn -replace "^$($t.sqlMi)\.", "$($t.sqlMi).public."
    try {
        Az network nsg rule create -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 --priority 300 --direction Inbound `
            --access Allow --protocol Tcp --source-address-prefixes $ip --destination-port-ranges 3342 -o none
        Az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled true -o none
        $server = "tcp:$publicHost,3342"
        $sqlArgs = @('-S', $server, '--authentication-method', 'ActiveDirectoryAzCli', '-b')
        & sqlcmd @sqlArgs -d master -Q "IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name=N'$AppName') CREATE LOGIN [$AppName] FROM EXTERNAL PROVIDER;"
        if ($LASTEXITCODE) { throw 'CREATE LOGIN failed' }
        $perDb = @{
            ContosoRoster        = "ALTER ROLE db_datareader ADD MEMBER [$AppName]; ALTER ROLE db_datawriter ADD MEMBER [$AppName]; GRANT EXECUTE TO [$AppName];"
            ContosoRosterArchive = "ALTER ROLE db_datareader ADD MEMBER [$AppName];"
        }
        foreach ($db in $perDb.Keys) {
            & sqlcmd @sqlArgs -d $db -Q "IF EXISTS (SELECT 1 FROM sys.database_principals WHERE name=N'$AppName') DROP USER [$AppName]; CREATE USER [$AppName] FROM LOGIN [$AppName]; $($perDb[$db])"
            if ($LASTEXITCODE) { throw "CREATE USER failed in $db" }
            Write-Host "    ${db}: user mapped to login [$AppName]"
        }
    } finally {
        Write-Host '    closing the public endpoint'
        az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled false -o none 2>$null
        az network nsg rule delete -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 -o none 2>$null
    }
}

Step "Build and deploy ($(if ($ProjectPath) { $ProjectPath } else { $SourceRef }))"
$worktree = $null
if (-not $ProjectPath) {
    $repo = Split-Path $PSScriptRoot -Parent
    git -C $repo fetch -q origin ($SourceRef -replace '^origin/', '') 2>$null
    $worktree = Join-Path ([IO.Path]::GetTempPath()) 'catjs-rostering-src'
    git -C $repo worktree remove --force $worktree 2>$null; Remove-Item $worktree -Recurse -Force -ErrorAction SilentlyContinue
    git -C $repo worktree add -q --detach $worktree $SourceRef
    if ($LASTEXITCODE) { throw "Cannot check out $SourceRef - merge the cloud agent PR first (chapter 11)." }
    $ProjectPath = Join-Path $worktree 'apps/contoso-roster-web-modernized/ContosoRostering.Web.csproj'
}
$pub = Join-Path ([IO.Path]::GetTempPath()) 'catjs-rostering-publish'
Remove-Item $pub, "$pub.zip" -Recurse -Force -ErrorAction SilentlyContinue
# Prefer a per-user .NET 10 SDK (dotnet-install.ps1) over an older machine-wide one.
$dotnet = @("$env:LOCALAPPDATA\Microsoft\dotnet\dotnet.exe", "$HOME/.dotnet/dotnet", 'dotnet') |
    Where-Object { $_ -eq 'dotnet' -or (Test-Path $_) } | Select-Object -First 1
& $dotnet publish $ProjectPath -c Release -o $pub
if ($LASTEXITCODE) { throw 'dotnet publish failed' }
if ($worktree) { git -C (Split-Path $PSScriptRoot -Parent) worktree remove --force $worktree }
Compress-Archive "$pub/*" "$pub.zip" -Force
Az webapp deploy -g $rg -n $AppName --src-path "$pub.zip" --type zip -o none
Az webapp restart -g $rg -n $AppName -o none

Step 'Smoke test'
Start-Sleep 40
foreach ($p in '/', '/Staff', '/Coverage', '/AssignShift') {
    try { $r = Invoke-WebRequest "https://$AppName.azurewebsites.net$p" -UseBasicParsing -TimeoutSec 90; "{0,-13} {1}" -f $p, $r.StatusCode }
    catch { "{0,-13} {1}" -f $p, $_.Exception.Response.StatusCode.value__ }
}
Write-Host "`nhttps://$AppName.azurewebsites.net" -ForegroundColor Green
