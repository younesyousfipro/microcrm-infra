# Docs:
#   azurerm provider settings     https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs
#   azurerm with OIDC             https://registry.terraform.io/providers/hashicorp/azurerm/5.16.0/docs/guides/service_principal_oidc

# How Terraform talks to Azure. Nothing about the login here: whoever runs this code brings it,
# through environment variables.
#   - the pipeline (the normal way): OIDC as microcrm-np-infra-id;
#   - a person (break glass): the "az login" session, the provider's default.
provider "azurerm" {
  features {}
}
