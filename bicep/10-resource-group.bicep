targetScope = 'subscription'

@allowed(['DEV', 'TST', 'PRE', 'PRD'])
param environment string

@allowed(['northeuropa', 'uksouth'])
param location string

param name string
param principalsNeedingReader array

@description('Manage Microsoft Defender for Containers on this subscription (see modules/defender-containers.bicep).')
param deployDefenderForContainers bool = false

param deploymentId string = uniqueString(utcNow())

var tags = union(loadJsonContent('default-tags.json'), {
  Environment: environment
  Location: location
})

resource rg 'Microsoft.Resources/resourceGroups@2025-04-01' = {
  name: name
  location: location
  tags: tags
}

var readerRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'acdd72a7-3385-48ef-bd42-f606fba81ae7')

module additionalReaders './modules/resource-group-role-assignment.bicep' = [for principalId in principalsNeedingReader: {
  name: format('additionalReaders-{0}-{1}', deploymentId, substring(uniqueString(principalId), 0, 7))
  scope: rg
  params: {
    deploymentId: deploymentId
    principalObjectId: principalId
    principalType: 'ServicePrincipal'
    roleAssignmentType: 'permanent'
    roleDefinitionId: readerRoleId
  }
}]

module defenderForContainers './modules/defender-containers.bicep' = if (deployDefenderForContainers) {
  name: 'defenderForContainers-${deploymentId}'
}

output resourceGroupId string = rg.id
