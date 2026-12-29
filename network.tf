# Docs:
#   azurerm_resource_group (data)          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/resource_group
#   azurerm_virtual_network                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network
#   azurerm_subnet                         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet
#   azurerm_network_security_group         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_group
#   azurerm_subnet_nsg_association         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/subnet_network_security_group_association
#   azurerm_virtual_network (data)         https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/virtual_network
#   azurerm_virtual_network_peering        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/virtual_network_peering
#   Virtual network peering                https://learn.microsoft.com/azure/virtual-network/virtual-network-peering-overview
#   Network policies for private endpoints https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy
#   Default outbound access                https://learn.microsoft.com/azure/virtual-network/ip-services/default-outbound-access

# -----------------------------------------------------------------------------
# Network of MicroCRM: the private endpoint of its key vault, and the two connections that
# lead to it. The application itself runs in the shared cluster, on the platform's network.
# -----------------------------------------------------------------------------

# Resource group of MicroCRM, created empty by the platform team, who gave this pipeline the
# right to fill it.
data "azurerm_resource_group" "microcrm" {
  name = "microcrm-np-rg"
}

# Virtual network of MicroCRM. Its address range comes from the address plan shared with the
# platform (one /16 per VNet): two peered VNets must never overlap.
resource "azurerm_virtual_network" "microcrm" {
  name                = "microcrm-np-vnet"
  resource_group_name = data.azurerm_resource_group.microcrm.name
  location            = data.azurerm_resource_group.microcrm.location
  address_space       = ["10.11.0.0/16"]
}

# Subnet of the private endpoints. 10.11.0.0/24 is left free for a future database.
resource "azurerm_subnet" "pe" {
  name                 = "microcrm-np-pe-snet"
  resource_group_name  = azurerm_virtual_network.microcrm.resource_group_name
  virtual_network_name = azurerm_virtual_network.microcrm.name
  address_prefixes     = ["10.11.1.0/24"]

  # Safety: a resource misplaced here would get no Internet access from Azure by default
  default_outbound_access_enabled = false
  # Makes the NSG below apply to private endpoints, which ignore it by default
  private_endpoint_network_policies = "NetworkSecurityGroupEnabled"
}

# Network security group of the subnet: the list of rules that filter its traffic. Its rules
# are separate resources, never security_rule blocks inside it, which would conflict with them.
resource "azurerm_network_security_group" "pe" {
  name                = "microcrm-np-pe-nsg"
  resource_group_name = data.azurerm_resource_group.microcrm.name
  location            = data.azurerm_resource_group.microcrm.location
}

# Attaches the NSG to the subnet.
resource "azurerm_subnet_network_security_group_association" "pe" {
  subnet_id                 = azurerm_subnet.pe.id
  network_security_group_id = azurerm_network_security_group.pe.id
}

locals {
  # VNets of the platform that need to reach the MicroCRM key vault
  peered_vnets = {
    cicd    = "orion-np-cicd-rg"    # runner: the MicroCRM team goes through it to import the TLS certificate
    ingress = "orion-np-ingress-rg" # gateway: reads the TLS certificate
  }
}

# The two VNets above, created by the repository platform-infra, read by name.
data "azurerm_virtual_network" "platform" {
  for_each = local.peered_vnets

  name                = "orion-np-${each.key}-vnet"
  resource_group_name = each.value
}

# Connects the MicroCRM VNet to each VNet above. A peering has two sides, one in each VNet, and
# traffic passes only when both exist: this is the MicroCRM side.
resource "azurerm_virtual_network_peering" "microcrm_to_platform" {
  for_each = local.peered_vnets

  name                      = "microcrm-np-to-orion-np-${each.key}"
  resource_group_name       = azurerm_virtual_network.microcrm.resource_group_name
  virtual_network_name      = azurerm_virtual_network.microcrm.name
  remote_virtual_network_id = data.azurerm_virtual_network.platform[each.key].id
}

# The platform side of the same peerings. It is written in a VNet of the platform team, who
# gave this pipeline Network Contributor on these two VNets.
resource "azurerm_virtual_network_peering" "platform_to_microcrm" {
  for_each = local.peered_vnets

  name                      = "orion-np-${each.key}-to-microcrm-np"
  resource_group_name       = data.azurerm_virtual_network.platform[each.key].resource_group_name
  virtual_network_name      = data.azurerm_virtual_network.platform[each.key].name
  remote_virtual_network_id = azurerm_virtual_network.microcrm.id
}
