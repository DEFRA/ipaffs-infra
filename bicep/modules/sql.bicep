targetScope = 'resourceGroup'

param entraGroups object
param location string
param logAnalyticsId string
param sqlParams object
param subnets object
param tags object
param tenantId string

resource sqlServer 'Microsoft.Sql/servers@2023-08-01' = {
  name: sqlParams.serverName
  location: location
  tags: tags

  identity: {
    type: 'SystemAssigned'
  }

  properties: {
    administrators: {
      administratorType: 'ActiveDirectory'
      azureADOnlyAuthentication: true
      login: entraGroups.sqlAdmins.name
      principalType: 'Group'
      sid: entraGroups.sqlAdmins.id
      tenantId: tenantId
    }
    minimalTlsVersion: '1.2'
    publicNetworkAccess: 'Disabled'
    restrictOutboundNetworkAccess: 'Disabled'
  }
}

var elasticPoolName = sqlParams.?elasticPoolName ?? ''

resource elasticPool 'Microsoft.Sql/servers/elasticPools@2023-08-01' = if (!empty(elasticPoolName)) {
  parent: sqlServer
  name: elasticPoolName
  location: location
  tags: tags

  properties: {
    licenseType: 'BasePrice'
    maxSizeBytes: sqlParams.maxSizeGiB * 1024 * 1024 * 1024
    perDatabaseSettings: {
      minCapacity: 0
      maxCapacity: sqlParams.?maxVCorePerDatabase ?? sqlParams.vCores
    }
    zoneRedundant: false
  }

  sku: {
    name: 'GP_Gen5'
    capacity: sqlParams.vCores
    tier: 'GeneralPurpose'
  }
}

resource sqlPrivateEndpoint 'Microsoft.Network/privateEndpoints@2025-03-01' = {
  name: '${sqlParams.serverName}-${subnets.privateEndpoints.name}'
  location: location
  tags: tags

  properties: {
    ipVersionType: 'IPv4'
    subnet: {
      id: subnets.privateEndpoints.id
    }

    privateLinkServiceConnections: [
      {
        name: 'sql-connection'
        properties: {
          privateLinkServiceId: sqlServer.id
          groupIds: [
            'sqlServer'
          ]
        }
      }
    ]
  }
}

// Login auditing: every successful and failed authentication to the server, with client IP,
// principal and application name, sent to the environment's Log Analytics workspace
// (AzureDiagnostics, Category == 'SQLSecurityAuditEvents'). Enabled where sqlParams.loginAuditing
// is true: DEV only for now.
var loginAuditing = sqlParams.?loginAuditing ?? false

resource masterDatabase 'Microsoft.Sql/servers/databases@2023-08-01' existing = {
  parent: sqlServer
  name: 'master'
}

resource auditDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (loginAuditing) {
  name: 'ipaffs-sql-login-audit'
  scope: masterDatabase
  properties: {
    workspaceId: logAnalyticsId
    logs: [
      {
        category: 'SQLSecurityAuditEvents'
        enabled: true
      }
    ]
  }
}

resource auditing 'Microsoft.Sql/servers/auditingSettings@2023-08-01' = if (loginAuditing) {
  parent: sqlServer
  name: 'default'
  properties: {
    state: 'Enabled'
    isAzureMonitorTargetEnabled: true
    auditActionsAndGroups: [
      'SUCCESSFUL_DATABASE_AUTHENTICATION_GROUP'
      'FAILED_DATABASE_AUTHENTICATION_GROUP'
    ]
  }
  dependsOn: [auditDiagnostics]
}

output sqlServerName string = sqlServer.name
output sqlServerManagedIdentityObjectId string = sqlServer.identity.principalId

