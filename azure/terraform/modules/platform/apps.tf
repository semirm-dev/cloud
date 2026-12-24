# Diagrams: Azure IAM (Pod in AKS), Azure Secrets, Azure Databases (how the app logs in)
# Each app gets an identity through its service account apps/<name>, and only what var.apps asks for.

locals {
  # Identity => the service account that may use it
  pod_identities = merge(
    { for name, app in var.apps : name => "apps:${name}" },
    { external-secrets = "external-secrets:external-secrets" },
    local.https ? {
      external-dns = "external-dns:external-dns"
      cert-manager = "cert-manager:cert-manager"
    } : {},
  )
}

resource "azurerm_user_assigned_identity" "pod" {
  for_each            = local.pod_identities
  name                = "${var.env}-${each.key}"
  location            = var.region
  resource_group_name = azurerm_resource_group.env.name
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "pod" {
  for_each                  = local.pod_identities
  name                      = "aks"
  user_assigned_identity_id = azurerm_user_assigned_identity.pod[each.key].id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:${each.value}"
}

# Apps with database = true log in to Postgres as their identity. Azure has no resource for that user:
# the README shows the one SQL line that creates it.

# ---------------------------------------------------------------- Uploads

resource "azurerm_storage_account" "uploads" {
  name                            = var.uploads_account
  location                        = var.region
  resource_group_name             = azurerm_resource_group.env.name
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false # Entra ID only

  blob_properties {
    versioning_enabled = true # an overwrite keeps the old blob

    delete_retention_policy {
      days = 30
    }

    container_delete_retention_policy {
      days = 30
    }
  }

  tags = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "uploads" {
  name               = "uploads"
  storage_account_id = azurerm_storage_account.uploads.id
}

resource "azurerm_role_assignment" "app_uploads" {
  for_each             = { for name, app in var.apps : name => app if app.uploads }
  scope                = azurerm_storage_container.uploads.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.pod[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# Another subscription's identity gets the role directly. Unlike on AWS, there's no role to assume.
resource "azurerm_role_assignment" "uploads_writer" {
  count                = var.uploads_writer_principal_id == null ? 0 : 1
  scope                = azurerm_storage_container.uploads.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.uploads_writer_principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- Secrets

resource "azurerm_key_vault" "env" {
  name                          = "${var.name}-kv" # global, at most 24 characters
  location                      = var.region
  resource_group_name           = azurerm_resource_group.env.name
  tenant_id                     = data.azurerm_subscription.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = true # Entra ID decides who gets in; private_endpoint adds a private way
  tags                          = var.tags
}

# Owner alone can't touch what's inside a vault. Whoever applies this must be in the group.
resource "azurerm_role_assignment" "vault_admins" {
  scope                = azurerm_key_vault.env.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = var.admins_group.object_id
  principal_type       = "Group"
}

# External Secrets Operator reads the whole vault, because people add secrets to it by hand.
resource "azurerm_role_assignment" "external_secrets" {
  scope                = azurerm_key_vault.env.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.pod["external-secrets"].principal_id
  principal_type       = "ServicePrincipal"
}

# Generated here, seen by nobody, not in the state. Rotate it by raising signing_key_version.
ephemeral "random_password" "signing_key" {
  length  = 64
  special = false
}

resource "azurerm_key_vault_secret" "signing_key" {
  name             = "signing-key"
  key_vault_id     = azurerm_key_vault.env.id
  value_wo         = ephemeral.random_password.signing_key.result
  value_wo_version = var.signing_key_version
  tags             = var.tags

  depends_on = [azurerm_role_assignment.vault_admins]
}

# Who read or changed a secret. Not logged by default.
resource "azurerm_monitor_diagnostic_setting" "vault" {
  name                       = "audit"
  target_resource_id         = azurerm_key_vault.env.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.aks.id

  enabled_log {
    category = "AuditEvent"
  }
}

# ---------------------------------------------------------------- DNS add-ons

# ExternalDNS writes the CNAMEs, cert-manager the temporary TXT records. Only in this env's zone.
resource "azurerm_role_assignment" "dns" {
  for_each             = local.https ? toset(["external-dns", "cert-manager"]) : toset([])
  scope                = azurerm_dns_zone.env[0].id
  role_definition_name = "DNS Zone Contributor"
  principal_id         = azurerm_user_assigned_identity.pod[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# ExternalDNS lists the zones in the group to find its own.
resource "azurerm_role_assignment" "external_dns_reader" {
  count                = local.https ? 1 : 0
  scope                = azurerm_resource_group.env.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.pod["external-dns"].principal_id
  principal_type       = "ServicePrincipal"
}
