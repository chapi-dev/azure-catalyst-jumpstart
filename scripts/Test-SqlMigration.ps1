<#
.SYNOPSIS
    Validates the SQL Server -> Azure SQL Managed Instance migration (chapters 09 and 10): SQL01 vs. the MI.

.DESCRIPTION
    Read-only by default. For ContosoRoster and ContosoRosterArchive it compares, source vs. target:
      - rows per table, user objects per type, compatibility level and Service Broker state;
      - and runs the cross-database view dbo.vw_AllAssignmentsWithArchive on the MI (the reason we chose MI).
    A row difference after the cutover means the legacy app still wrote to SQL01 after the backup.

    -CompatibilityLevel 160 raises both databases on the MI after validation (the restore keeps 130 from
    SQL Server 2016). Test the application before doing this in production.

    Source: az vm run-command on the Hyper-V host + PowerShell Direct to SQL01 (no inbound connectivity).
    Target: opens the MI public endpoint for your IP only during the check (go-sqlcmd, Entra ID via az CLI) and
    always closes it again. Requires New-MigrationTarget.ps1 state and go-sqlcmd (winget install Microsoft.Sqlcmd).
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string[]] $Databases = @('ContosoRoster', 'ContosoRosterArchive'),
    [ValidateSet(0, 140, 150, 160)] [int] $CompatibilityLevel = 0
)
$ErrorActionPreference = 'Stop'
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$lab = (Get-Content (Join-Path $HOME ".azure-catalyst-jumpstart/$LabResourceGroup.json") -Raw | ConvertFrom-Json).labGuestPassword
$rg = $t.resourceGroup
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue) -and (Test-Path "$env:ProgramFiles\SqlCmd\sqlcmd.exe")) { $env:Path = "$env:ProgramFiles\SqlCmd;$env:Path" }
if (-not (Get-Command sqlcmd -ErrorAction SilentlyContinue)) { throw 'go-sqlcmd not found: winget install Microsoft.Sqlcmd' }

# One line per fact: <db>|<key>|<value>. Runs unchanged on SQL Server 2016 and on the MI.
$query = @'
SET NOCOUNT ON;
SELECT DB_NAME() + '|rows:' + s.name + '.' + t.name + '|' + CAST(SUM(p.row_count) AS varchar(20))
FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id
JOIN sys.dm_db_partition_stats p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE t.is_ms_shipped = 0 GROUP BY s.name, t.name;
SELECT DB_NAME() + '|objects:' + type_desc + '|' + CAST(COUNT(*) AS varchar(10))
FROM sys.objects WHERE is_ms_shipped = 0 AND type IN ('U','V','P','FN','IF','TF','TR') GROUP BY type_desc;
SELECT DB_NAME() + '|compatibility_level|' + CAST(compatibility_level AS varchar(5))
     + CHAR(10) + DB_NAME() + '|service_broker|' + CAST(is_broker_enabled AS varchar(1))
FROM sys.databases WHERE name = DB_NAME();
'@
function ConvertTo-Facts([string[]] $lines) {
    $h = @{}
    foreach ($l in $lines) { $p = "$l".Trim() -split '\|'; if ($p.Count -eq 3) { $h["$($p[0])|$($p[1])"] = $p[2] } }
    $h
}

Step 'Source: SQL01 (SQL Server 2016) through the Hyper-V host'
$q64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($query))
$dbList = ($Databases | ForEach-Object { "'$_'" }) -join ','
$src = Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script @"
`$ErrorActionPreference='Stop'
`$cred=New-Object PSCredential('Administrator',(ConvertTo-SecureString '$lab' -AsPlainText -Force))
Invoke-Command -VMName SQL01 -Credential `$cred -ScriptBlock {
  `$q=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$q64'))
  foreach(`$db in @($dbList)){ & sqlcmd -S . -E -b -d `$db -h -1 -W -Q `$q }
}
"@
$source = ConvertTo-Facts ($src -split "`n")
if (-not $source.Count) { throw "No data from SQL01: $src" }

Step "Target: $($t.sqlMi) (temporary public endpoint, your IP only)"
$ip = (Invoke-RestMethod https://api.ipify.org).Trim()
$publicHost = $t.sqlMiFqdn -replace "^$($t.sqlMi)\.", "$($t.sqlMi).public."
$sqlArgs = @('-S', "tcp:$publicHost,3342", '--authentication-method', 'ActiveDirectoryAzCli', '-b', '-h', '-1', '-W')
$tgtLines = @(); $viewRows = $null
try {
    az network nsg rule create -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 --priority 300 --direction Inbound `
        --access Allow --protocol Tcp --source-address-prefixes $ip --destination-port-ranges 3342 -o none
    if ($LASTEXITCODE) { throw 'NSG rule failed' }
    az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled true -o none
    if ($LASTEXITCODE) { throw 'Enabling the public endpoint failed (is the MI running? az sql mi start ...)' }
    foreach ($db in $Databases) {
        $out = & sqlcmd @sqlArgs -d $db -Q $query
        if ($LASTEXITCODE) { throw "Query failed on $db`: $out" }
        $tgtLines += $out
    }
    $viewRows = (& sqlcmd @sqlArgs -d ContosoRoster -Q 'SET NOCOUNT ON; SELECT COUNT(*) FROM dbo.vw_AllAssignmentsWithArchive' | Select-Object -First 1).Trim()
    if ($CompatibilityLevel) {
        foreach ($db in $Databases) {
            & sqlcmd @sqlArgs -d master -Q "ALTER DATABASE [$db] SET COMPATIBILITY_LEVEL = $CompatibilityLevel"
            if ($LASTEXITCODE) { throw "ALTER DATABASE $db failed" }
            Write-Host "    $db -> compatibility level $CompatibilityLevel"
        }
    }
} finally {
    Write-Host '    closing the public endpoint'
    az sql mi update -g $rg -n $t.sqlMi --public-data-endpoint-enabled false -o none 2>$null
    az network nsg rule delete -g $rg --nsg-name nsg-sqlmi -n allow-admin-3342 -o none 2>$null
}
$target = ConvertTo-Facts $tgtLines

Step 'Comparison'
$rows = foreach ($k in (@($source.Keys) + @($target.Keys) | Sort-Object -Unique)) {
    $s = $source[$k]; $d = $target[$k]
    [pscustomobject]@{ Database = ($k -split '\|')[0]; Check = ($k -split '\|')[1]; SQL01 = $s; SqlMI = $d; Match = ($s -eq $d) }
}
$rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
Write-Host "    cross-database view dbo.vw_AllAssignmentsWithArchive on the MI: $viewRows rows"

$dataDiff = @($rows | Where-Object { -not $_.Match -and $_.Check -match '^(rows|objects):' })
if ($dataDiff) {
    Write-Host "$($dataDiff.Count) row/object difference(s) - writes on SQL01 after the backup? Stop the legacy app before the final backup." -ForegroundColor Yellow
    exit 1
}
Write-Host 'Data and objects match.' -ForegroundColor Green
