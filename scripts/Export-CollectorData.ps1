<#
.SYNOPSIS
    Copies the latest Azure Catalyst Collector export ZIP from APPL02 to this machine (chapter 05), ready to import
    into the Oracle project.

.DESCRIPTION
    APPL02 > host (PowerShell Direct) > the 'transfer' container of the migration storage account (short SAS) >
    your Downloads folder. Run it after selecting Export in the Collector.
    Requires New-MigrationTarget.ps1 (reads ~/.azure-catalyst-jumpstart/migration-target.json).
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $Destination = (Join-Path $HOME 'Downloads')
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force
$t = Get-Content (Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json') -Raw | ConvertFrom-Json
$lab = (Get-Content (Join-Path $HOME ".azure-catalyst-jumpstart/$LabResourceGroup.json") -Raw | ConvertFrom-Json).labGuestPassword

$exp = (Get-Date).ToUniversalTime().AddMinutes(30).ToString('yyyy-MM-ddTHH:mmZ')
$sas = az storage container generate-sas --account-name $t.storageAccount -n transfer --permissions cw `
    --expiry $exp --https-only --as-user --auth-mode login -o tsv 2>$null

$script = @"
`$ErrorActionPreference='Stop'
`$cred=New-Object PSCredential('Administrator',(ConvertTo-SecureString '$lab' -AsPlainText -Force))
`$s=New-PSSession -VMName APPL02 -Credential `$cred
`$p=Invoke-Command -Session `$s -ScriptBlock { (Get-ChildItem 'C:\ProgramData\Microsoft Azure\OfflineData' -Filter *.zip | Sort LastWriteTime -Desc | Select -First 1).FullName }
if(-not `$p){ throw 'No export ZIP found in C:\ProgramData\Microsoft Azure\OfflineData - select Export in the Collector first.' }
New-Item -ItemType Directory C:\Lab\oracle -Force | Out-Null
Copy-Item -FromSession `$s `$p C:\Lab\oracle\ -Force; Remove-PSSession `$s
`$f=Get-Item (Join-Path C:\Lab\oracle (Split-Path `$p -Leaf))
Invoke-WebRequest -Uri "https://$($t.storageAccount).blob.core.windows.net/transfer/`$(`$f.Name)?$sas" -Method Put -InFile `$f.FullName -Headers @{'x-ms-blob-type'='BlockBlob'} -UseBasicParsing | Out-Null
`$f.Name
"@
$name = (Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script $script).Trim()
$out = Join-Path $Destination $name
az storage blob download --account-name $t.storageAccount -c transfer -n $name -f $out --auth-mode login -o none 2>$null
Get-Item $out | Select-Object FullName, Length, LastWriteTime
Write-Host 'Import it in the Oracle project: Discover > Import (Azure Catalyst Collector ZIP).' -ForegroundColor Green
