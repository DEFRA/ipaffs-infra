targetScope = 'resourceGroup'

@allowed(['DEV', 'TST', 'PRE', 'PRD'])
param environment string

param entraGroups object
param subnets object
param tenantId string
param deployServicePrincipalObjectId string
param vnetName string

param deploymentId string = uniqueString(utcNow())
param location string = resourceGroup().location

var tags = union(loadJsonContent('default-tags.json'), {
  Environment: environment
  Location: location
})

param agcParams object
param aksParams object
param alertsParams object
param asoParams object
param externalIdentityName string
// Optional: VNet flow logs with Traffic Analytics (see modules/vnet-flow-logs.bicep). DEV only for now.
param flowLogsParams object = {}
param keyVaultParams object
param monitoringParams object
param qaKeyVaultParams object = {}
param qaAutomationPrincipalObjectId string = ''
param searchParams object
param sqlParams object
param insightsParams object
param storageParams object

// Calculate the ID without a deployment output so what-if can resolve it.
var logAnalyticsId = resourceId('Microsoft.OperationalInsights/workspaces', monitoringParams.logAnalyticsName)

module aks './modules/aks.bicep' = {
  name: 'aks-${deploymentId}'
  scope: resourceGroup()
  params: {
    aksParams: aksParams
    deploymentId: deploymentId
    location: location
    logAnalyticsId: logAnalyticsId
    subnets: subnets
    tags: tags
    tenantId: tenantId
    vnetName: vnetName
  }
  dependsOn: [monitoring]
}

module agc './modules/application-gateway-for-containers.bicep' = {
  name: 'agc-${deploymentId}'
  scope: resourceGroup()
  params: {
    agcParams: agcParams
    aksNodeResourceGroupName: aksParams.nodeResourceGroup
    deploymentId: deploymentId
    location: location
    oidcIssuerUrl: aks.outputs.oidcIssuerUrl
    subnetName: subnets.appGatewayForContainers.name
    tags: tags
    vnetName: vnetName
  }
}

module alerts './modules/alerts.bicep' = {
  name: 'alerts-${deploymentId}'
  scope: resourceGroup()
  params: {
    alertsParams: alertsParams
    tags: tags
  }
}

module aso './modules/azure-service-operator.bicep' = {
  name: 'aso-${deploymentId}'
  scope: resourceGroup()
  params: {
    asoParams: asoParams
    oidcIssuerUrl: aks.outputs.oidcIssuerUrl
    location: location
    tags: tags
  }
}

module externalSecrets './modules/external-secrets-identity.bicep' = {
  name: 'externalSecrets-${deploymentId}'
  scope: resourceGroup()
  params: {
    deploymentId: deploymentId
    managedIdentityName: externalIdentityName
    keyVaultName: keyVault.outputs.keyVaultName
    location: location
    oidcIssuerUrl: aks.outputs.oidcIssuerUrl
    tags: tags
  }
}

var keyVaultSecretsUserRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6')

module keyVault './modules/keyvault.bicep' = {
  name: 'keyVault-${deploymentId}'
  scope: resourceGroup()
  params: {
    deploymentId: deploymentId
    keyVaultParams: keyVaultParams
    location: location
    subnets: subnets
    tags: tags
    tenantId: tenantId
    // Human grants are managed by ipaffs-operations.
    roleAssignments: []
  }
}

// Only deployed when an environment supplies qaKeyVaultParams (currently just envs/tst/40-infra.bicepparam).
var deployQaKeyVault = !empty(qaKeyVaultParams)
// Keep the QA automation principal's runtime access with the vault infrastructure.
var qaKeyVaultRoleAssignments = empty(qaAutomationPrincipalObjectId) ? [] : [
  {
    principalObjectId: qaAutomationPrincipalObjectId
    principalType: 'ServicePrincipal'
    roleAssignmentType: 'permanent'
    roleDefinitionId: keyVaultSecretsUserRoleId
  }
]

module qaKeyVault './modules/keyvault.bicep' = if (deployQaKeyVault) {
  name: 'qaKeyVault-${deploymentId}'
  scope: resourceGroup()
  params: {
    deploymentId: deploymentId
    keyVaultParams: qaKeyVaultParams
    location: location
    subnets: subnets
    tags: tags
    tenantId: tenantId
    roleAssignments: qaKeyVaultRoleAssignments
  }
}

module search './modules/search.bicep' = {
  name: 'search-${deploymentId}'
  scope: resourceGroup()
  params: {
    deploymentId: deploymentId
    searchParams: searchParams
    location: location
    sqlServerName: sql.outputs.sqlServerName
    subnets: subnets
    tags: tags
  }
}

module sql './modules/sql.bicep' = {
  name: 'sql-${deploymentId}'
  scope: resourceGroup()
  params: {
    entraGroups: entraGroups
    location: location
    logAnalyticsId: logAnalyticsId
    sqlParams: sqlParams
    subnets: subnets
    tags: tags
    tenantId: tenantId
  }
  dependsOn: [monitoring]
}

module monitoring './modules/monitoring.bicep' = {
  name: 'monitoring-${deploymentId}'
  scope: resourceGroup()
  params: {
    deploymentId: deploymentId
    location: location
    tags: tags
    monitoringParams: monitoringParams
    deployServicePrincipalObjectId: deployServicePrincipalObjectId
  }
}

module insights './modules/insights.bicep' = {
  name: 'insights-${deploymentId}'
  scope: resourceGroup()
  params: {
    insightsParams: insightsParams
    logAnalyticsId: logAnalyticsId
    location: location
    tags: tags
  }
  dependsOn: [monitoring]
}

module storage './modules/storage.bicep' = {
  name: 'storage-${deploymentId}'
  scope: resourceGroup()
  params: {
    location: location
    storageParams: storageParams
    subnets: subnets
    tags: tags
  }
}

module flowLogs './modules/vnet-flow-logs.bicep' = if (!empty(flowLogsParams)) {
  name: 'flowLogs-${deploymentId}'
  scope: resourceGroup()
  params: {
    flowLogsParams: flowLogsParams
    location: location
    logAnalyticsId: logAnalyticsId
    tags: tags
    vnetName: vnetName
  }
  dependsOn: [monitoring]
}

output aksClusterName string = aks.outputs.aksClusterName
output aksClusterResourceId string = aks.outputs.aksClusterResourceId
output aksKubeletPrincipalId string = aks.outputs.kubeletPrincipalId
output aksOidcIssuer string = aks.outputs.oidcIssuerUrl
output albControllerClientId string = agc.outputs.controllerClientId
output appGatewayForContainersResourceId string = agc.outputs.agcResourceId
output appGatewayForContainersFrontendName string = agc.outputs.frontendName
output appGatewayForContainersFrontendFqdn string = agc.outputs.frontendFqdn
output azureServiceOperatorClientId string = aso.outputs.clientId
output externalSecretsClientId string = externalSecrets.outputs.clientId
output externalSecretsPrincipalObjectId string = externalSecrets.outputs.principalObjectId
output keyVaultName string = keyVault.outputs.keyVaultName
output keyVaultUri string = keyVault.outputs.keyVaultUri
output qaKeyVaultName string = deployQaKeyVault ? qaKeyVault!.outputs.keyVaultName : ''
output qaKeyVaultUri string = deployQaKeyVault ? qaKeyVault!.outputs.keyVaultUri : ''
output searchServiceSubscriptionId string = search.outputs.searchServiceSubscriptionId
output searchServiceResourceGroupName string = search.outputs.searchServiceResourceGroupName
output searchServiceName string = search.outputs.searchServiceName
output searchServiceManagedIdentityPrincipalName string = search.outputs.searchServiceManagedIdentityPrincipalName
output searchServiceManagedIdentityPrincipalId string = search.outputs.searchServiceManagedIdentityPrincipalId
output sqlServerName string = sql.outputs.sqlServerName
output sqlServerManagedIdentityObjectId string = sql.outputs.sqlServerManagedIdentityObjectId
output storageAccountName string = storage.outputs.storageAccountName
output insightsInstrumentationKey string = insights.outputs.insightsInstrumentationKey
output insightsConnectionString string = insights.outputs.insightsConnectionString
output grafanaManagedIdentityPrincipalId string = monitoring.outputs.grafanaManagedIdentityPrincipalId
output grafanaName string = monitoring.outputs.grafanaName
output prometheusName string = monitoring.outputs.prometheusName
