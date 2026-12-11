<#
.SYNOPSIS
  Deploys the Azure Catalyst Jumpstart lab end to end.

.DESCRIPTION
  1. Picks the first region (in your preferred order) where the Hyper-V host size is
     offered without restrictions and you have enough vCPU quota.
  2. Deploys infra/main.bicep (resource group, network, Bastion, NAT Gateway,
     Key Vault behind a private endpoint and the nested Hyper-V host).
  3. Sends the lab artifacts (scripts and legacy apps) to the host through run-command
     (no public storage needed - works when policy disables public network access).
  4. Runs the bootstrap. The host then installs
     Hyper-V, reboots and builds the "on-prem" datacenter by itself (~60-90 min).

.EXAMPLE
  ./scripts/deploy.ps1
.EXAMPLE
  ./scripts/deploy.ps1 -Regions italynorth,polandcentral -VmSizes Standard_D16s_v5
#>
[CmdletBinding()]
param(
    [string[]] $Regions = @('swedencentral', 'francecentral', 'eastus2', 'italynorth', 'polandcentral', 'japaneast', 'southeastasia'),
    [string[]] $VmSizes = @('Standard_D16s_v5', 'Standard_D16ds_v5', 'Standard_D16as_v5'),
    [string] $ResourceGroupName = 'rg-app-catalyst-jumpstart',
    [string] $Prefix = 'catjs',
    [string] $AdminUsername = 'labadmin',
    [securestring] $AdminPassword,
    [securestring] $LabPassword,
    [ValidateSet('TrustedLaunch', 'Standard')]
    [string] $HostSecurityType = 'Standard',
    [string] $AutoShutdownTime = '1900',
    [string] $AutoShutdownTimeZone = 'UTC',
    [switch] $UseHybridBenefit,
    [switch] $SkipInfra,
    [switch] $SkipBootstrap
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

function Write-Step([string] $msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

function Invoke-Az {
    # Runs az and throws on failure; returns parsed JSON when the output is JSON.
    $out = & az @args 2>&1
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed:`n$out" }
    $text = ($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    if ($text -match '^\s*[\[{]') { return $text | ConvertFrom-Json }
    return $text
}

function New-LabPassword {
    # Letters + digits only, starting with a letter: valid for Windows, Azure VMs,
    # SQL Server, Oracle and cloud-init without any quoting problems.
    $upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ'; $lower = 'abcdefghijkmnopqrstuvwxyz'; $digits = '23456789'
    $all = $upper + $lower + $digits
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = New-Object byte[] 32; $rng.GetBytes($bytes)
    $chars = @($upper[$bytes[0] % $upper.Length], $lower[$bytes[1] % $lower.Length], $digits[$bytes[2] % $digits.Length])
    $chars += 3..19 | ForEach-Object { $all[$bytes[$_] % $all.Length] }
    return ($chars -join '')
}

function ConvertTo-Plain([securestring] $s) {
    [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
}

function Get-VmFamilyQuotaName([string] $size) {
    switch -Regex ($size) {
        '^Standard_D\d+s_v5$'  { 'standardDSv5Family' }
        '^Standard_D\d+ds_v5$' { 'standardDDSv5Family' }
        '^Standard_D\d+as_v5$' { 'standardDASv5Family' }
        '^Standard_E\d+s_v5$'  { 'standardESv5Family' }
        '^Standard_E\d+ds_v5$' { 'standardEDSv5Family' }
        '^Standard_E\d+as_v5$' { 'standardEASv5Family' }
        default { throw "Unknown quota family for $size. Add it to Get-VmFamilyQuotaName." }
    }
}

function Select-Capacity {
    param([string[]] $Regions, [string[]] $Sizes)
    foreach ($region in $Regions) {
        Write-Host "  Checking $region ..." -NoNewline
        $usage = Invoke-Az vm list-usage -l $region -o json
        $regional = $usage | Where-Object { $_.name.value -eq 'cores' }
        foreach ($size in $Sizes) {
            $vcpu = [int]([regex]::Match($size, '\d+').Value)
            $family = $usage | Where-Object { $_.name.value -eq (Get-VmFamilyQuotaName $size) }
            $familyFree = if ($family) { [int]$family.limit - [int]$family.currentValue } else { 0 }
            $regionalFree = [int]$regional.limit - [int]$regional.currentValue
            if ($familyFree -lt $vcpu -or $regionalFree -lt $vcpu) { continue }
            $sku = Invoke-Az vm list-skus -l $region --size $size --resource-type virtualMachines --all -o json |
                Where-Object { $_.name -eq $size }
            if (-not $sku) { continue }
            $blocked = $sku.restrictions | Where-Object { $_.type -eq 'Location' -or ($_.type -eq 'Zone' -and $_.restrictionInfo.zones.Count -ge 3) }
            if ($blocked) { continue }
            Write-Host " OK ($size, $familyFree vCPU free)" -ForegroundColor Green
            return [pscustomobject]@{ Region = $region; Size = $size }
        }
        Write-Host ' no capacity/quota' -ForegroundColor Yellow
    }
    throw "No region in [$($Regions -join ', ')] has capacity for [$($Sizes -join ', ')]. Request quota or pass -Regions."
}

# ------------------------------------------------------------------ 0. Context
Write-Step 'Checking Azure CLI login'
$account = Invoke-Az account show -o json
Write-Host "  Subscription: $($account.name) ($($account.id))"
if ($account.user.type -eq 'user') {
    $deployerId = Invoke-Az ad signed-in-user show --query id -o tsv
    $deployerType = 'User'
} else {
    $deployerId = Invoke-Az ad sp show --id $account.user.name --query id -o tsv
    $deployerType = 'ServicePrincipal'
}

Write-Step 'Registering resource providers'
foreach ($ns in 'Microsoft.Compute', 'Microsoft.Network', 'Microsoft.Storage', 'Microsoft.KeyVault',
    'Microsoft.DevTestLab', 'Microsoft.Migrate', 'Microsoft.OffAzure', 'Microsoft.RecoveryServices',
    'Microsoft.DataMigration', 'Microsoft.HybridCompute') {
    $state = Invoke-Az provider show -n $ns --query registrationState -o tsv
    if ($state -ne 'Registered') { Invoke-Az provider register -n $ns | Out-Null; Write-Host "  $ns -> registering" }
}

# ------------------------------------------------------------------ 1. Region
Write-Step 'Selecting region with capacity'
$existingRg = Invoke-Az group exists -n $ResourceGroupName
$existingVm = $null
$existingKv = $null
if ($existingRg -eq 'true') {
    $rgLocation = Invoke-Az group show -n $ResourceGroupName --query location -o tsv
    Write-Host "  Resource group already exists in $rgLocation - reusing that region."
    $existingVm = & az vm show -g $ResourceGroupName -n "vm-$Prefix-hvhost" --query '{size:hardwareProfile.vmSize}' -o json 2>$null | ConvertFrom-Json
    $existingKv = & az keyvault list -g $ResourceGroupName --query '[0].name' -o tsv 2>$null
    if ($existingVm) {
        # Redeploy: the host already holds its vCPUs, no extra quota is needed.
        Write-Host "  Host already exists ($($existingVm.size)) - keeping region and size."
        $pick = [pscustomobject]@{ Region = $rgLocation; Size = $existingVm.size }
    } else {
        $pick = Select-Capacity -Regions @($rgLocation) -Sizes $VmSizes
    }
} else {
    $pick = Select-Capacity -Regions $Regions -Sizes $VmSizes
}

# ------------------------------------------------------------------ 2. Secrets
# On redeploy, reuse the secrets already in Key Vault: the nested guests were built with them.
function Get-ExistingSecret([string] $name) {
    $local = Join-Path $HOME ".azure-catalyst-jumpstart/$ResourceGroupName.json"
    if (Test-Path $local) {
        $c = Get-Content $local -Raw | ConvertFrom-Json
        $v = @{ 'host-admin-password' = $c.hostAdminPassword; 'lab-guest-password' = $c.labGuestPassword }[$name]
        if ($v) { return ConvertTo-SecureString $v -AsPlainText -Force }
    }
    if (-not $existingKv -or -not $existingVm) { return $null }
    try {
        $v = Get-HostSecret -ResourceGroupName $ResourceGroupName -VmName "vm-$Prefix-hvhost" -VaultName $existingKv -Name $name
        if ($v) { return ConvertTo-SecureString $v -AsPlainText -Force }
    } catch { Write-Warning "Could not read $name through the host: $($_.Exception.Message)" }
    return $null
}
$generated = $false
if (-not $AdminPassword) { $AdminPassword = Get-ExistingSecret 'host-admin-password' }
if (-not $LabPassword) { $LabPassword = Get-ExistingSecret 'lab-guest-password' }
if ($existingVm -and (-not $AdminPassword -or -not $LabPassword)) {
    throw "Existing lab found but its secrets could not be read from Key Vault '$existingKv'. Pass -AdminPassword and -LabPassword with the current values."
}
if (-not $AdminPassword) { $AdminPassword = ConvertTo-SecureString (New-LabPassword) -AsPlainText -Force; $generated = $true }
if (-not $LabPassword) { $LabPassword = ConvertTo-SecureString (New-LabPassword) -AsPlainText -Force; $generated = $true }
$labPlain = ConvertTo-Plain $LabPassword
# Reused by Windows unattend (complexity), SQL Server, Oracle and cloud-init (no quoting).
if ($labPlain -notmatch '^[A-Za-z][A-Za-z0-9_]{11,29}$' -or $labPlain -cnotmatch '[A-Z]' -or $labPlain -cnotmatch '[a-z]' -or $labPlain -notmatch '\d') {
    throw 'LabPassword must be 12-30 chars, start with a letter, use only letters, digits or _, and include an uppercase letter, a lowercase letter and a digit.'
}
$adminPlain = ConvertTo-Plain $AdminPassword
if ($adminPlain.Length -lt 12 -or $adminPlain -cnotmatch '[A-Z]' -or $adminPlain -cnotmatch '[a-z]' -or $adminPlain -notmatch '\d') {
    throw 'AdminPassword must be at least 12 chars and include an uppercase letter, a lowercase letter and a digit.'
}

# ------------------------------------------------------------------ 3. Infra
if ($SkipInfra -and $existingVm) {
    Write-Step 'Skipping infra (-SkipInfra): re-sending artifacts and bootstrap only'
    $vmName = "vm-$Prefix-hvhost"
    $kvName = $existingKv
} else {
    Write-Step "Deploying infra/main.bicep to $($pick.Region) ($($pick.Size))"
    $deploymentName = "catalyst-jumpstart-$(Get-Date -Format 'yyyyMMddHHmm')"
    $paramFile = Join-Path ([IO.Path]::GetTempPath()) "$deploymentName.parameters.json"
    @{
        '$schema'      = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters     = @{
            location              = @{ value = $pick.Region }
            resourceGroupName     = @{ value = $ResourceGroupName }
            prefix                = @{ value = $Prefix }
            vmSize                = @{ value = $pick.Size }
            hostSecurityType      = @{ value = $HostSecurityType }
            adminUsername         = @{ value = $AdminUsername }
            adminPassword         = @{ value = (ConvertTo-Plain $AdminPassword) }
            labPassword           = @{ value = $labPlain }
            deployerObjectId      = @{ value = $deployerId }
            deployerPrincipalType = @{ value = $deployerType }
            autoShutdownTime      = @{ value = $AutoShutdownTime }
            autoShutdownTimeZone  = @{ value = $AutoShutdownTimeZone }
            useHybridBenefit      = @{ value = [bool]$UseHybridBenefit }
        }
    } | ConvertTo-Json -Depth 5 | Set-Content -Path $paramFile -Encoding utf8
    try {
        $deployment = Invoke-Az deployment sub create -n $deploymentName -l $pick.Region `
            -f (Join-Path $repoRoot 'infra/main.bicep') -p "@$paramFile" -o json
    } finally {
        Remove-Item $paramFile -Force -ErrorAction SilentlyContinue
    }
    $out = $deployment.properties.outputs
    $vmName = $out.hostVmName.value
    $kvName = $out.keyVaultName.value
}
Write-Host "  Host VM: $vmName | Key Vault: $kvName (private endpoint)"

# Local copy of the credentials, outside the repo (Key Vault data plane is private).
$credDir = Join-Path $HOME '.azure-catalyst-jumpstart'
New-Item -ItemType Directory -Force -Path $credDir | Out-Null
$credFile = Join-Path $credDir "$ResourceGroupName.json"
@{ resourceGroup = $ResourceGroupName; region = $pick.Region; hostVm = $vmName; keyVault = $kvName
   hostAdminUsername = $AdminUsername; hostAdminPassword = $adminPlain; labGuestPassword = $labPlain } |
    ConvertTo-Json | Set-Content -Path $credFile -Encoding utf8

if ($SkipBootstrap) { Write-Host 'Skipping bootstrap (-SkipBootstrap).'; return }

# ------------------------------------------------------------------ 4. Artifacts
Write-Step 'Packaging lab artifacts and sending them to the host (run-command)'
$staging = Join-Path ([IO.Path]::GetTempPath()) "catjs-artifacts-$(Get-Random)"
New-Item -ItemType Directory -Path $staging | Out-Null
Copy-Item (Join-Path $repoRoot 'host') -Destination (Join-Path $staging 'host') -Recurse
Copy-Item (Join-Path $repoRoot 'apps') -Destination (Join-Path $staging 'apps') -Recurse
$zip = Join-Path ([IO.Path]::GetTempPath()) 'catalyst-lab-artifacts.zip'
Remove-Item $zip -Force -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $staging '*') -DestinationPath $zip
Remove-Item $staging -Recurse -Force
$remoteZip = 'C:\CatalystLab\incoming\catalyst-lab-artifacts.zip'
Send-HostFile -ResourceGroupName $ResourceGroupName -VmName $vmName -Path $zip -Destination $remoteZip
Remove-Item $zip -Force

# ------------------------------------------------------------------ 5. Bootstrap
Write-Step 'Starting host bootstrap'
$bootstrap = @"
`$ErrorActionPreference = 'Stop'
Expand-Archive -Path '$remoteZip' -DestinationPath 'C:\CatalystLab\incoming\x' -Force
& 'C:\CatalystLab\incoming\x\host\Bootstrap-Host.ps1' -KeyVaultName '$kvName' -ArtifactsZip '$remoteZip'
'bootstrap started'
"@
Invoke-HostScript -ResourceGroupName $ResourceGroupName -VmName $vmName -Script $bootstrap | Write-Host

# ------------------------------------------------------------------ Summary
Write-Step 'Done - the host is now building the on-prem datacenter (60-90 min)'
Write-Host @"
  Resource group : $ResourceGroupName ($($pick.Region))
  Hyper-V host   : $vmName  (connect with Azure Bastion: portal > $vmName > Connect > Bastion)
  Credentials    : ./scripts/Get-LabCredential.ps1   (local copy: $credFile)
  Progress       : ./scripts/Get-LabStatus.ps1 -Watch
"@