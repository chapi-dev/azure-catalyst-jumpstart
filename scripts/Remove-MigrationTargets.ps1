<#
.SYNOPSIS
    Removes what the guide created in Azure (chapter 16). Lists only - nothing is deleted without -Execute.

.DESCRIPTION
    Default scope: the migrated environment (rg-catjs-migrated) - SQL MI, PostgreSQL, App Service, Container Apps,
    registry, DMS, Microsoft Foundry, Log Analytics, backups. Soft-deleted Foundry accounts are purged so the names
    can be reused.
      -IncludeCatalystProject  also the Azure Catalyst projects (rg-azcatalyst-project) and the project identities'
                               role assignments outside that group (e.g. Contributor on the subscription, chapter 09);
                               its Key Vault is purged.
      -IncludeLab              also the jumpstart datacenter (Remove-Lab.ps1).
    Local state files with secrets (~/.azure-catalyst-jumpstart) are deleted for the removed parts.
    Deleting a SQL Managed Instance can take a while; the command waits for it.

.EXAMPLE
    ./scripts/Remove-MigrationTargets.ps1                                   # what would be deleted
    ./scripts/Remove-MigrationTargets.ps1 -IncludeCatalystProject -IncludeLab -Execute
#>
[CmdletBinding()]
param(
    [string] $MigratedResourceGroup = 'rg-catjs-migrated',
    [string] $CatalystResourceGroup = 'rg-azcatalyst-project',
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [switch] $IncludeCatalystProject,
    [switch] $IncludeLab,
    [switch] $Execute
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Exists($rg) { (az group exists -n $rg) -eq 'true' }
$state = Join-Path $HOME '.azure-catalyst-jumpstart'
$sub = az account show --query id -o tsv
$plan = [System.Collections.Generic.List[string]]::new()

Step "Migrated environment: $MigratedResourceGroup"
$foundry = @()
if (Exists $MigratedResourceGroup) {
    az resource list -g $MigratedResourceGroup --query '[].[type,name]' -o tsv |
        Sort-Object | ForEach-Object { Write-Host "    $_" }
    $foundry = @(az cognitiveservices account list -g $MigratedResourceGroup --query '[].{name:name,location:location}' -o json | ConvertFrom-Json)
    $plan.Add("delete resource group $MigratedResourceGroup (and its managed Container Apps group)")
    $foundry | ForEach-Object { $plan.Add("purge Foundry account $($_.name) ($($_.location))") }
} else { Write-Host '    not found' }

$projectPrincipals = @(); $outsideAssignments = @(); $catalystKv = $null
if ($IncludeCatalystProject) {
    Step "Azure Catalyst projects: $CatalystResourceGroup"
    if (Exists $CatalystResourceGroup) {
        $projectPrincipals = @(az resource list -g $CatalystResourceGroup --resource-type Microsoft.Migrate/migrateprojects `
            --query '[].identity.principalId' -o tsv | Where-Object { $_ })
        foreach ($p in $projectPrincipals) {
            $outsideAssignments += @(az role assignment list --assignee $p --all --query '[].{id:id,role:roleDefinitionName,scope:scope}' -o json |
                ConvertFrom-Json | Where-Object { $_.scope -notmatch "/resourceGroups/($CatalystResourceGroup|$MigratedResourceGroup)(/|$)" })
        }
        $catalystKv = az keyvault list -g $CatalystResourceGroup --query '[0].name' -o tsv
        az resource list -g $CatalystResourceGroup --resource-type Microsoft.Migrate/migrateprojects --query '[].name' -o tsv |
            ForEach-Object { Write-Host "    project $_" }
        $outsideAssignments | ForEach-Object { $plan.Add("remove role assignment '$($_.role)' on $($_.scope -replace "/subscriptions/$sub", '/subscriptions/<sub>')") }
        $plan.Add("delete resource group $CatalystResourceGroup")
        if ($catalystKv) { $plan.Add("purge Key Vault $catalystKv") }
    } else { Write-Host '    not found' }
}
if ($IncludeLab) {
    Step "Jumpstart datacenter: $LabResourceGroup"
    if (Exists $LabResourceGroup) { $plan.Add("delete resource group $LabResourceGroup and purge its Key Vault (Remove-Lab.ps1)") } else { Write-Host '    not found' }
}

Step 'Plan'
$plan | ForEach-Object { Write-Host "    - $_" }
if (-not $Execute) { Write-Host "`nNothing deleted. Re-run with -Execute to apply." -ForegroundColor Yellow; return }

if (Exists $MigratedResourceGroup) {
    Step "Deleting $MigratedResourceGroup (SQL MI deletion can take a while)"
    az group delete -n $MigratedResourceGroup --yes
    foreach ($f in $foundry) { az cognitiveservices account purge -g $MigratedResourceGroup -n $f.name -l $f.location 2>$null; Write-Host "    purged $($f.name)" }
    Remove-Item (Join-Path $state 'migration-target.json'), (Join-Path $state 'postgres.json') -ErrorAction SilentlyContinue
}
if ($IncludeCatalystProject -and (Exists $CatalystResourceGroup)) {
    Step "Deleting $CatalystResourceGroup"
    $outsideAssignments | ForEach-Object { az role assignment delete --ids $_.id -o none; Write-Host "    removed $($_.role) on $($_.scope)" }
    az group delete -n $CatalystResourceGroup --yes
    if ($catalystKv) { az keyvault purge -n $catalystKv 2>$null; Write-Host "    purged $catalystKv" }
}
if ($IncludeLab) {
    & (Join-Path $PSScriptRoot 'Remove-Lab.ps1') -ResourceGroupName $LabResourceGroup
    Remove-Item (Join-Path $state "$LabResourceGroup.json") -ErrorAction SilentlyContinue
}
Write-Host "`nDone. Check the Entra ID app registrations / GitHub branches you created yourself (chapter 16)." -ForegroundColor Green
