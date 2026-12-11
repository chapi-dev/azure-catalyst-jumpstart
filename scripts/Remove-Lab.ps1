<#
.SYNOPSIS
  Deletes the whole jumpstart (resource group) and purges the soft-deleted Key Vault so the
  lab can be redeployed with the same names.
  Azure Catalyst projects / migrated resources created during the guide live in other resource
  groups - remove them separately (see docs/cleanup.md).
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart'
)
$ErrorActionPreference = 'Stop'
if ((az group exists -n $ResourceGroupName) -ne 'true') { Write-Host "$ResourceGroupName does not exist."; return }
$kv = az keyvault list -g $ResourceGroupName --query '[0].name' -o tsv
if ($PSCmdlet.ShouldProcess($ResourceGroupName, 'Delete resource group')) {
    az group delete -n $ResourceGroupName --yes
    if ($kv) { az keyvault purge -n $kv 2>$null; Write-Host "Key Vault $kv purged." }
    Write-Host "$ResourceGroupName deleted."
}
