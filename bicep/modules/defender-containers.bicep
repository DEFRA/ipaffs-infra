targetScope = 'subscription'

// Microsoft Defender for Containers on the environment's subscription. It gives runtime threat
// detection in the AKS cluster (the sensor is installed as an AKS add-on through auto-provisioning,
// so aks.bicep does not declare securityProfile.defender), Kubernetes audit-log detections, and
// vulnerability assessment of registry images.
//
// Deployed where the environment sets deployDefenderForContainers (DEV for now). DEV and TST had it
// switched on outside source control and these are DEV's exact settings, so deploying to DEV changes
// nothing; TST has the sensor without anti-malware or security gating. PRE and PRD have it off.
// Billing is per AKS node vCore.
resource containers 'Microsoft.Security/pricings@2024-01-01' = {
  name: 'Containers'
  properties: {
    pricingTier: 'Standard'
    extensions: [
      {
        name: 'ContainerRegistriesVulnerabilityAssessments'
        isEnabled: 'True'
      }
      {
        name: 'AgentlessDiscoveryForKubernetes'
        isEnabled: 'True'
      }
      {
        name: 'AgentlessVmScanning'
        isEnabled: 'True'
        additionalExtensionProperties: {
          ExclusionTags: '[]'
        }
      }
      {
        name: 'ContainerSensor'
        isEnabled: 'True'
        additionalExtensionProperties: {
          AntiMalwareEnabled: 'True'
          AutoProvisioning: 'True'
          InstallationMethod: 'AKSAddon'
          SecurityGatingEnabled: 'True'
        }
      }
      {
        name: 'ContainerIntegrityContribution'
        isEnabled: 'False'
      }
    ]
  }
}
