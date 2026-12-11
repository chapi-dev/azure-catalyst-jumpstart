# Runs INSIDE APPL01/APPL02 (via PowerShell Direct). Leaves the server ready to run
# the Azure Catalyst appliance installer script (the guide walks through it).
param(
    [Parameter(Mandatory)] [string] $Scenario
)
$ErrorActionPreference = 'Stop'

$dest = 'C:\AzureCatalystAppliance'
if (-not (Test-Path "$dest\AzureMigrateInstaller.ps1")) {
    Expand-Archive -Path 'C:\Setup\AzureMigrateInstaller.zip' -DestinationPath $dest -Force
}

# The appliance connects to the Hyper-V host / guests by IP over WinRM.
Set-Item WSMan:\localhost\Client\TrustedHosts -Value '*' -Force

$readme = @"
Azure Catalyst appliance - scenario: $Scenario
=============================================

1. Azure portal > Azure Catalyst > your project > Discover > generate a project key
   (scenario: $Scenario).
2. On this server, open PowerShell as Administrator:
     cd $dest
     .\AzureMigrateInstaller.ps1
   Choose: $Scenario  >  Azure Public  >  private endpoint (or public endpoint if your
   project was created with public connectivity - see docs/private-networking.md).
3. Open the appliance configuration manager (desktop shortcut) and paste the key.
4. Add credentials (see the Key Vault secret 'lab-guest-password'):
     Hyper-V host   : 192.168.100.1   user labadmin       (host admin password)
     Windows guests : Administrator                      (lab password)
     Linux guests   : labadmin (sudo NOPASSWD)            (lab password)
     SQL Server     : sa / catalyst_discovery            (lab password)
     Oracle         : C##CATALYST                        (lab password)

Full walkthrough: docs/guide in the azure-catalyst-jumpstart repo.
"@
Set-Content -Path 'C:\Users\Public\Desktop\README-Catalyst-Appliance.txt' -Value $readme -Encoding utf8
"$env:COMPUTERNAME ready for the $Scenario appliance installer"
