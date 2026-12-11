<#
.SYNOPSIS
  Keeps the Hyper-V host running (e.g. overnight, so discovery, software inventory and dependency
  analysis keep collecting data).

.DESCRIPTION
  - Disables the lab daily auto-shutdown schedule (re-enable with -RestoreAutoShutdown).
  - Starts the host if it is not running.
  - With -WatchUntil, checks every -IntervalMinutes and starts the host again if something else
    deallocated it (some managed tenants run their own nightly cost automation). Keeps this machine
    awake while it runs and logs to ~/.azure-catalyst-jumpstart/keep-running.log.

.EXAMPLE
  ./scripts/Keep-LabRunning.ps1 -WatchUntil (Get-Date).AddHours(12)
.EXAMPLE
  ./scripts/Keep-LabRunning.ps1 -RestoreAutoShutdown
#>
[CmdletBinding()]
param(
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart',
    [string] $VmName = 'vm-catjs-hvhost',
    [datetime] $WatchUntil,
    [int] $IntervalMinutes = 10,
    [switch] $RestoreAutoShutdown
)
$ErrorActionPreference = 'Stop'
$log = Join-Path $HOME '.azure-catalyst-jumpstart/keep-running.log'
New-Item -ItemType Directory -Force -Path (Split-Path $log) | Out-Null
function Write-Log([string] $m) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
    Write-Host $line; Add-Content -Path $log -Value $line
}

$schedule = "shutdown-computevm-$VmName"
$state = if ($RestoreAutoShutdown) { 'Enabled' } else { 'Disabled' }
az resource update -g $ResourceGroupName -n $schedule --resource-type Microsoft.DevTestLab/schedules `
    --set properties.status=$state -o none
Write-Log "Lab auto-shutdown schedule: $state"
if ($RestoreAutoShutdown) { return }

function Confirm-Running {
    $power = az vm show -d -g $ResourceGroupName -n $VmName --query powerState -o tsv 2>$null
    if ($LASTEXITCODE -ne 0) { Write-Log "WARN cannot read power state (network/login?)"; return }
    if ($power -ne 'VM running') {
        Write-Log "Host is '$power' - starting it"
        az vm start -g $ResourceGroupName -n $VmName -o none 2>$null
        if ($LASTEXITCODE -eq 0) { Write-Log 'Host started (nested VMs auto-start in ~5 minutes)' }
        else { Write-Log 'WARN start failed, will retry next round' }
    } else { Write-Log 'Host running' }
}

Confirm-Running
if (-not $WatchUntil) { return }

# Keep this machine awake while watching (ES_CONTINUOUS | ES_SYSTEM_REQUIRED).
Add-Type -Namespace Native -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
[void][Native.Power]::SetThreadExecutionState([uint32]'0x80000001')
try {
    Write-Log "Watching every $IntervalMinutes min until $WatchUntil"
    while ((Get-Date) -lt $WatchUntil) {
        Start-Sleep -Seconds ($IntervalMinutes * 60)
        Confirm-Running
    }
    Write-Log 'Watch finished'
} finally {
    [void][Native.Power]::SetThreadExecutionState([uint32]'0x80000000')
}
