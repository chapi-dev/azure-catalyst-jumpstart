<#
.SYNOPSIS
    Fills the workload configuration CSV exported from an Azure Catalyst wave (Configure settings > Export file)
    with the lab's target services and migration methods, ready to upload with Validate file > Save settings.

.DESCRIPTION
    Rows are matched by the Workload column, so the script works with any subscription / project (the Id column
    is never touched). Values follow the supported combinations listed in the README inside the exported ZIP.

      Workload                              Target Service    MigrationMethod
      MSSQLSERVER / ContosoRoster(Archive)  SqlMI             AzureDatabaseMigrationService
      ora01:1521                            FlexServerPG      Others   (DMS is not supported in execution plans)
      ContosoRostering                      AzureAppService   Others   (modernized code, chapter 11)
      timeclock                             ContainerApps     Others   (modernized code, chapter 12)
      WEB01, SQL01, JAVA01, ORA01           None              NotApplicable (decommissioned after cut-over)

.EXAMPLE
    ./scripts/Set-WaveWorkloadSettings.ps1 -Path ~/Downloads/dl-xxxx.zip
    # writes ~/Downloads/<wave>-Configuration.csv - upload that file in the portal
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $Path,
    [string] $OutFile
)
$ErrorActionPreference = 'Stop'

$plan = [ordered]@{
    '^MSSQLSERVER / ContosoRoster(Archive)?$' = @('SqlMI', 'AzureDatabaseMigrationService')
    '^ora01:1521$'                            = @('FlexServerPG', 'Others')
    '^ContosoRostering$'                      = @('AzureAppService', 'Others')
    '^timeclock$'                             = @('ContainerApps', 'Others')
    '^(WEB01|SQL01|JAVA01|ORA01)$'            = @('None', 'NotApplicable')
}

$csvPath = $Path
if ($Path -like '*.zip') {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("wave-settings-" + [guid]::NewGuid().ToString('N'))
    Expand-Archive -Path $Path -DestinationPath $tmp
    $csvPath = (Get-ChildItem $tmp -Filter '*-Configuration.csv' | Select-Object -First 1).FullName
    if (-not $csvPath) { throw "No *-Configuration.csv found in $Path." }
}
if (-not $OutFile) { $OutFile = Join-Path (Split-Path $Path -Parent) (Split-Path $csvPath -Leaf) }

$rows = Import-Csv $csvPath -Encoding utf8
foreach ($row in $rows) {
    $match = $plan.Keys | Where-Object { $row.Workload -match $_ } | Select-Object -First 1
    if (-not $match) { Write-Warning "No setting for '$($row.Workload)' - left unchanged."; continue }
    $row.'Target Service' = $plan[$match][0]
    $row.MigrationMethod  = $plan[$match][1]
    '{0,-38} {1,-16} {2}' -f $row.Workload, $row.'Target Service', $row.MigrationMethod | Write-Host
}
$rows | Export-Csv $OutFile -NoTypeInformation -Encoding utf8NoBOM -UseQuotes AsNeeded
Write-Host "`nUpload this file in the wave: Configure settings > Browse > Validate file > Save settings"
Write-Host $OutFile
