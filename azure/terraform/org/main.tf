# Diagrams: Azure Subscriptions (A), Azure IAM (A person)
# Management groups over the subscriptions, limits nobody below can undo, and people in groups. Apply
# once, as an admin of the tenant's root management group. The subscriptions, the state storage and
# the Entra groups developers and admins (with MFA) come first, by hand. See the README.

terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
  }

  backend "azurerm" {
    storage_account_name = "acmetfstate"
    container_name       = "tfstate"
    key                  = "org.tfstate"
    use_azuread_auth     = true
    use_cli              = true
  }
}

locals {
  subscriptions = jsondecode(file("${path.module}/../subscriptions.json"))

  groups = {
    ops  = "acme-ops"
    test = "acme-dev"
    prod = "acme-prod"
  }

  # Everyone on dev, a few on prod. A role on a management group reaches everything inside it.
  access = {
    test-developers = { group = "developers", role = "Contributor", scope = azurerm_management_group.env["test"].id }
    prod-read       = { group = "developers", role = "Reader", scope = azurerm_management_group.env["prod"].id }
    admins          = { group = "admins", role = "Owner", scope = azurerm_management_group.acme.id }
  }
}

provider "azurerm" {
  subscription_id                = local.subscriptions["acme-ops"]
  resource_providers_to_register = ["Microsoft.Insights", "Microsoft.Management", "Microsoft.OperationalInsights"]
  features {}
}

# ---------------------------------------------------------------- Management groups

resource "azurerm_management_group" "acme" {
  name         = "acme"
  display_name = "acme"
}

resource "azurerm_management_group" "env" {
  for_each                   = local.groups
  name                       = "acme-${each.key}"
  display_name               = each.key
  parent_management_group_id = azurerm_management_group.acme.id
}

resource "azurerm_management_group_subscription_association" "env" {
  for_each            = local.groups
  management_group_id = azurerm_management_group.env[each.key].id
  subscription_id     = "/subscriptions/${local.subscriptions[each.value]}"
}

# ---------------------------------------------------------------- What nobody may do, owners included

data "azurerm_policy_definition_built_in" "allowed_locations" {
  display_name = "Allowed locations"
}

resource "azurerm_management_group_policy_assignment" "only_europe" {
  name                 = "only-europe"
  display_name         = "Only regions in Europe"
  management_group_id  = azurerm_management_group.acme.id
  policy_definition_id = data.azurerm_policy_definition_built_in.allowed_locations.id
  parameters = jsonencode({
    listOfAllowedLocations = { value = ["northeurope", "westeurope"] }
  })
}

# ---------------------------------------------------------------- People

data "azuread_group" "group" {
  for_each         = toset([for a in local.access : a.group])
  display_name     = each.key
  security_enabled = true
}

resource "azurerm_role_assignment" "access" {
  for_each             = local.access
  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = data.azuread_group.group[each.value.group].object_id
  principal_type       = "Group"
}

# ---------------------------------------------------------------- Who did what, in every subscription

resource "azurerm_log_analytics_workspace" "audit" {
  name                = "org-audit"
  location            = "northeurope"
  resource_group_name = "ops"
  sku                 = "PerGB2018"
  retention_in_days   = 365
  tags                = { platform = "acme", managed-by = "terraform" }
}

resource "azurerm_monitor_diagnostic_setting" "activity" {
  for_each                   = local.subscriptions
  name                       = "org-audit"
  target_resource_id         = "/subscriptions/${each.value}"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.audit.id

  dynamic "enabled_log" {
    for_each = ["Administrative", "Policy", "Security"]
    content {
      category = enabled_log.value
    }
  }
}

# For admins_group in envs/<env>/main.tf.
output "admins_group_object_id" {
  value = data.azuread_group.group["admins"].object_id
}
