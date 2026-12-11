// Azure Catalyst Jumpstart - subscription-scope entry point.
// Creates the resource group and the "fake datacenter": a nested Hyper-V host
// reachable only through Azure Bastion, with outbound internet via NAT Gateway and Key Vault on a private endpoint.
targetScope = 'subscription'

@description('Azure region. scripts/deploy.ps1 picks the first region with capacity and quota.')
param location string

@description('Resource group that holds the whole jumpstart.')
param resourceGroupName string = 'rg-app-catalyst-jumpstart'

@description('Short prefix used for resource names.')
@maxLength(8)
param prefix string = 'catjs'

@description('Hyper-V host size. Must support nested virtualization (Dv5/Ev5/Dasv5 families).')
param vmSize string = 'Standard_D16s_v5'

@description('Security type of the Hyper-V host VM. Nested virtualization is documented as unsupported with Trusted Launch, so Standard is the default.')
@allowed([
  'TrustedLaunch'
  'Standard'
])
param hostSecurityType string = 'Standard'

@description('Local administrator of the Hyper-V host.')
param adminUsername string = 'labadmin'

@secure()
@description('Password of the Hyper-V host administrator.')
param adminPassword string

@secure()
@description('Password used for every nested "on-prem" guest (Windows Administrator, Linux labadmin, SQL sa, Oracle).')
param labPassword string

@description('Object ID of the identity running the deployment (gets Key Vault Secrets User).')
param deployerObjectId string

@description('Principal type of the deployer.')
@allowed([
  'User'
  'ServicePrincipal'
  'Group'
])
param deployerPrincipalType string = 'User'

@description('Size in GB of the data disk that stores nested VMs and installation media.')
param dataDiskSizeGB int = 512

@description('Daily auto-shutdown time (HHmm). Empty string disables auto-shutdown.')
param autoShutdownTime string = '1900'

@description('Time zone for auto-shutdown (Windows time zone id).')
param autoShutdownTimeZone string = 'UTC'

@description('Use Azure Hybrid Benefit for the Windows Server host (only if you have eligible licenses).')
param useHybridBenefit bool = false

param tags object = {
  project: 'azure-catalyst-jumpstart'
  purpose: 'migration-lab'
}

resource rg 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: resourceGroupName
  location: location
  tags: tags
}

module lab 'modules/lab.bicep' = {
  scope: rg
  name: 'catalyst-jumpstart-lab'
  params: {
    location: location
    prefix: prefix
    vmSize: vmSize
    hostSecurityType: hostSecurityType
    adminUsername: adminUsername
    adminPassword: adminPassword
    labPassword: labPassword
    deployerObjectId: deployerObjectId
    deployerPrincipalType: deployerPrincipalType
    dataDiskSizeGB: dataDiskSizeGB
    useHybridBenefit: useHybridBenefit
    autoShutdownTime: autoShutdownTime
    autoShutdownTimeZone: autoShutdownTimeZone
    tags: tags
  }
}

output resourceGroupName string = rg.name
output location string = location
output hostVmName string = lab.outputs.hostVmName
output keyVaultName string = lab.outputs.keyVaultName
output bastionName string = lab.outputs.bastionName
