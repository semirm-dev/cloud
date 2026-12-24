# Diagram: GCP Databases (C). A copy in a second region, a bit behind the primary. If the region
# fails, promote it by hand and point the app at it. It copies mistakes too, so it's no backup.
# The VPC is global, so it needs no network of its own.
resource "google_sql_database_instance" "replica" {
  count                = var.replica_region == null ? 0 : 1
  name                 = "${var.env}-pg-replica"
  region               = var.replica_region
  database_version     = google_sql_database_instance.pg.database_version
  master_instance_name = google_sql_database_instance.pg.name
  deletion_protection  = true

  settings {
    edition           = "ENTERPRISE"
    tier              = google_sql_database_instance.pg.settings[0].tier
    availability_type = "ZONAL"
    disk_autoresize   = true

    deletion_protection_enabled = true

    database_flags {
      name  = "cloudsql.iam_authentication"
      value = "on"
    }

    ip_configuration {
      ipv4_enabled    = false
      private_network = local.network
      ssl_mode        = "ENCRYPTED_ONLY"
    }
  }

  depends_on = [google_service_networking_connection.psa]
}
