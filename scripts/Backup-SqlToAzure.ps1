<#
.SYNOPSIS
    Takes FULL backups (WITH CHECKSUM) of ContosoRoster and ContosoRosterArchive on SQL01 and uploads them to the
    backup storage account (one container per database), ready for the Catalyst execution plan (chapter 09).

.DESCRIPTION
    Runs through the Azure control plane only (az vm run-command on the Hyper-V host, PowerShell Direct to SQL01),
    so it works when the lab has no inbound connectivity. Uses a 3-hour, create/write-only SAS.
    Requires New-MigrationTarget.ps1 to have been run (reads ~/.azure-catalyst-jumpstart/migration-target.json).
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string[]] $Databases = @('ContosoRoster', 'ContosoRosterArchive')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$lab = (Get-Content (Join-Path $HOME ".azure-catalyst-jumpstart/$LabResourceGroup.json") -Raw | ConvertFrom-Json).labGuestPassword

$exp = (Get-Date).ToUniversalTime().AddHours(3).ToString('yyyy-MM-ddTHH:mmZ')
# User delegation SAS (Entra ID) per container - shared keys are disabled on the account
$sasByDb = @{}
foreach ($db in $Databases) {
    $sasByDb[$db] = az storage container generate-sas --account-name $t.storageAccount -n $db.ToLower() --permissions cw `
        --expiry $exp --https-only --as-user --auth-mode login -o tsv 2>$null
    if (-not $sasByDb[$db]) { throw "Could not create a user delegation SAS for $($db.ToLower()) (need Storage Blob Data Contributor)." }
}
$sasMap = ($Databases | ForEach-Object { "'$_'='$($sasByDb[$_])'" }) -join ';'
$dbList = ($Databases | ForEach-Object { "'$_'" }) -join ','

$script = @"
`$ErrorActionPreference='Stop'
`$cred=New-Object PSCredential('Administrator',(ConvertTo-SecureString '$lab' -AsPlainText -Force))
`$s=New-PSSession -VMName SQL01 -Credential `$cred
Invoke-Command -Session `$s -ScriptBlock {
  New-Item -ItemType Directory C:\Backups -Force | Out-Null
  foreach(`$db in @($dbList)){
    `$f="C:\Backups\`$db.bak"; Remove-Item `$f -EA SilentlyContinue
    & sqlcmd -S . -E -b -Q "BACKUP DATABASE [`$db] TO DISK=N'`$f' WITH CHECKSUM, INIT, FORMAT" | Out-Null
    if(`$LASTEXITCODE){ throw "backup `$db failed" }
  }
}
New-Item -ItemType Directory C:\Lab\sqlbak -Force | Out-Null
`$sas=@{$sasMap}
foreach(`$db in @($dbList)){
  Copy-Item -FromSession `$s "C:\Backups\`$db.bak" "C:\Lab\sqlbak\`$db.bak" -Force
  `$u="https://$($t.storageAccount).blob.core.windows.net/`$(`$db.ToLower())/`$db.bak?`$(`$sas[`$db])"
  Invoke-WebRequest -Uri `$u -Method Put -InFile "C:\Lab\sqlbak\`$db.bak" -Headers @{'x-ms-blob-type'='BlockBlob'} -UseBasicParsing | Out-Null
  "uploaded `$(`$db.ToLower())/`$db.bak (`$((Get-Item "C:\Lab\sqlbak\`$db.bak").Length) bytes)"
}
Remove-PSSession `$s
"@
Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script $script
Write-Host "`nExecution plan inputs: backupBlobContainerName = <database lower-case>, lastBackupFileName = <Database>.bak" -ForegroundColor Green
