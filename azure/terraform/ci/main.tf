# Diagrams: Azure CICD, Azure IAM (GitHub Actions)
# The image registry in acme-ops, and what lets GitHub Actions push to it with no secrets.
# Apply once. Its own root, so images and CI access stay when an env is destroyed.

terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
  }

  backend "azurerm" {
    storage_account_name = "acmetfstate"
    container_name       = "tfstate"
    key                  = "ci.tfstate"
    use_azuread_auth     = true
    use_cli              = true
  }
}

locals {
  subscriptions = jsondecode(file("${path.module}/../subscriptions.json"))
}

provider "azurerm" {
  subscription_id                = local.subscriptions["acme-ops"]
  resource_providers_to_register = ["Microsoft.ContainerRegistry", "Microsoft.ManagedIdentity"]
  features {}
}

# How GitHub names the repo in its tokens. Repos created, renamed or transferred after 15 July 2026
# have IDs in it (repo:owner@123/name@456), so look it up, see the README.
variable "github_subject" {
  type = string

  validation {
    condition     = replace(var.github_subject, "/@[0-9]+/", "") == "repo:acme/shop"
    error_message = "Must be repo:acme/shop, with or without @<id> after each name. See the README."
  }
}

data "azurerm_client_config" "current" {}

# Every env pulls from here, so prod runs the image dev tested.
resource "azurerm_container_registry" "images" {
  name                = "acmeimages" # global, letters and digits only
  location            = "northeurope"
  resource_group_name = "ops"
  sku                 = "Standard"
  admin_enabled       = false # no shared password
  tags                = { platform = "acme", managed-by = "terraform" }

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_user_assigned_identity" "ci" {
  name                = "github-ci"
  location            = "northeurope"
  resource_group_name = "ops"
  tags                = { platform = "acme", managed-by = "terraform" }
}

# Only main of this one repo gets a token; pull requests and forks are rejected here. Azure
# matches the subject only, so unlike GCP and AWS any workflow on main of the repo can push.
resource "azurerm_federated_identity_credential" "github" {
  name                      = "github-main"
  user_assigned_identity_id = azurerm_user_assigned_identity.ci.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "${var.github_subject}:ref:refs/heads/main"
}

# Push to this registry only, nothing else in the subscription
resource "azurerm_role_assignment" "ci_push" {
  scope                = azurerm_container_registry.images.id
  role_definition_name = "AcrPush"
  principal_id         = azurerm_user_assigned_identity.ci.principal_id
  principal_type       = "ServicePrincipal"
}

output "client_id" {
  value = azurerm_user_assigned_identity.ci.client_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "subscription_id" {
  value = local.subscriptions["acme-ops"]
}
