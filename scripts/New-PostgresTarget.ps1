<#
.SYNOPSIS
    Creates the Azure Database for PostgreSQL flexible server that replaces Oracle (chapter 13), as recommended by
    the Azure Catalyst Oracle assessment, plus the network paths the conversion and the data migration need.

.DESCRIPTION
    Idempotent. Adds the server to ~/.azure-catalyst-jumpstart/migration-target.json and the admin password to
    ~/.azure-catalyst-jumpstart/postgres.json (never committed).

      - Flexible server, PostgreSQL 17, Burstable B2s, Spain Central, Entra ID + password authentication
        (the schema conversion tool and DMS use the password login; the app will use its managed identity).
      - Databases: timeclock (target) and schema_validation (empty, used by the VS Code conversion tool).
      - Firewall: your public IP and the lab NAT gateway IP (VS Code runs on the Hyper-V host to reach Oracle).
      - Private endpoint in the lab VNet (vnet-catjs) + privatelink.postgres.database.azure.com zone, so Azure
        Database Migration Service can use private connectivity through the lab VNet.
      - Microsoft Foundry (Sweden Central) with a gpt-5.2 deployment and the Foundry User role for you - required
        by the automated schema conversion in the VS Code PostgreSQL extension.
      - Network Contributor on the lab VNet and Private DNS Zone Contributor on the PostgreSQL private DNS zone for
        the "Azure OSS Database Migration Service" and "... Network Integration" first-party principals (the classic
        "Azure Database Migration Service" principal is not the one used): with private access, DMS peers its runtime
        network with vnet-catjs and fails with "could not read virtual network (access denied)" without them.
      - Port forward on the Hyper-V host: 10.10.1.4:1521 -> ORA01 192.168.100.32:1521, and an NSG rule that allows
        1521 from the virtual network, so DMS can reach the Oracle source.
#>
[CmdletBinding()]
param(
    [string] $Sku = 'Standard_B2s',
    [string] $Tier = 'Burstable',
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $LabVnet = 'vnet-catjs',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $OracleGuestIp = '192.168.100.32',
    [string] $FoundryLocation = 'swedencentral'
)
$ErrorActionPreference = 'Stop'
$script:AzExe = (Get-Command az -CommandType Application | Select-Object -First 1).Source
function Az { $out = & $script:AzExe @args 2>&1; if ($LASTEXITCODE) { throw ("az $($args -join ' '): $out" -replace '(--admin-password )\S+','$1***') }; $out }
function Exists { & $script:AzExe @args -o none 2>$null; $LASTEXITCODE -eq 0 }
function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

$stateFile = Join-Path $HOME '.azure-catalyst-jumpstart/migration-target.json'
$secretFile = Join-Path $HOME '.azure-catalyst-jumpstart/postgres.json'
if (-not (Test-Path $stateFile)) { throw 'Run ./scripts/New-MigrationTarget.ps1 first.' }
$t = Get-Content $stateFile -Raw | ConvertFrom-Json
$rg = $t.resourceGroup

Step 'Admin credentials (local file, never committed)'
if (Test-Path $secretFile) { $sec = Get-Content $secretFile -Raw | ConvertFrom-Json }
else {
    $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
    $pwd = -join (1..20 | ForEach-Object { $chars | Get-Random }) + '#9a'
    $sec = [pscustomobject]@{ adminLogin = 'pgadmin'; adminPassword = $pwd }
    $sec | ConvertTo-Json | Set-Content $secretFile -Encoding utf8
}

Step "Flexible server ($Tier $Sku, PostgreSQL 17, $($t.location))"
$pg = Az postgres flexible-server list -g $rg --query "[?starts_with(name,'psql-catjs')].name | [0]" -o tsv
if (-not $pg) {
    $pg = 'psql-catjs-' + (Get-Random -Maximum 9999)
    Az postgres flexible-server create -g $rg -n $pg -l $t.location --version 17 --tier $Tier --sku-name $Sku `
        --storage-size 32 --admin-user $sec.adminLogin --admin-password $sec.adminPassword `
        --public-access None --microsoft-entra-auth Enabled --password-auth Enabled `
        --yes -o none
}
$me = Az ad signed-in-user show --query "{id:id,upn:userPrincipalName}" -o json | ConvertFrom-Json
if (-not (Exists postgres flexible-server microsoft-entra-admin show -g $rg -s $pg -i $me.id)) {
    Az postgres flexible-server microsoft-entra-admin create -g $rg -s $pg -i $me.id -u $me.upn -t User -o none
}
foreach ($db in 'timeclock', 'schema_validation') {
    if (-not (Exists postgres flexible-server db show -g $rg -s $pg -n $db)) {
        Az postgres flexible-server db create -g $rg -s $pg -n $db -o none
    }
}

Step 'Firewall: your IP + lab NAT gateway IP'
Az postgres flexible-server update -g $rg -n $pg --public-access Enabled -o none
$myIp = (Invoke-RestMethod https://api.ipify.org).Trim()
$natIp = Az network public-ip list -g $LabResourceGroup --query "[?contains(name,'natgw')].ipAddress | [0]" -o tsv
foreach ($r in @(@{ n = 'my-ip'; ip = $myIp }, @{ n = 'lab-natgw'; ip = $natIp })) {
    Az postgres flexible-server firewall-rule create -g $rg -s $pg -n $r.n --start-ip-address $r.ip --end-ip-address $r.ip -o none
}

Step "Private endpoint in $LabVnet (for DMS private connectivity)"
$pgId = Az postgres flexible-server show -g $rg -n $pg --query id -o tsv
$labLoc = Az network vnet show -g $LabResourceGroup -n $LabVnet --query location -o tsv
$zone = 'privatelink.postgres.database.azure.com'
if (-not (Exists network private-dns zone show -g $LabResourceGroup -n $zone)) {
    Az network private-dns zone create -g $LabResourceGroup -n $zone -o none
    Az network private-dns link vnet create -g $LabResourceGroup -z $zone -n "link-$LabVnet" -v $LabVnet -e false -o none
}
if (-not (Exists network private-endpoint show -g $LabResourceGroup -n "pe-$pg")) {
    Az network private-endpoint create -g $LabResourceGroup -n "pe-$pg" -l $labLoc --vnet-name $LabVnet `
        --subnet snet-private-endpoints --private-connection-resource-id $pgId --group-id postgresqlServer `
        --connection-name "pe-$pg" -o none
    Az network private-endpoint dns-zone-group create -g $LabResourceGroup --endpoint-name "pe-$pg" -n default `
        --private-dns-zone $zone --zone-name postgres -o none
}

Step "Oracle source reachable from the lab VNet (host 1521 -> $OracleGuestIp)"
$hostIp = Az vm list-ip-addresses -g $LabResourceGroup -n $HostVm --query '[0].virtualMachine.network.privateIpAddresses[0]' -o tsv
$fwd = @"
`$m = Get-NetNatStaticMapping -ErrorAction SilentlyContinue | Where-Object { `$_.ExternalPort -eq 1521 }
if (-not `$m) { `$n = (Get-NetNat | Select-Object -First 1).Name; Add-NetNatStaticMapping -NatName `$n -Protocol TCP -ExternalIPAddress 0.0.0.0 -ExternalPort 1521 -InternalIPAddress $OracleGuestIp -InternalPort 1521 | Out-Null }
if (-not (Get-NetFirewallRule -Name catjs-oracle-1521 -ErrorAction SilentlyContinue)) { New-NetFirewallRule -Name catjs-oracle-1521 -DisplayName 'Lab: Oracle 1521 for DMS' -Direction Inbound -Protocol TCP -LocalPort 1521 -Action Allow | Out-Null }
(Get-NetNatStaticMapping | Where-Object ExternalPort -eq 1521 | ForEach-Object { "forward 1521 -> `$(`$_.InternalIPAddress):`$(`$_.InternalPort)" })
"@
Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script $fwd
$nsg = Az network nic list -g $LabResourceGroup --query "[?virtualMachine && contains(virtualMachine.id,'$HostVm')].networkSecurityGroup.id | [0]" -o tsv
if (-not $nsg) { $nsg = Az network vnet subnet show -g $LabResourceGroup --vnet-name $LabVnet -n snet-hyperv-host --query networkSecurityGroup.id -o tsv }
$nsgName = $nsg.Split('/')[-1]
if (-not (Exists network nsg rule show -g $LabResourceGroup --nsg-name $nsgName -n allow-oracle-1521-vnet)) {
    Az network nsg rule create -g $LabResourceGroup --nsg-name $nsgName -n allow-oracle-1521-vnet --priority 310 `
        --direction Inbound --access Allow --protocol Tcp --source-address-prefixes VirtualNetwork --destination-port-ranges 1521 -o none
}

Step 'Oracle grants for the schema conversion tool and DMS (timeclock user)'
# The VS Code Discovery step checks SELECT_CATALOG_ROLE, SELECT ANY DICTIONARY, SYS.ARGUMENT$ and V$RESOURCE_LIMIT.
# Runs sqlplus as SYSDBA on ORA01 over SSH from the host (password auth through SSH_ASKPASS).
$labPwd = (Get-Content (Join-Path $HOME ".azure-catalyst-jumpstart/$LabResourceGroup.json") -Raw | ConvertFrom-Json).labGuestPassword
$grantSh = @'
S=$(find /opt/oracle/product -type f -name sqlplus -path '*/bin/*' | head -1)
H=$(dirname "$(dirname "$S")")
su oracle -c "ORACLE_HOME=$H ORACLE_SID=FREE $S -s / as sysdba" <<'SQL'
WHENEVER SQLERROR EXIT SQL.SQLCODE
ALTER SESSION SET CONTAINER = FREEPDB1;
GRANT SELECT_CATALOG_ROLE, SELECT ANY DICTIONARY TO timeclock;
GRANT SELECT ON SYS.ARGUMENT$ TO timeclock;
GRANT SELECT ON SYS.V_$RESOURCE_LIMIT TO timeclock;
-- Snapshot reads for the DMS offline data migration (pre-migration FlashbackPrivilegeCheck).
GRANT FLASHBACK ANY TABLE TO timeclock;
GRANT EXECUTE ON SYS.DBMS_FLASHBACK TO timeclock;
SELECT 'grants ok' FROM dual;
EXIT
SQL
'@
$grant = @"
`$ap = Join-Path `$env:TEMP 'catjs-askpass.cmd'
Set-Content -Path `$ap -Value ("@echo off``r``necho " + '$($labPwd.Replace("'","''"))') -Encoding ASCII
`$sh = Join-Path `$env:TEMP 'catjs-ora-grants.sh'
Set-Content -Path `$sh -Value @'
$grantSh
'@ -Encoding ASCII
`$env:SSH_ASKPASS = `$ap; `$env:SSH_ASKPASS_REQUIRE = 'force'; `$env:DISPLAY = 'x'
try { cmd /c "type `$sh | ssh -o StrictHostKeyChecking=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 labadmin@$OracleGuestIp ""tr -d '\r' | sudo bash"" 2>&1" }
finally { Remove-Item `$ap, `$sh -Force }
"@
$out = Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script $grant
if ($out -notmatch 'grants ok') { throw "Oracle grants failed: $out" }

Step 'Azure Database Migration Service access to the lab VNet (private connectivity)'
$vnetId = Az network vnet show -g $LabResourceGroup -n $LabVnet --query id -o tsv
$zoneId = Az network private-dns zone show -g $LabResourceGroup -n $zone --query id -o tsv
# Azure OSS Database Migration Service Network Integration, Azure OSS Database Migration Service
foreach ($appId in 'ed2c63d3-7777-4ecb-b70e-477a9205caec', 'f8d919b6-1e9d-4fc3-94f3-d84df903c2b1') {
    $dmsSp = & $script:AzExe ad sp show --id $appId --query id -o tsv 2>$null
    if (-not $dmsSp) { $dmsSp = Az ad sp create --id $appId --query id -o tsv }
    Az role assignment create --assignee-object-id $dmsSp --assignee-principal-type ServicePrincipal --role 'Network Contributor' --scope $vnetId -o none
    Az role assignment create --assignee-object-id $dmsSp --assignee-principal-type ServicePrincipal --role 'Private DNS Zone Contributor' --scope $zoneId -o none
}

Step 'Microsoft Foundry with gpt-5.2 (required by the schema conversion tool)'
$aif = Az cognitiveservices account list -g $rg --query "[?starts_with(name,'aif-catjs')].name | [0]" -o tsv
if (-not $aif) {
    $aif = 'aif-catjs-' + (Get-Random -Maximum 9999)
    Az cognitiveservices account create -g $rg -n $aif -l $FoundryLocation --kind AIServices --sku S0 --custom-domain $aif --yes -o none
}
if (-not (Exists cognitiveservices account deployment show -g $rg -n $aif --deployment-name gpt-52)) {
    Az cognitiveservices account deployment create -g $rg -n $aif --deployment-name gpt-52 --model-name gpt-5.2 `
        --model-version 2025-12-11 --model-format OpenAI --sku-name GlobalStandard --sku-capacity 100 -o none
}
Az role assignment create --assignee-object-id $me.id --assignee-principal-type User --role 'Foundry User' `
    --scope (Az cognitiveservices account show -g $rg -n $aif --query id -o tsv) -o none
$aifEndpoint = Az cognitiveservices account show -g $rg -n $aif --query properties.endpoint -o tsv

$fqdn = Az postgres flexible-server show -g $rg -n $pg --query fullyQualifiedDomainName -o tsv
$t | Add-Member -NotePropertyName postgresServer -NotePropertyValue $pg -Force
$t | Add-Member -NotePropertyName postgresFqdn -NotePropertyValue $fqdn -Force
$t | Add-Member -NotePropertyName postgresId -NotePropertyValue $pgId -Force
$t | Add-Member -NotePropertyName oracleSourceEndpoint -NotePropertyValue "${hostIp}:1521" -Force
$t | Add-Member -NotePropertyName foundryEndpoint -NotePropertyValue $aifEndpoint -Force
$t | ConvertTo-Json | Set-Content $stateFile -Encoding utf8

Write-Host "`nPostgreSQL : $fqdn (admin $($sec.adminLogin), password in $secretFile)" -ForegroundColor Green
Write-Host "Databases  : timeclock (target), schema_validation (conversion tool)"
Write-Host "Oracle for DMS (private, lab VNet): ${hostIp}:1521, service FREEPDB1"
Write-Host "Foundry    : $aifEndpoint deployment gpt-52 (Entra ID, Foundry User)"
