targetScope = 'resourceGroup'

// VNet flow logs with Traffic Analytics, for seeing which external addresses the cluster talks to.
// With overlay networking, pod traffic leaves under its node's address, so flows identify the node,
// not the pod. Raw flow records go to a dedicated storage account (kept for retentionDays); Traffic
// Analytics aggregates them into the environment's Log Analytics workspace (NTANetAnalytics).
//
// The flow log resource itself has to live with the region's Network Watcher, which Azure creates
// in NetworkWatcherRG; see network-watcher-flow-log.bicep.

param flowLogsParams object
param location string
param logAnalyticsId string
param tags object
param vnetName string

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: vnetName
}

// Network Watcher writes through the trusted-services exception, so public network access stays
// enabled but every request not from a trusted Azure service is denied.
resource storageAccount 'Microsoft.Storage/storageAccounts@2025-01-01' = {
  name: flowLogsParams.storageAccountName
  location: location
  tags: tags
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: 'Deny'
      ipRules: []
      virtualNetworkRules: []
    }
  }
}

module flowLog './network-watcher-flow-log.bicep' = {
  name: 'flowLog-${vnetName}'
  scope: resourceGroup(flowLogsParams.networkWatcherResourceGroup)
  params: {
    enabled: flowLogsParams.?enabled ?? true
    location: location
    logAnalyticsId: logAnalyticsId
    networkWatcherName: flowLogsParams.networkWatcherName
    retentionDays: flowLogsParams.retentionDays
    storageAccountId: storageAccount.id
    tags: tags
    targetResourceId: vnet.id
    trafficAnalyticsIntervalMinutes: flowLogsParams.trafficAnalyticsIntervalMinutes
  }
}
