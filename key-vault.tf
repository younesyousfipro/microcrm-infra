# Docs:
#   Module from a Git tag                  https://developer.hashicorp.com/terraform/language/modules/sources
#   azurerm_private_dns_zone (data)        https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/private_dns_zone
#   azurerm_subnet (data)                  https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/data-sources/subnet
#   azurerm_network_security_rule          https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/network_security_rule
#   azurerm_role_assignment                https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/resources/role_assignment
#   Application gateway and Key Vault      https://learn.microsoft.com/azure/application-gateway/key-vault-certs
#   Key vault roles                        https://learn.microsoft.com/azure/key-vault/general/rbac-guide

# -----------------------------------------------------------------------------
# Key vault of MicroCRM: holds the TLS certificate that the shared gateway presents to
# visitors.
# -----------------------------------------------------------------------------

# Shared DNS zone of the key vaults, created by the platform team. The private endpoint writes
# its address there, so that the runner and the gateway find the vault by its usual name.
data "azurerm_private_dns_zone" "vaultcore" {
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = "orion-np-dns-rg"
}

# The vault and its private endpoint, built by the module of the platform team, which closes it
# to the Internet. The tag keeps this version of the module until it is changed here.
module "key_vault" {
  source = "git::https://gitlab.com/younesyousfipro-group/orion/platform-infra.git//modules/key-vault?ref=modules-v1.1.0"

  name_prefix         = "microcrm-np"
  name_suffix         = "7njx" # vault names must be unique in all of Azure
  resource_group_name = data.azurerm_resource_group.microcrm.name
  location            = data.azurerm_resource_group.microcrm.location
  subnet_id           = azurerm_subnet.pe.id
  private_dns_zone_id = data.azurerm_private_dns_zone.vaultcore.id

  # Opens the firewall of the vault to the Azure services that Microsoft trusts, so that the
  # gateway can come and read the certificate. The vault stays closed to the Internet.
  # This only opens the way in: the right to read is given by gateway_reads_certificate, below.
  allow_trusted_services = true
}

locals {
  # Platform subnets allowed to reach the vault, and the priority of their NSG rule
  key_vault_clients = {
    runner = { vnet = "cicd", priority = 100 }    # the MicroCRM team goes through it to import the certificate
    appgw  = { vnet = "ingress", priority = 110 } # gateway: reads the certificate
  }
}

# The subnets above, read by name to get their address range.
data "azurerm_subnet" "key_vault_client" {
  for_each = local.key_vault_clients

  name                 = "orion-np-${each.key}-snet"
  virtual_network_name = data.azurerm_virtual_network.platform[each.value.vnet].name
  resource_group_name  = data.azurerm_virtual_network.platform[each.value.vnet].resource_group_name
}

# Lets each subnet above reach the vault, in HTTPS.
resource "azurerm_network_security_rule" "pe_allow_https" {
  for_each = local.key_vault_clients

  name                        = "allow-https-from-${each.key}"
  resource_group_name         = azurerm_network_security_group.pe.resource_group_name
  network_security_group_name = azurerm_network_security_group.pe.name
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = data.azurerm_subnet.key_vault_client[each.key].address_prefixes[0]
  source_port_range           = "*"
  destination_address_prefix  = azurerm_subnet.pe.address_prefixes[0]
  destination_port_range      = "443"
}

# Refuses everything else, including the rest of the peered VNets, which Azure lets in by default.
resource "azurerm_network_security_rule" "pe_deny_all_inbound" {
  name                        = "deny-all-inbound"
  resource_group_name         = azurerm_network_security_group.pe.resource_group_name
  network_security_group_name = azurerm_network_security_group.pe.name
  priority                    = 4000
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "*"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# Lets the gateway read the certificate in this vault, and only in this one. The role is about
# secrets because the gateway reads a certificate, private key included, as a secret.
resource "azurerm_role_assignment" "gateway_reads_certificate" {
  scope                = module.key_vault.id
  role_definition_name = "Key Vault Secrets User"
  # Identity orion-np-appgw-kv-id, written as an ID because this pipeline may not read the
  # resource group of the gateway; an ID is not a secret. To change if the identity is recreated:
  #   az identity show -g orion-np-ingress-rg -n orion-np-appgw-kv-id --query principalId
  principal_id   = "950685e1-3bd3-4f54-9c1c-562848a262fe"
  principal_type = "ServicePrincipal" # required by the condition on this pipeline's rights
}
