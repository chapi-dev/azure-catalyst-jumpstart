<#
.SYNOPSIS
    Re-opens network access on the lab storage accounts after tenant policy automation closes it.

.DESCRIPTION
    Some tenants run remediation for audit policies such as "Storage accounts should restrict network access" and
    set publicNetworkAccess = Disabled on every storage account, usually overnight. In this lab that breaks:
      - the Azure Catalyst project artifact store (utilityStorageAccountId): the portal reads wave plans and
        execution runs from it directly in the browser - pages show "Failed to load";
      - the backup storage account used by the SQL migration (chapter 09).
    It also starts the PostgreSQL flexible server of chapter 13 if it was stopped (manually or by cost automation)
    and refreshes its "my-ip" firewall rule with your current public IP.
    Run this script at the start of each session (or when those pages stop loading).
#>
[CmdletBinding()]
param(
    [string[]] $ResourceGroups = @('rg-azcatalyst-project', 'rg-catjs-migrated')
)
$ErrorActionPreference = 'Stop'
foreach ($rg in $ResourceGroups) {
    $accounts = az storage account list -g $rg --query '[].name' -o tsv 2>$null
    foreach ($sa in $accounts) {
        $state = az storage account show -g $rg -n $sa --query publicNetworkAccess -o tsv
        if ($state -ne 'Enabled') {
            az storage account update -g $rg -n $sa --public-network-access Enabled --default-action Allow -o none
            Write-Host "$rg/$sa : $state -> Enabled" -ForegroundColor Yellow
        } else {
            Write-Host "$rg/$sa : Enabled"
        }
    }
}

$targetFile = Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json'
if (Test-Path $targetFile) {
    $t = Get-Content $targetFile -Raw | ConvertFrom-Json
    if ($t.postgresServer) {
        $pgState = az postgres flexible-server show -g $t.resourceGroup -n $t.postgresServer --query state -o tsv
        if ($pgState -eq 'Stopped') {
            az postgres flexible-server start -g $t.resourceGroup -n $t.postgresServer -o none
            Write-Host "$($t.postgresServer) : Stopped -> Ready" -ForegroundColor Yellow
        } else { Write-Host "$($t.postgresServer) : $pgState" }
        $ip = (Invoke-RestMethod https://api.ipify.org).Trim()
        az postgres flexible-server firewall-rule create -g $t.resourceGroup -s $t.postgresServer -n my-ip `
            --start-ip-address $ip --end-ip-address $ip -o none
        Write-Host "$($t.postgresServer) firewall my-ip : $ip"
    }
}
