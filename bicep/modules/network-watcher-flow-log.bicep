targetScope = 'resourceGroup'

param enabled bool
param location string
param logAnalyticsId string
param networkWatcherName string
param retentionDays int
param storageAccountId string
param tags object
param targetResourceId string

@allowed([10, 60])
param trafficAnalyticsIntervalMinutes int

resource networkWatcher 'Microsoft.Network/networkWatchers@2024-05-01' existing = {
  name: networkWatcherName
}

resource flowLog 'Microsoft.Network/networkWatchers/flowLogs@2024-05-01' = {
  parent: networkWatcher
  name: last(split(targetResourceId, '/'))
  location: location
  tags: tags
  properties: {
    enabled: enabled
    targetResourceId: targetResourceId
    storageId: storageAccountId
    format: {
      type: 'JSON'
      version: 2
    }
    retentionPolicy: {
      enabled: true
      days: retentionDays
    }
    flowAnalyticsConfiguration: {
      networkWatcherFlowAnalyticsConfiguration: {
        enabled: true
        trafficAnalyticsInterval: trafficAnalyticsIntervalMinutes
        workspaceResourceId: logAnalyticsId
        workspaceRegion: location
        workspaceId: reference(logAnalyticsId, '2025-07-01').customerId
      }
    }
  }
}
