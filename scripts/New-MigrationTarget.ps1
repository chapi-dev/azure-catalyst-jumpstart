<#
.SYNOPSIS
    Creates the Azure landing area for the migrated workloads (chapter 09): resource group, VNet and subnets,
    SQL Managed Instance (free offer), backup storage, and the permissions the Catalyst execution plan needs.

.DESCRIPTION
    Idempotent: existing resources are reused. The result is saved to
    ~/.azure-catalyst-jumpstart/migration-target.json and read by Backup-SqlToAzure.ps1, Export-CollectorData.ps1
    and Deploy-Rostering.ps1.

    The SQL MI is created with --no-wait (first instance in a subnet: 30 min to a few hours). Re-run the script
    later to finish the steps that need the MI identity (Storage Blob Data Reader on the backups).

.EXAMPLE
    ./scripts/New-MigrationTarget.ps1
#>
[CmdletBinding()]
param(
    [string] $Location = 'spaincentral',
    [string] $ResourceGroupName = 'rg-catjs-migrated',
    [string] $ProjectResourceGroup = 'rg-azcatalyst-project',
    [string] $ProjectName = 'azure-catalyst-jumpstart-project'
)
$ErrorActionPreference = 'Stop'
$script:AzExe = (Get-Command az -CommandType Application | Select-Object -First 1).Source
function Az { $out = & $script:AzExe @args 2>&1; if ($LASTEXITCODE) { throw "az $($args -join ' '): $out" }; $out }
function Exists { & $script:AzExe @args -o none 2>$null; $LASTEXITCODE -eq 0 }
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
$stateFile = Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json'

$sub = Az account show --query id -o tsv
$meId = Az ad signed-in-user show --query id -o tsv
$vnet = 'vnet-catjs-migrated'

Step "Resource group $ResourceGroupName ($Location)"
Az group create -n $ResourceGroupName -l $Location --tags Lab=azure-catalyst-jumpstart Purpose=MigrationTarget -o none

Step 'Network: VNet 10.20.0.0/16, snet-workloads, snet-sqlmi (delegated), snet-appsvc (delegated)'
if (-not (Exists network vnet show -g $ResourceGroupName -n $vnet)) {
    Az network vnet create -g $ResourceGroupName -n $vnet -l $Location --address-prefixes 10.20.0.0/16 `
        --subnet-name snet-workloads --subnet-prefixes 10.20.1.0/24 -o none
}
# Create only if missing: once SQL MI is deployed it manages these rules (network intent policy)
if (-not (Exists network nsg show -g $ResourceGroupName -n nsg-sqlmi)) { Az network nsg create -g $ResourceGroupName -n nsg-sqlmi -l $Location -o none }
if (-not (Exists network route-table show -g $ResourceGroupName -n rt-sqlmi)) { Az network route-table create -g $ResourceGroupName -n rt-sqlmi -l $Location -o none }
$subnets = Az network vnet subnet list -g $ResourceGroupName --vnet-name $vnet --query '[].name' -o tsv
if ($subnets -notcontains 'snet-sqlmi') {
    Az network vnet subnet create -g $ResourceGroupName --vnet-name $vnet -n snet-sqlmi --address-prefixes 10.20.8.0/24 `
        --delegations Microsoft.Sql/managedInstances --network-security-group nsg-sqlmi --route-table rt-sqlmi -o none
}
if ($subnets -notcontains 'snet-appsvc') {
    Az network vnet subnet create -g $ResourceGroupName --vnet-name $vnet -n snet-appsvc --address-prefixes 10.20.2.0/24 `
        --delegations Microsoft.Web/serverFarms -o none
}

Step 'Backup storage account (Entra ID only) + one container per database'
$sa = Az storage account list -g $ResourceGroupName --query "[?starts_with(name,'sacatjsmigbak')].name | [0]" -o tsv
if (-not $sa) {
    $sa = 'sacatjsmigbak' + (Get-Random -Maximum 9999)
    Az storage account create -g $ResourceGroupName -n $sa -l $Location --sku Standard_LRS --kind StorageV2 `
        --min-tls-version TLS1_2 --allow-blob-public-access false --allow-shared-key-access false -o none
}
$saId = Az storage account show -g $ResourceGroupName -n $sa --query id -o tsv
# Tenant automation may disable public network access later (audit policies + remediation): re-enable it.
# The lab host uploads the backups over the internet and DMS reads them from SQL MI.
Az storage account update -g $ResourceGroupName -n $sa --public-network-access Enabled --default-action Allow -o none
Az role assignment create --assignee-object-id $meId --assignee-principal-type User --role 'Storage Blob Data Contributor' --scope $saId -o none
foreach ($c in 'contosoroster', 'contosorosterarchive', 'transfer') {
    for ($i = 0; $i -lt 6; $i++) {   # new role assignments / network changes take a moment to apply
        & $script:AzExe storage container create --account-name $sa -n $c --auth-mode login -o none 2>$null
        if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 20
    }
    if ($LASTEXITCODE) { throw "Could not create container $c on $sa." }
}

Step 'SQL Managed Instance (free offer, Entra-only authentication)'
$mi = Az sql mi list -g $ResourceGroupName --query "[?starts_with(name,'sqlmi-catjs')].name | [0]" -o tsv
if (-not $mi) {
    $mi = 'sqlmi-catjs-' + (Get-Random -Maximum 9999)
    $upn = Az ad signed-in-user show --query userPrincipalName -o tsv
    $subnetId = Az network vnet subnet show -g $ResourceGroupName --vnet-name $vnet -n snet-sqlmi --query id -o tsv
    Az sql mi create -g $ResourceGroupName -n $mi -l $Location --subnet $subnetId --pricing-model Freemium `
        --edition GeneralPurpose --family Gen5 --capacity 4 --storage 64GB --license-type BasePrice `
        --enable-ad-only-auth --external-admin-principal-type User --external-admin-name $upn `
        --external-admin-sid $meId --assign-identity --no-wait -o none
    Write-Host "    $mi is being created (30 min to a few hours). Re-run this script when it is Ready." -ForegroundColor Yellow
}
$miInfo = Az sql mi show -g $ResourceGroupName -n $mi --query "{state:state,principal:identity.principalId,fqdn:fullyQualifiedDomainName,id:id}" -o json | ConvertFrom-Json

Step 'Permissions for the Catalyst project managed identity'
$projectId = "/subscriptions/$sub/resourceGroups/$ProjectResourceGroup/providers/Microsoft.Migrate/migrateprojects/$ProjectName"
$projectMi = Az resource show --ids $projectId --query identity.principalId -o tsv
if (-not $projectMi) { throw "Project $ProjectName has no managed identity yet - open Execution runs > Grant access in the portal first." }
$grants = @(
    @{ Role = 'Contributor'; Scope = "/subscriptions/$sub"; Why = 'SQL Migration Setup checks subscription access' }
    @{ Role = 'Storage Blob Data Contributor'; Scope = $saId; Why = 'read and validate the backups' }
    @{ Role = 'Role Based Access Control Administrator'; Scope = $saId; Why = 'grant the SQL MI read access to the backups' }
)
foreach ($g in $grants) {
    Az role assignment create --assignee-object-id $projectMi --assignee-principal-type ServicePrincipal `
        --role $g.Role --scope $g.Scope -o none
    Write-Host "    $($g.Role) - $($g.Why)"
}
if ($miInfo.principal) {
    Az role assignment create --assignee-object-id $miInfo.principal --assignee-principal-type ServicePrincipal `
        --role 'Storage Blob Data Reader' --scope $saId -o none
    Write-Host '    SQL MI identity: Storage Blob Data Reader on the backups'
}

$state = [ordered]@{
    subscriptionId = $sub; location = $Location; resourceGroup = $ResourceGroupName; vnet = $vnet
    storageAccount = $sa; storageAccountId = $saId
    sqlMi = $mi; sqlMiId = $miInfo.id; sqlMiFqdn = $miInfo.fqdn; sqlMiPrincipalId = $miInfo.principal; sqlMiState = $miInfo.state
    projectPrincipalId = $projectMi
}
New-Item -ItemType Directory (Split-Path $stateFile) -Force | Out-Null
$state | ConvertTo-Json | Set-Content $stateFile -Encoding utf8
Write-Host "`nSaved $stateFile" -ForegroundColor Green
[pscustomobject]$state | Format-List
Write-Host 'Execution plan parameters (Configure parameters):' -ForegroundColor Green
Write-Host "  targetSubscriptionId           = $sub"
Write-Host "  targetRegionName               = $Location"
Write-Host "  targetResourceGroupName        = $ResourceGroupName"
Write-Host "  backupStorageAccountResourceId = $saId"
Write-Host "  sqlMIResourceId                = $($miInfo.id)   (targetResourceAction = Validate)"
