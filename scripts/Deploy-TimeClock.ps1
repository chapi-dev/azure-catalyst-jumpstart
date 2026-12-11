<#
.SYNOPSIS
    Deploys the converted TimeClock (Java 21 on PostgreSQL, chapter 13) to Azure Container Apps and connects it to
    Azure Database for PostgreSQL with its managed identity - no passwords.

.DESCRIPTION
    Idempotent.
    1. Network: subnet snet-aca (delegated to Microsoft.App/environments) in the migrated VNet, a private endpoint
       for the PostgreSQL server in snet-workloads and the privatelink.postgres.database.azure.com zone linked to
       the migrated VNet - the container reaches PostgreSQL privately in Spain Central.
    2. Azure Container Registry (Basic) and an image built in the cloud (az acr build) from -SourceRef through a
       temporary git worktree - no local Docker needed.
    3. Container Apps environment (workload profiles, VNet-integrated) and the app with a system identity, AcrPull
       through that identity, external HTTPS ingress on 8080 and DB_URL with the Azure Identity JDBC plugin.
    4. PostgreSQL: a Microsoft Entra role for the app identity (pgaadauth_create_principal_with_oid, run as the
       Entra admin - you) with the privileges the application needs on schema timeclock.
    5. Smoke test of /api/health, /api/units and the dashboard.
    6. Points the Rostering web app (chapter 11), if deployed, at the new TimeClock (TimeClockApiBase).

    Requires New-PostgresTarget.ps1 (you are the Entra admin of the server), the schema and data in the timeclock
    database (chapter 13) and Python 3 (pg8000).

.EXAMPLE
    ./scripts/Deploy-TimeClock.ps1
#>
[CmdletBinding()]
param(
    [string] $AppName = 'ca-catjs-timeclock',
    [string] $EnvironmentName = 'cae-catjs',
    [string] $SourceRef = 'origin/modernize/timeclock-postgres',
    [string] $AcaSubnetPrefix = '10.20.4.0/24',
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart'
)
$ErrorActionPreference = 'Stop'
$script:AzExe = (Get-Command az -CommandType Application | Select-Object -First 1).Source
# On Windows az is az.cmd, and cmd.exe splits arguments at '&' (DB_URL has one): call the CLI's Python directly.
$script:AzPy = Join-Path (Split-Path (Split-Path $script:AzExe)) 'python.exe'
function Az {
    $all = if (Test-Path $script:AzPy) { & $script:AzPy -IBm azure.cli @args 2>&1 } else { & $script:AzExe @args 2>&1 }
    if ($LASTEXITCODE) { throw "az $($args -join ' '): $all" }
    $all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
}
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Exists { & $script:AzExe @args -o none 2>$null; $LASTEXITCODE -eq 0 }
$stateFile = Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json'
$t = Get-Content $stateFile -Raw | ConvertFrom-Json
$rg = $t.resourceGroup; $loc = $t.location
if (-not $t.postgresServer) { throw 'Run ./scripts/New-PostgresTarget.ps1 first.' }

Step "Network: snet-aca, PostgreSQL private endpoint in $($t.vnet)"
if (-not (Exists network vnet subnet show -g $rg --vnet-name $t.vnet -n snet-aca)) {
    Az network vnet subnet create -g $rg --vnet-name $t.vnet -n snet-aca --address-prefixes $AcaSubnetPrefix `
        --delegations Microsoft.App/environments -o none
}
$pe = "pe-$($t.postgresServer)-migrated"
if (-not (Exists network private-endpoint show -g $rg -n $pe)) {
    Az network private-endpoint create -g $rg -n $pe -l $loc --vnet-name $t.vnet --subnet snet-workloads `
        --private-connection-resource-id $t.postgresId --group-id postgresqlServer --connection-name $pe -o none
}
# Its own privatelink zone for the migrated VNet: the lab VNet's zone already maps the server to the lab
# endpoint (10.10.x), unreachable from here - one zone can hold only one address per server name.
$zone = 'privatelink.postgres.database.azure.com'
if (-not (Exists network private-dns zone show -g $rg -n $zone)) { Az network private-dns zone create -g $rg -n $zone -o none }
$zoneId = Az network private-dns zone show -g $rg -n $zone --query id -o tsv
$vnetId = Az network vnet show -g $rg -n $t.vnet --query id -o tsv
# A VNet can link only one zone with this name: drop a link to the lab zone (earlier versions of this script).
if (Exists network private-dns link vnet show -g $LabResourceGroup -z $zone -n "link-$($t.vnet)") {
    Az network private-dns link vnet delete -g $LabResourceGroup -z $zone -n "link-$($t.vnet)" --yes -o none
}
if (-not (Exists network private-dns link vnet show -g $rg -z $zone -n "link-$($t.vnet)")) {
    Az network private-dns link vnet create -g $rg -z $zone -n "link-$($t.vnet)" -v $vnetId -e false -o none
}
$zg = & $script:AzExe network private-endpoint dns-zone-group show -g $rg --endpoint-name $pe -n default --query 'privateDnsZoneConfigs[0].privateDnsZoneId' -o tsv 2>$null
if ($zg -and $zg -ne $zoneId) { Az network private-endpoint dns-zone-group delete -g $rg --endpoint-name $pe -n default -o none; $zg = $null }
if (-not $zg) {
    Az network private-endpoint dns-zone-group create -g $rg --endpoint-name $pe -n default --private-dns-zone $zoneId --zone-name postgres -o none
}

Step 'Container registry and image (az acr build)'
$acr = Az acr list -g $rg --query "[?starts_with(name,'acrcatjs')].name | [0]" -o tsv
if (-not $acr) {
    $acr = 'acrcatjs' + (Get-Random -Maximum 99999)
    Az acr create -g $rg -n $acr -l $loc --sku Basic -o none
}
$repoRoot = (git -C $PSScriptRoot rev-parse --show-toplevel).Trim()
$sha = (git -C $repoRoot rev-parse --short $SourceRef).Trim()
$image = "$acr.azurecr.io/timeclock:$sha"
$exists = & $script:AzExe acr repository show-tags -n $acr --repository timeclock --query "[?@=='$sha']" -o tsv 2>$null
if (-not $exists) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "catjs-timeclock-$sha"
    if (Test-Path $tmp) { git -C $repoRoot worktree remove --force $tmp 2>$null }
    git -C $repoRoot worktree add --detach $tmp $SourceRef 2>&1 | Out-Null
    try {
        Az acr build -r $acr -t "timeclock:$sha" -t 'timeclock:latest' (Join-Path $tmp 'apps/contoso-timeclock-java') -o none
    } finally {
        git -C $repoRoot worktree remove --force $tmp 2>$null
    }
}
Write-Host "    $image"

Step "Container Apps environment $EnvironmentName (VNet-integrated)"
if (-not (Exists containerapp env show -g $rg -n $EnvironmentName)) {
    $subnetId = Az network vnet subnet show -g $rg --vnet-name $t.vnet -n snet-aca --query id -o tsv
    Az containerapp env create -g $rg -n $EnvironmentName -l $loc --infrastructure-subnet-resource-id $subnetId `
        --enable-workload-profiles -o none
}

Step "Container app $AppName (managed identity, AcrPull)"
$dbUrl = "jdbc:postgresql://$($t.postgresFqdn):5432/timeclock?sslmode=require" +
    '&authenticationPluginClassName=com.azure.identity.extensions.jdbc.postgresql.AzurePostgresqlAuthenticationPlugin'
$envVars = @("DB_URL=$dbUrl", "DB_USER=$AppName", 'PORT=8080')
if (-not (Exists containerapp show -g $rg -n $AppName)) {
    Az containerapp create -g $rg -n $AppName --environment $EnvironmentName --system-assigned `
        --registry-server "$acr.azurecr.io" --registry-identity system --image $image `
        --ingress external --target-port 8080 --cpu 1 --memory 2Gi --min-replicas 1 --max-replicas 2 `
        --env-vars @envVars -o none
} else {
    Az containerapp update -g $rg -n $AppName --image $image --set-env-vars @envVars -o none
}
$app = Az containerapp show -g $rg -n $AppName --query "{fqdn:properties.configuration.ingress.fqdn, mi:identity.principalId}" -o json | ConvertFrom-Json

Step 'PostgreSQL: Entra role for the app identity'
python -c "import pg8000" 2>$null
if ($LASTEXITCODE) { python -m pip install -q pg8000 }
$env:CATJS_PG_HOST = $t.postgresFqdn
$env:CATJS_PG_USER = Az ad signed-in-user show --query userPrincipalName -o tsv
$env:CATJS_PG_TOKEN = Az account get-access-token --resource-type oss-rdbms --query accessToken -o tsv
$env:CATJS_APP = $AppName; $env:CATJS_APP_OID = $app.mi
try {
    @'
import os, ssl, pg8000.native as pg
def conn(db):
    return pg.Connection(os.environ["CATJS_PG_USER"], host=os.environ["CATJS_PG_HOST"], database=db,
                         password=os.environ["CATJS_PG_TOKEN"], ssl_context=ssl.create_default_context())
role, oid = os.environ["CATJS_APP"], os.environ["CATJS_APP_OID"]
c = conn("postgres")
if not c.run("SELECT 1 FROM pg_roles WHERE rolname = :r", r=role):
    c.run("SELECT * FROM pgaadauth_create_principal_with_oid(:r, :o, 'service', false, false)", r=role, o=oid)
c.close()
c = conn("timeclock")
q = '"' + role.replace('"', '""') + '"'
for sql in [
    f"GRANT CONNECT ON DATABASE timeclock TO {q}",
    f"GRANT USAGE ON SCHEMA timeclock TO {q}",
    f"GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA timeclock TO {q}",
    f"GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA timeclock TO {q}",
    f"GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA timeclock TO {q}",
    f"GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA timeclock TO {q}",
]:
    c.run(sql)
print(f"role {role}: granted on schema timeclock")
'@ | python -
    if ($LASTEXITCODE) { throw 'PostgreSQL role setup failed' }
} finally { Remove-Item Env:CATJS_PG_TOKEN -ErrorAction SilentlyContinue }

Step 'Restart and smoke test'
$rev = Az containerapp revision list -g $rg -n $AppName --query "[?properties.active].name | [0]" -o tsv
Az containerapp revision restart -g $rg -n $AppName --revision $rev -o none
$base = "https://$($app.fqdn)"
$health = $null
for ($i = 0; $i -lt 30; $i++) {
    try { $health = Invoke-RestMethod "$base/api/health" -TimeoutSec 20; if ($health.status -eq 'UP') { break } } catch { }
    Start-Sleep 10
}
if ($health.status -ne 'UP') { throw "Health check failed: $($health | ConvertTo-Json -Compress)" }
Write-Host "    /api/health: $($health | ConvertTo-Json -Compress)"
$units = Invoke-RestMethod "$base/api/units" -TimeoutSec 30
Write-Host "    /api/units: $(@($units).Count) org units"
$page = Invoke-WebRequest $base -UseBasicParsing -TimeoutSec 30
if ($page.Content -match 'Database error') { throw 'Dashboard shows a database error' }
Write-Host "    /: $($page.StatusCode)"

$rostering = Az webapp list -g $rg --query "[?starts_with(name,'app-catjs-rostering')].name | [0]" -o tsv
if ($rostering) {
    Step "Rostering ($rostering): TimeClockApiBase = $base"
    Az webapp config appsettings set -g $rg -n $rostering --settings "TimeClockApiBase=$base" -o none
}

$t | Add-Member -NotePropertyName timeClockUrl -NotePropertyValue $base -Force
$t | Add-Member -NotePropertyName containerRegistry -NotePropertyValue $acr -Force
$t | ConvertTo-Json | Set-Content $stateFile -Encoding utf8
Write-Host "`nTimeClock: $base" -ForegroundColor Green
