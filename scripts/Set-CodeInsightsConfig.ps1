<#
.SYNOPSIS
    Fills the "code-insights-config.json" downloaded from Azure Catalyst (Add code insights > GitHub Copilot
    modernization > At scale) with the local paths of the lab applications, ready for `modernize assess`.

.DESCRIPTION
    Each web app in the file is mapped to its source folder in this repository by matching the workload
    description (Tomcat/timeclock -> apps/contoso-timeclock-java, IIS/Rostering -> apps/contoso-roster-web).
    The output file contains subscription IDs: keep it out of source control.

.EXAMPLE
    ./scripts/Set-CodeInsightsConfig.ps1 -Path ~/Downloads/code-insights-config.json -OutFile ~/Downloads/timeclock-config.json
    modernize assess --source ~/Downloads/timeclock-config.json --output-path C:\lab-modernize\timeclock
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Path,
    [string] $OutFile
)
$ErrorActionPreference = 'Stop'

$appsRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'apps'
$map = @(
    @{ Pattern = 'timeclock|Tomcat';           Name = 'contoso-timeclock-java' }
    @{ Pattern = 'Rostering|Roster|IIS';        Name = 'contoso-roster-web' }
)

$config = Get-Content $Path -Raw | ConvertFrom-Json
$repos = @{}
foreach ($app in $config.apps) {
    $match = $map | Where-Object { $app.description -match $_.Pattern } | Select-Object -First 1
    if (-not $match) { throw "No lab application matches '$($app.description)'." }
    $app.repos = @($match.Name)
    $repos[$match.Name] = [pscustomobject]@{ name = $match.Name; path = (Join-Path $appsRoot $match.Name) }
    Write-Host "Mapped: $($app.description) -> apps/$($match.Name)"
}
$config.repos = @($repos.Values)

if (-not $OutFile) { $OutFile = $Path }
$config | ConvertTo-Json -Depth 10 | Set-Content $OutFile -Encoding utf8
Write-Host "Config ready: $OutFile"
Write-Host "Next: modernize assess --source `"$OutFile`" --output-path <folder>"
