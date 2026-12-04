resource "google_sql_database_instance" "main" {
  name                = "${local.name_prefix}-postgres"
  database_version    = "POSTGRES_16"
  region              = var.region
  deletion_protection = local.is_prod

  settings {
    edition           = "ENTERPRISE" # Postgres 16 defaults to ENTERPRISE_PLUS, which rejects db-custom tiers
    tier              = local.is_prod ? "db-custom-4-16384" : "db-custom-1-3840"
    availability_type = local.is_prod ? "REGIONAL" : "ZONAL"
    user_labels       = local.common_labels

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.vpc.id
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = local.is_prod
    }
  }

  lifecycle {
    prevent_destroy = true                    # Must be a literal, so it applies to dev too
    ignore_changes  = [settings[0].disk_size] # Storage auto-increase is not drift
  }

  depends_on = [google_service_networking_connection.sql]
}

resource "google_sql_database" "orders" {
  name     = "orders"
  instance = google_sql_database_instance.main.name
}

# New value on every run, never stored in state. It is only sent to GCP when
# db_password_version changes, so the user and the secret stay in sync.
ephemeral "random_password" "db_pass" {
  length           = 24
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "google_sql_user" "app_user" {
  name                = "orders_svc"
  instance            = google_sql_database_instance.main.name
  password_wo         = ephemeral.random_password.db_pass.result
  password_wo_version = var.db_password_version
}

# Without this copy nobody would ever know the password
resource "google_secret_manager_secret" "db_pass" {
  secret_id = "${local.name_prefix}-db-password"
  labels    = local.common_labels

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "db_pass" {
  secret                 = google_secret_manager_secret.db_pass.id
  secret_data_wo         = ephemeral.random_password.db_pass.result
  secret_data_wo_version = var.db_password_version

  lifecycle {
    create_before_destroy = true # On rotation, add the new version before dropping the old one
  }
}
