# Runs INSIDE SQL01 (via PowerShell Direct). Installs SQL Server 2016 SP3 as the default
# instance with mixed auth, opens 1433 and loads the ContosoRoster databases.
param(
    [Parameter(Mandatory)] [string] $Password
)
$ErrorActionPreference = 'Stop'
$setupRoot = 'C:\Setup'

if (-not (Get-Service MSSQLSERVER -ErrorAction SilentlyContinue)) {
    # Media and T-SQL scripts must live in different folders (C:\Setup\SQL == C:\Setup\sql on Windows).
    if (-not (Test-Path "$setupRoot\SQLMedia\setup.exe")) {
        Start-Process "$setupRoot\SQLEXPR_x64_ENU.exe" -ArgumentList "/Q /X:$setupRoot\SQLMedia" -Wait
    }
    # SQL setup is run as SYSTEM through a one-shot scheduled task: it is the most
    # reliable non-interactive context (remote sessions sometimes break setup rules).
    $setupArgs = @(
        '/Q', '/ACTION=Install', '/FEATURES=SQLENGINE', '/INSTANCENAME=MSSQLSERVER',
        '/SQLSVCACCOUNT="NT Service\MSSQLSERVER"', '/SQLSYSADMINACCOUNTS="BUILTIN\Administrators"',
        '/SECURITYMODE=SQL', "/SAPWD=$Password", '/TCPENABLED=1', '/NPENABLED=0',
        '/IACCEPTSQLSERVERLICENSETERMS', '/UPDATEENABLED=0', '/BROWSERSVCSTARTUPTYPE=Disabled'
    ) -join ' '
    $action = New-ScheduledTaskAction -Execute "$setupRoot\SQLMedia\setup.exe" -Argument $setupArgs
    Register-ScheduledTask -TaskName 'LabSqlSetup' -Action $action -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
    Start-ScheduledTask -TaskName 'LabSqlSetup'
    $deadline = (Get-Date).AddMinutes(45)
    do {
        Start-Sleep -Seconds 20
        $state = (Get-ScheduledTask -TaskName 'LabSqlSetup').State
    } while ($state -eq 'Running' -and (Get-Date) -lt $deadline)
    Unregister-ScheduledTask -TaskName 'LabSqlSetup' -Confirm:$false
    if (-not (Get-Service MSSQLSERVER -ErrorAction SilentlyContinue)) {
        $summary = Get-ChildItem 'C:\Program Files\Microsoft SQL Server\130\Setup Bootstrap\Log\Summary.txt' -ErrorAction SilentlyContinue
        throw "SQL Server setup failed. $(if ($summary) { Get-Content $summary.FullName -Raw })"
    }
}

# Fixed port 1433 on all IPs (Express installs may leave TCP on dynamic ports).
$tcp = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL13.MSSQLSERVER\MSSQLServer\SuperSocketNetLib\Tcp'
Set-ItemProperty "$tcp" -Name Enabled -Value 1
Set-ItemProperty "$tcp\IPAll" -Name TcpPort -Value '1433'
Set-ItemProperty "$tcp\IPAll" -Name TcpDynamicPorts -Value ''
Restart-Service MSSQLSERVER -Force
if (-not (Get-NetFirewallRule -Name 'SQL-1433' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'SQL-1433' -DisplayName 'SQL Server 1433' -Protocol TCP -LocalPort 1433 -Direction Inbound -Action Allow | Out-Null
}

function Invoke-SqlFile([string] $File, [string] $Database = 'master') {
    $cs = "Server=localhost;Database=$Database;User ID=sa;Password=$Password;Connect Timeout=30"
    $conn = New-Object System.Data.SqlClient.SqlConnection $cs
    $conn.Open()
    try {
        $script = (Get-Content $File -Raw -Encoding UTF8).Replace('{{PASSWORD}}', $Password)
        foreach ($batch in ($script -split '(?im)^\s*GO\s*$')) {
            if ($batch.Trim()) {
                $cmd = $conn.CreateCommand(); $cmd.CommandTimeout = 600; $cmd.CommandText = $batch; [void]$cmd.ExecuteNonQuery()
            }
        }
    } finally { $conn.Close() }
}

for ($i = 0; $i -lt 30; $i++) {
    try { Invoke-SqlFile -File "$setupRoot\sql\00-ping.sql"; break } catch { Start-Sleep -Seconds 10 }
}
Get-ChildItem "$setupRoot\sql" -Filter '*.sql' | Where-Object Name -ne '00-ping.sql' | Sort-Object Name | ForEach-Object {
    Write-Output "Running $($_.Name)"
    Invoke-SqlFile -File $_.FullName
}
'SQL01 ready'
