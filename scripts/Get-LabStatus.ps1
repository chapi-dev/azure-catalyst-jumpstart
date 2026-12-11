<#
.SYNOPSIS
  Shows the build progress of the nested datacenter (reads C:\CatalystLab\status.json on the host).
.EXAMPLE
  ./scripts/Get-LabStatus.ps1
  ./scripts/Get-LabStatus.ps1 -Watch
#>
[CmdletBinding()]
param(
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart',
    [string] $VmName = 'vm-catjs-hvhost',
    [switch] $Watch,
    [int] $IntervalSeconds = 120
)
$ErrorActionPreference = 'Stop'

do {
    $raw = az vm run-command invoke -g $ResourceGroupName -n $VmName --command-id RunPowerShellScript `
        --scripts "if (Test-Path C:\CatalystLab\status.json) { Get-Content C:\CatalystLab\status.json -Raw } else { '{""overall"":""bootstrapping"",""steps"":[]}' }" `
        --query 'value[0].message' -o tsv 2>&1
    if ($LASTEXITCODE -ne 0) { Write-Warning "Host not reachable yet: $raw" }
    else {
        $status = $raw | ConvertFrom-Json
        $color = switch ($status.overall) { 'ready' { 'Green' } 'failed' { 'Red' } default { 'Yellow' } }
        Write-Host ("`n[{0}] Lab status: {1}" -f (Get-Date -Format 'HH:mm:ss'), $status.overall.ToUpper()) -ForegroundColor $color
        $status.steps | Sort-Object time | Format-Table step, state, time, detail -AutoSize | Out-String | Write-Host
        if ($status.overall -in 'ready', 'failed') { break }
    }
    if ($Watch) { Start-Sleep -Seconds $IntervalSeconds }
} while ($Watch)
