# Runs INSIDE every Windows guest (via PowerShell Direct) right after first boot.
# Static IP, hosts file, WinRM/ICMP for agentless discovery, no surprise reboots.
param(
    [string] $Ip,
    [int] $PrefixLength,
    [string] $Gateway,
    [string[]] $Dns,
    [string] $HostsBlock
)
$ErrorActionPreference = 'Stop'

$nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Sort-Object ifIndex | Select-Object -First 1
$current = Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
if (-not ($current | Where-Object IPAddress -eq $Ip)) {
    Set-NetIPInterface -InterfaceIndex $nic.ifIndex -Dhcp Disabled
    $current | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
    Get-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false
    New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress $Ip -PrefixLength $PrefixLength -DefaultGateway $Gateway | Out-Null
}
Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $Dns
Start-Sleep -Seconds 5
Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private

$hosts = "$env:windir\System32\drivers\etc\hosts"
if (-not (Select-String -Path $hosts -Pattern 'catalyst-lab' -Quiet)) { Add-Content -Path $hosts -Value $HostsBlock }

# Agentless discovery / dependency analysis needs WinRM and ICMP.
Enable-PSRemoting -Force -SkipNetworkProfileCheck | Out-Null
Set-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' -RemoteAddress Any -ErrorAction SilentlyContinue
Enable-NetFirewallRule -DisplayGroup 'File and Printer Sharing' -ErrorAction SilentlyContinue
Enable-NetFirewallRule -DisplayGroup 'Windows Management Instrumentation (WMI)' -ErrorAction SilentlyContinue

# Lab VMs must not reboot on their own in the middle of a demo.
$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
New-Item -Path $wu -Force | Out-Null
Set-ItemProperty -Path $wu -Name NoAutoUpdate -Value 1 -Type DWord

# IE Enhanced Security off for admins (makes browsing local apps painless).
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\{A509B1A7-37EF-4b3f-8CFC-4F3A74704073}' -Name IsInstalled -Value 0 -ErrorAction SilentlyContinue
"$env:COMPUTERNAME configured with $Ip"
