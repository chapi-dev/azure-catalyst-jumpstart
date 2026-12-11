# Contoso Rostering - notification service (runs on WEB01 as a startup scheduled task).
# Legacy "always on" service of the rostering platform: keeps a SQL Server session to ContosoRoster and an HTTP
# keep-alive session to the TimeClock API, polling for roster changes and staff on shift.
# Long-lived connections are also what Azure Catalyst agentless dependency analysis needs to see.
$ErrorActionPreference = 'Continue'
[xml]$cfg = Get-Content 'C:\inetpub\ContosoRostering\Web.config'
$cs = ($cfg.configuration.connectionStrings.add | Where-Object name -eq 'ContosoRoster').connectionString + ';Pooling=false;Application Name=ContosoRosterNotifier'
$api = ($cfg.configuration.appSettings.add | Where-Object key -eq 'TimeClockApiBase').value.TrimEnd('/')
$log = 'C:\ContosoLogs\notifier.log'
function Write-Log($m) { Add-Content -Path $log -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) }

[System.Net.ServicePointManager]::MaxServicePointIdleTime = 120000
while ($true) {
    $conn = $null
    try {
        $conn = New-Object System.Data.SqlClient.SqlConnection $cs
        $conn.Open()
        Write-Log 'Connected to ContosoRoster'
        $i = 0
        while ($true) {
            $cmd = $conn.CreateCommand()
            $cmd.CommandText = 'SELECT COUNT(*) FROM dbo.ShiftAssignments WHERE ShiftDate = CAST(GETDATE() AS DATE)'
            $shifts = $cmd.ExecuteScalar()
            # Tomcat closes idle keep-alive connections after ~20 s: poll every 10 s to keep it open.
            $req = [System.Net.HttpWebRequest]::Create("$api/api/health")
            $req.KeepAlive = $true; $req.Timeout = 15000
            $resp = $req.GetResponse(); $resp.Close()
            if ($i % 30 -eq 0) { Write-Log "Heartbeat: $shifts shifts today, TimeClock reachable" }
            $i++
            Start-Sleep -Seconds 10
        }
    } catch {
        Write-Log "Notifier error, retrying in 60s: $($_.Exception.Message)"
        if ($conn) { $conn.Dispose() }
        Start-Sleep -Seconds 60
    }
}
