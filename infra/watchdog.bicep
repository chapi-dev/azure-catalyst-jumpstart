// Optional watchdog: a Logic App that starts the Hyper-V host every N minutes (no-op if already running).
// Useful when a tenant-wide cost automation deallocates VMs at night. Deploy / remove with
// scripts/Keep-LabRunning.ps1 -Cloud / -RemoveCloudWatchdog.
param location string = resourceGroup().location
param vmName string = 'vm-catjs-hvhost'
param intervalMinutes int = 10
param tags object = {
  project: 'azure-catalyst-jumpstart'
  purpose: 'migration-lab'
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' existing = {
  name: vmName
}

resource watchdog 'Microsoft.Logic/workflows@2019-05-01' = {
  name: 'logic-catjs-keep-host-running'
  location: location
  tags: tags
  identity: { type: 'SystemAssigned' }
  properties: {
    state: 'Enabled'
    definition: {
      '$schema': 'https://schema.management.azure.com/providers/Microsoft.Logic/schemas/2016-06-01/workflowdefinition.json#'
      contentVersion: '1.0.0.0'
      triggers: {
        every_interval: {
          type: 'Recurrence'
          recurrence: { frequency: 'Minute', interval: intervalMinutes }
        }
      }
      actions: {
        start_host: {
          type: 'Http'
          inputs: {
            method: 'POST'
            uri: '${environment().resourceManager}${substring(vm.id, 1)}/start?api-version=2024-07-01'
            authentication: {
              type: 'ManagedServiceIdentity'
              audience: environment().resourceManager
            }
          }
        }
      }
    }
  }
}

// Virtual Machine Contributor, scoped to the host VM only.
resource startRight 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: vm
  name: guid(vm.id, watchdog.id, '9980e02c-c2be-4d73-94e8-173b1dc7cf3c')
  properties: {
    principalId: watchdog.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '9980e02c-c2be-4d73-94e8-173b1dc7cf3c')
  }
}

output logicAppName string = watchdog.name
