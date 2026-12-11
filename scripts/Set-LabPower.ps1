<#
.SYNOPSIS
  Starts or stops (deallocates) the Hyper-V host. Nested VMs start/stop with the host.
  Stopped = no compute cost. Bastion, NAT Gateway and disks keep billing until you remove the lab.
.EXAMPLE
  ./scripts/Set-LabPower.ps1 -State Start
  ./scripts/Set-LabPower.ps1 -State Stop
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [ValidateSet('Start', 'Stop')] [string] $State,
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart',
    [string] $VmName = 'vm-catjs-hvhost'
)
$ErrorActionPreference = 'Stop'
if ($State -eq 'Start') {
    az vm start -g $ResourceGroupName -n $VmName -o none
    Write-Host "Host started. Nested VMs auto-start within ~5 minutes (staggered)."
} else {
    # Shut the nested VMs down cleanly first, then deallocate the host.
    az vm run-command invoke -g $ResourceGroupName -n $VmName --command-id RunPowerShellScript `
        --scripts 'Get-VM | Where-Object State -eq Running | Stop-VM -Force' -o none
    az vm deallocate -g $ResourceGroupName -n $VmName -o none
    Write-Host 'Host deallocated.'
}
