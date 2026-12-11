<#
.SYNOPSIS
  Shows the lab credentials. Uses the local copy written by deploy.ps1
  (~/.azure-catalyst-jumpstart/<resource group>.json) or, with -FromKeyVault, reads Key Vault through the
  host's managed identity (Key Vault only has a private endpoint).
.EXAMPLE
  ./scripts/Get-LabCredential.ps1
  ./scripts/Get-LabCredential.ps1 -FromKeyVault
#>
[CmdletBinding()]
param(
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart',
    [string] $VmName = 'vm-catjs-hvhost',
    [switch] $FromKeyVault
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

$local = Join-Path $HOME ".azure-catalyst-jumpstart/$ResourceGroupName.json"
if (-not $FromKeyVault -and (Test-Path $local)) {
    $c = Get-Content $local -Raw | ConvertFrom-Json
    $user = $c.hostAdminUsername; $hostPwd = $c.hostAdminPassword; $labPwd = $c.labGuestPassword
} else {
    $kv = az keyvault list -g $ResourceGroupName --query '[0].name' -o tsv
    $user = Get-HostSecret -ResourceGroupName $ResourceGroupName -VmName $VmName -VaultName $kv -Name 'host-admin-username'
    $hostPwd = Get-HostSecret -ResourceGroupName $ResourceGroupName -VmName $VmName -VaultName $kv -Name 'host-admin-password'
    $labPwd = Get-HostSecret -ResourceGroupName $ResourceGroupName -VmName $VmName -VaultName $kv -Name 'lab-guest-password'
}
[pscustomobject]@{
    'Hyper-V host (Bastion)'  = "$user / $hostPwd"
    'Windows guests'          = "Administrator / $labPwd"
    'Linux guests'            = "labadmin / $labPwd"
    'SQL Server'              = "sa, contoso_app, catalyst_discovery / $labPwd"
    'Oracle'                  = "system, timeclock, C##CATALYST / $labPwd"
} | Format-List
