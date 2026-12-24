# Diagram: GCP Databases (B). What CloudNativePG needs from GCP: a bucket for its backups, and an
# identity for the pods of Cluster "pg" in namespace "db". The database itself is YAML.
# Base backups + WAL archive, written by the Barman Cloud plugin. Retention is set in the
# ObjectStore, not with bucket lifecycle rules.
resource "google_storage_bucket" "pg_backups" {
  count                       = var.cnpg_backups ? 1 : 0
  name                        = "${var.project_id}-pg-backups"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  # The backup identity can delete objects (barman prunes old backups), so a compromised
  # Postgres pod could too. Deleted objects stay restorable for 30 days.
  soft_delete_policy {
    retention_duration_seconds = 2592000
  }

  depends_on = [google_project_service.apis]
}

resource "google_service_account" "pg_backup" {
  count        = var.cnpg_backups ? 1 : 0
  account_id   = "${var.env}-pg-backup"
  display_name = "CloudNativePG backups (${var.env})"

  depends_on = [google_project_service.apis]
}

resource "google_storage_bucket_iam_member" "pg_backup" {
  # barman-cloud checks the bucket before writing, hence the second role
  for_each = var.cnpg_backups ? toset(["roles/storage.objectAdmin", "roles/storage.legacyBucketReader"]) : toset([])
  bucket   = google_storage_bucket.pg_backups[0].name
  role     = each.value
  member   = "serviceAccount:${google_service_account.pg_backup[0].email}"
}

# Lets the Kubernetes service account CNPG creates for Cluster "pg" in namespace "db" act as pg_backup.
resource "google_service_account_iam_member" "pg_backup_workload_identity" {
  count              = var.cnpg_backups ? 1 : 0
  service_account_id = google_service_account.pg_backup[0].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[db/pg]"

  depends_on = [google_container_cluster.gke] # the identity pool exists once the cluster does
}
