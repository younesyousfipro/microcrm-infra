# Docs:
#   azurerm backend               https://developer.hashicorp.com/terraform/language/backend/azurerm

# Where the state of this repository lives: in the storage account of the MicroCRM team, in the
# container "microcrm-infra", the only one this pipeline may write. The platform team created
# both and gave the right (repository platform-infra).
# The login comes from the environment, as for the provider (providers.tf).
terraform {
  backend "azurerm" {
    storage_account_name = "microcrmtfstatenp7njx"
    container_name       = "microcrm-infra"
    key                  = "microcrm-infra.tfstate"

    # Entra ID instead of an access key: the storage refuses access keys
    use_azuread_auth = true
  }
}
