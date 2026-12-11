<#
.SYNOPSIS
    Approves a manual step of a Catalyst wave execution plan from the command line (chapter 09) - the same action as
    Approve / Mark as complete in Execution runs.

.DESCRIPTION
    Step IDs: common.approval-1 (Sign off SQL database migration completion),
    common.approval.externalMigration-1 (Mark unsupported workloads as migrated outside the Execution Plan).
    Approve the external-migration step only when Rostering, TimeClock and Oracle really run in Azure.

.EXAMPLE
    ./scripts/Approve-WaveStep.ps1 -StepId common.approval-1 -Comment 'Databases Online on SQL MI'
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $StepId,
    [string] $Comment = 'Approved from Approve-WaveStep.ps1',
    [string] $WaveName = 'wave1-contoso-hospital',
    [string] $ProjectResourceGroup = 'rg-azcatalyst-project',
    [string] $ProjectName = 'azure-catalyst-jumpstart-project',
    [string] $ApiVersion = '2026-09-01-preview'
)
$ErrorActionPreference = 'Stop'
$sub = az account show --query id -o tsv
$base = "https://management.azure.com/subscriptions/$sub/resourceGroups/$ProjectResourceGroup/providers/Microsoft.Migrate/migrateprojects/$ProjectName"
$runbook = (az rest --method get --url "$base/runbooks?api-version=$ApiVersion" -o json | ConvertFrom-Json).value |
    Where-Object name -like "$WaveName-*" | Select-Object -First 1
if (-not $runbook) { throw "No execution plan found for wave $WaveName." }
$exec = (az rest --method get --url "$base/runbooks/$($runbook.name)/executions?api-version=$ApiVersion" -o json | ConvertFrom-Json).value |
    Sort-Object { $_.properties.startTime } | Select-Object -Last 1
if (-not $exec) { throw 'The wave has no execution run yet - Start execution first.' }
Write-Host "Execution $($exec.name): $($exec.properties.status)"

if ($PSCmdlet.ShouldProcess("$WaveName / $StepId", 'Approve')) {
    $body = Join-Path ([IO.Path]::GetTempPath()) 'catjs-approve.json'
    @{ action = 'Approve'; comment = $Comment; targetId = $StepId } | ConvertTo-Json | Set-Content $body
    $r = az rest --method post --url "$base/runbooks/$($runbook.name)/executions/$($exec.name)/provideApproval?api-version=$ApiVersion" --body "@$body" -o json | ConvertFrom-Json
    Write-Host "Approved $StepId - execution status: $($r.properties.status)" -ForegroundColor Green
}
