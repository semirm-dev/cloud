# Diagram: Azure Databases (B). What CloudNativePG needs from Azure: storage for its backups, and an
# identity for the pods of Cluster "pg" in namespace "db". The database itself is YAML.
# Base backups + WAL archive, written by the Barman Cloud plugin. Retention is set in the
# ObjectStore. The backup identity can delete blobs, so a compromised Postgres pod could
# too: deleted and overwritten blobs stay restorable for 30 days.
resource "azurerm_storage_account" "backups" {
  count                           = var.backup_account == null ? 0 : 1
  name                            = var.backup_account
  location                        = var.region
  resource_group_name             = azurerm_resource_group.env.name
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false # Entra ID only

  blob_properties {
    versioning_enabled = true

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

resource "azurerm_storage_container" "backups" {
  count              = var.backup_account == null ? 0 : 1
  name               = "pg-backups"
  storage_account_id = azurerm_storage_account.backups[0].id
}

resource "azurerm_storage_management_policy" "backups" {
  count              = var.backup_account == null ? 0 : 1
  storage_account_id = azurerm_storage_account.backups[0].id

  rule {
    name    = "expire"
    enabled = true

    filters {
      blob_types = ["blockBlob"]
    }

    actions {
      version {
        delete_after_days_since_creation = 30
      }
    }
  }
}

resource "azurerm_user_assigned_identity" "backup" {
  count               = var.backup_account == null ? 0 : 1
  name                = "${local.cluster}-backup"
  location            = var.region
  resource_group_name = azurerm_resource_group.env.name
  tags                = var.tags
}

# The service account CNPG creates for Cluster "pg".
resource "azurerm_federated_identity_credential" "backup" {
  count                     = var.backup_account == null ? 0 : 1
  name                      = "backup"
  user_assigned_identity_id = azurerm_user_assigned_identity.backup[0].id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = azurerm_kubernetes_cluster.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:db:pg"
}

resource "azurerm_role_assignment" "backup" {
  count                = var.backup_account == null ? 0 : 1
  scope                = azurerm_storage_container.backups[0].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.backup[0].principal_id
  principal_type       = "ServicePrincipal"
}
