<#
.SYNOPSIS
  Phase 1 of the host build. Runs once from the Custom Script Extension.
  Prepares the data disk, installs Hyper-V, registers Build-Lab.ps1 as a startup
  task and reboots. Build-Lab.ps1 then builds the nested datacenter.
#>
param(
    [Parameter(Mandatory)] [string] $KeyVaultName,
    [string] $ArtifactsZip = (Join-Path $PSScriptRoot 'catalyst-lab-artifacts.zip')
)
$ErrorActionPreference = 'Stop'
$root = 'C:\CatalystLab'
New-Item -ItemType Directory -Force -Path "$root\logs", "$root\state" | Out-Null
Start-Transcript -Path "$root\logs\bootstrap.log" -Append | Out-Null

Write-Host 'Expanding lab artifacts'
Expand-Archive -Path $ArtifactsZip -DestinationPath $root -Force
@{ KeyVaultName = $KeyVaultName } | ConvertTo-Json | Set-Content "$root\settings.json" -Encoding utf8

Write-Host 'Preparing data disk V:'
if (-not (Get-Volume -DriveLetter V -ErrorAction SilentlyContinue)) {
    $disk = Get-Disk | Where-Object PartitionStyle -eq 'RAW' | Sort-Object Number | Select-Object -First 1
    if (-not $disk) { throw 'Data disk not found' }
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter V |
        Format-Volume -FileSystem NTFS -NewFileSystemLabel LabVMs -AllocationUnitSize 65536 -Confirm:$false | Out-Null
}

Write-Host 'Host quality-of-life settings'
# Server Manager off at logon, IE ESC off, local admins get full token over WinRM (appliance discovery).
Get-ScheduledTask -TaskName ServerManager -ErrorAction SilentlyContinue | Disable-ScheduledTask | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{A509B1A7-37EF-4b3f-8CFC-4F3A74704073}' -Name IsInstalled -Value 0 -ErrorAction SilentlyContinue
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{A509B1A8-37EF-4b3f-8CFC-4F3A74704073}' -Name IsInstalled -Value 0 -ErrorAction SilentlyContinue
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name LocalAccountTokenFilterPolicy -Value 1 -PropertyType DWord -Force | Out-Null

$task = 'CatalystLab-Build'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File $root\host\Build-Lab.ps1"
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 8) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null

$hv = Get-WindowsFeature -Name Hyper-V
if (-not $hv.Installed) {
    Write-Host 'Installing Hyper-V (reboot required)'
    Install-WindowsFeature -Name Hyper-V, Hyper-V-PowerShell, RSAT-Hyper-V-Tools -IncludeManagementTools | Out-Null
    @{ overall = 'rebooting'; updated = (Get-Date).ToString('s'); steps = @() } | ConvertTo-Json | Set-Content "$root\status.json" -Encoding utf8
    # Delay the reboot so the Custom Script Extension can report success.
    & shutdown.exe /r /t 60 /c 'Azure Catalyst Jumpstart: rebooting to enable Hyper-V'
} else {
    Write-Host 'Hyper-V already installed - starting the build task now'
    Start-ScheduledTask -TaskName $task
}
Stop-Transcript | Out-Null
exit 0
