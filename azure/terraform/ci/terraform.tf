# What lets GitHub Actions in acme/infra run Terraform for envs/dev and envs/prod, with no secrets.
# The workflows are in ../../ci. This root is applied by hand: the pipeline must not change its own access.

variable "github_infra_subject" {
  description = "Like github_subject, for the repo that holds this Terraform"
  type        = string

  validation {
    condition     = replace(var.github_infra_subject, "/@[0-9]+/", "") == "repo:acme/infra"
    error_message = "Must be repo:acme/infra, with or without @<id> after each name. See the README."
  }
}

locals {
  env_scopes = {
    dev  = "/subscriptions/${local.subscriptions["acme-dev"]}"
    prod = "/subscriptions/${local.subscriptions["acme-prod"]}"
  }

  # Three per env. Azure only matches this exact subject, so any workflow on main of the repo can be "plan".
  terraform = {
    pr-dev     = { env = "dev", job = "pr", subject = "pull_request" }
    pr-prod    = { env = "prod", job = "pr", subject = "pull_request" }
    plan-dev   = { env = "dev", job = "plan", subject = "ref:refs/heads/main" }
    plan-prod  = { env = "prod", job = "plan", subject = "ref:refs/heads/main" }
    apply-dev  = { env = "dev", job = "apply", subject = "environment:dev" }
    apply-prod = { env = "prod", job = "apply", subject = "environment:production" }
  }

  readers  = { for key, id in local.terraform : key => id if id.job != "apply" }
  planners = { for key, id in local.terraform : key => id if id.job == "plan" }
  appliers = { for key, id in local.terraform : key => id if id.job == "apply" }
}

resource "azurerm_user_assigned_identity" "terraform" {
  for_each            = local.terraform
  name                = "terraform-${each.key}"
  location            = "northeurope"
  resource_group_name = "ops"
  tags                = { platform = "acme", managed-by = "terraform" }
}

resource "azurerm_federated_identity_credential" "terraform" {
  for_each                  = local.terraform
  name                      = "github"
  user_assigned_identity_id = azurerm_user_assigned_identity.terraform[each.key].id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "${var.github_infra_subject}:${each.value.subject}"
}

# ---------------------------------------------------------------- Read

# Reader, and switching on the Azure services a new subscription has off, which the provider does on
# every run. A pull request can run its own code with it, so it can't open the vault.
resource "azurerm_role_definition" "terraform_read" {
  name              = "terraform-read"
  scope             = local.env_scopes["dev"]
  assignable_scopes = values(local.env_scopes)

  permissions {
    actions = ["*/read", "*/register/action"]
  }
}

resource "azurerm_role_assignment" "terraform_read" {
  for_each           = local.readers
  scope              = local.env_scopes[each.value.env]
  role_definition_id = azurerm_role_definition.terraform_read.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.terraform[each.key].principal_id
  principal_type     = "ServicePrincipal"
}

# What the provider also reads when it refreshes: the kubectl config, the log workspace's keys, and the
# value of each secret Terraform made, write-only ones too. Main only, where the code was reviewed.
resource "azurerm_role_definition" "terraform_refresh" {
  name              = "terraform-refresh"
  scope             = local.env_scopes["dev"]
  assignable_scopes = values(local.env_scopes)

  permissions {
    actions = [
      "Microsoft.ContainerService/managedClusters/listClusterUserCredential/action",
      "Microsoft.OperationalInsights/workspaces/sharedKeys/action",
    ]
    data_actions = [
      "Microsoft.KeyVault/vaults/certificates/read",
      "Microsoft.KeyVault/vaults/secrets/getSecret/action",
      "Microsoft.KeyVault/vaults/secrets/readMetadata/action",
    ]
  }
}

resource "azurerm_role_assignment" "terraform_refresh" {
  for_each           = local.planners
  scope              = local.env_scopes[each.value.env]
  role_definition_id = azurerm_role_definition.terraform_refresh.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.terraform[each.key].principal_id
  principal_type     = "ServicePrincipal"
}

# The platform module lets its nodes pull from the registry, and a refresh reads that grant.
resource "azurerm_role_assignment" "terraform_registry_read" {
  for_each             = local.planners
  scope                = azurerm_container_registry.images.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.terraform[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- Apply

# Owner, because modules/platform hands out roles, and whoever can do that can get the rest. What guards
# it is the GitHub environment: main only, and reviewers for production. Owner can't open a vault.
resource "azurerm_role_assignment" "terraform_apply" {
  for_each = {
    for pair in setproduct(keys(local.appliers), ["Owner", "Key Vault Administrator"]) :
    "${pair[0]}/${pair[1]}" => { key = pair[0], role = pair[1] }
  }

  scope                = local.env_scopes[local.appliers[each.value.key].env]
  role_definition_name = each.value.role
  principal_id         = azurerm_user_assigned_identity.terraform[each.value.key].principal_id
  principal_type       = "ServicePrincipal"
}

# On the registry it can only hand out, or take back, AcrPull.
resource "azurerm_role_assignment" "terraform_registry_apply" {
  for_each             = local.appliers
  scope                = azurerm_container_registry.images.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.terraform[each.key].principal_id
  principal_type       = "ServicePrincipal"

  condition_version = "2.0"
  condition         = <<-EOT
    (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
      OR @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {7f951dda-4ed3-4680-a7ca-43fe172d538d}
    )
    AND
    (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
      OR @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {7f951dda-4ed3-4680-a7ca-43fe172d538d}
    )
  EOT
}

# ---------------------------------------------------------------- State

# Each reaches its own env's state and no other. Listing works on the whole container, but shows only names.
resource "azurerm_role_assignment" "terraform_state" {
  for_each             = local.terraform
  scope                = "/subscriptions/${local.subscriptions["acme-ops"]}/resourceGroups/ops/providers/Microsoft.Storage/storageAccounts/acmetfstate/blobServices/default/containers/tfstate"
  role_definition_name = each.value.job == "apply" ? "Storage Blob Data Contributor" : "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.terraform[each.key].principal_id
  principal_type       = "ServicePrincipal"

  condition_version = "2.0"
  condition         = <<-EOT
    (
      (
        !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read'} AND NOT SubOperationMatches{'Blob.List'})
        AND !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write'})
        AND !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/add/action'})
        AND !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/move/action'})
        AND !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/delete'})
      )
      OR @Resource[Microsoft.Storage/storageAccounts/blobServices/containers/blobs:path] StringEquals 'platform/${each.value.env}.tfstate'
    )
  EOT
}

output "terraform_client_ids" {
  value = { for key, identity in azurerm_user_assigned_identity.terraform : key => identity.client_id }
}
