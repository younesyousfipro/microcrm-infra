# Docs:
#   terraform block               https://developer.hashicorp.com/terraform/language/block/terraform
#   Version constraints           https://developer.hashicorp.com/terraform/language/expressions/version-constraints
#   Dependency lock file          https://developer.hashicorp.com/terraform/language/files/dependency-lock

# Settings for Terraform itself: which versions may run this repository. Same versions as the
# repository platform-infra. The exact provider version is pinned in .terraform.lock.hcl, which
# is committed.
terraform {
  # Terraform CLI: any 1.x from 1.17, never 2.0
  required_version = "~> 1.17"

  required_providers {
    # Azure resources only: this repository creates no group and no user in Entra ID
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
  }
}
