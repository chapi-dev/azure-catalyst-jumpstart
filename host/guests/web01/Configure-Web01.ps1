# Runs INSIDE WEB01 (via PowerShell Direct). Installs IIS + ASP.NET 4.x, publishes the legacy
# "Contoso Rostering" Web Forms app (compiled on the fly by ASP.NET) and a traffic generator.
param(
    [Parameter(Mandatory)] [string] $Password,
    [Parameter(Mandatory)] [string] $SqlServer,
    [Parameter(Mandatory)] [string] $TimeClockApiBase
)
$ErrorActionPreference = 'Stop'

Install-WindowsFeature Web-Server, Web-Asp-Net45, Web-Net-Ext45, Web-ISAPI-Ext, Web-ISAPI-Filter,
    Web-Mgmt-Console, Web-Http-Logging, Web-Request-Monitor, NET-Framework-45-ASPNET | Out-Null
Import-Module WebAdministration

$site = 'C:\inetpub\ContosoRostering'
New-Item -ItemType Directory -Force -Path $site, 'C:\ContosoLogs', 'C:\ContosoTraffic' | Out-Null
Copy-Item -Path 'C:\Setup\web\*' -Destination $site -Recurse -Force

$webConfig = Join-Path $site 'Web.config'
(Get-Content $webConfig -Raw).
    Replace('{{SQL_SERVER}}', $SqlServer).
    Replace('{{PASSWORD}}', $Password).
    Replace('{{TIMECLOCK_API}}', $TimeClockApiBase) | Set-Content $webConfig -Encoding utf8

if (-not (Test-Path 'IIS:\AppPools\ContosoRosteringPool')) {
    New-WebAppPool -Name 'ContosoRosteringPool' | Out-Null
    Set-ItemProperty 'IIS:\AppPools\ContosoRosteringPool' -Name managedRuntimeVersion -Value 'v4.0'
}
Get-Website -Name 'Default Web Site' -ErrorAction SilentlyContinue | Stop-Website
if (-not (Get-Website -Name 'ContosoRostering' -ErrorAction SilentlyContinue)) {
    New-Website -Name 'ContosoRostering' -PhysicalPath $site -Port 80 -ApplicationPool 'ContosoRosteringPool' -Force | Out-Null
}
Start-Website -Name 'ContosoRostering'

# The app writes its own log files to a local folder (a classic cloud anti-pattern).
$acl = Get-Acl 'C:\ContosoLogs'
$rule = New-Object Security.AccessControl.FileSystemAccessRule('IIS AppPool\ContosoRosteringPool', 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
$acl.AddAccessRule($rule); Set-Acl 'C:\ContosoLogs' $acl

if (-not (Get-NetFirewallRule -Name 'HTTP-80' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'HTTP-80' -DisplayName 'HTTP 80' -Protocol TCP -LocalPort 80 -Direction Inbound -Action Allow | Out-Null
}

# Ward managers "using" the app every 5 minutes: keeps WEB01 -> SQL01 and WEB01 -> JAVA01
# connections alive so Azure Catalyst agentless dependency analysis can see them.
Set-Content -Path 'C:\ContosoTraffic\Invoke-WardManagerTraffic.ps1' -Encoding utf8 -Value @'
$depts = 'ED','ICU','PED','SUR','IMD','MAT'
$urls = @(
    'http://localhost/Default.aspx?dept=' + ($depts | Get-Random),
    'http://localhost/Coverage.aspx',
    'http://localhost/Staff.aspx?emp=EMP-' + (Get-Random -Minimum 1001 -Maximum 1121),
    'http://localhost/Staff.aspx?emp=EMP-' + (Get-Random -Minimum 1001 -Maximum 1121)
)
foreach ($u in $urls) { try { Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 60 | Out-Null } catch { } }
'@
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\ContosoTraffic\Invoke-WardManagerTraffic.ps1'
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(2) -RepetitionInterval (New-TimeSpan -Minutes 5)
Register-ScheduledTask -TaskName 'Contoso-WardManagerTraffic' -Action $action -Trigger $trigger -User 'SYSTEM' -Force | Out-Null
# Rostering notification service: long-lived SQL + HTTP keep-alive connections (see Rostering-Notifier.ps1).
Copy-Item 'C:\Setup\Rostering-Notifier.ps1' 'C:\ContosoTraffic\Rostering-Notifier.ps1' -Force
$na = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\ContosoTraffic\Rostering-Notifier.ps1'
$ns = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName 'Contoso-RosteringNotifier' -Action $na -Trigger (New-ScheduledTaskTrigger -AtStartup) -Settings $ns -User 'SYSTEM' -Force | Out-Null
Start-ScheduledTask -TaskName 'Contoso-RosteringNotifier'
'WEB01 ready'
