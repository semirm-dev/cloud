# Diagrams: GCP IAM (Pod in GKE), GCP Secrets, GCP Databases (how the app logs in)
# Each app is a Kubernetes service account apps/<name>, and gets only what var.apps asks for.

locals {
  # Add /ns/<namespace>/sa/<service account> for one pod identity. No Google service account needed.
  pod_principal = "principal://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject"

  database_apps = toset([for name, app in var.apps : name if app.database])
  upload_apps   = toset([for name, app in var.apps : name if app.uploads])
}

# Cloud SQL only knows Google service accounts, so apps that use the database need one after all.
# Annotate the Kubernetes one with iam.gke.io/gcp-service-account.
resource "google_service_account" "app" {
  for_each     = local.database_apps
  account_id   = "${var.env}-${each.key}"
  display_name = "${each.key} (${var.env})"

  depends_on = [google_project_service.apis]
}

resource "google_service_account_iam_member" "app" {
  for_each           = local.database_apps
  service_account_id = google_service_account.app[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[apps/${each.key}]"

  depends_on = [google_container_cluster.gke] # the identity pool exists once the cluster does
}

# These two roles can only be given on the project. The database has one server per project here.
resource "google_project_iam_member" "app_database" {
  for_each = { for pair in setproduct(local.database_apps, ["cloudsql.client", "cloudsql.instanceUser"]) : join("-", pair) => {
    app  = pair[0]
    role = "roles/${pair[1]}"
  } }
  project = var.project_id
  role    = each.value.role
  member  = "serviceAccount:${google_service_account.app[each.value.app].email}"
}

# Logs in without a password. What it may do in the database is still set with GRANT.
resource "google_sql_user" "app" {
  for_each = local.database_apps
  instance = google_sql_database_instance.pg.name
  name     = trimsuffix(google_service_account.app[each.key].email, ".gserviceaccount.com")
  type     = "CLOUD_IAM_SERVICE_ACCOUNT"
}

# ---------------------------------------------------------------- Uploads

resource "google_storage_bucket" "uploads" {
  name                        = "${var.project_id}-uploads"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true # an overwrite or delete keeps the old object
  }

  depends_on = [google_project_service.apis]
}

resource "google_storage_bucket_iam_member" "app_uploads" {
  for_each = local.upload_apps
  bucket   = google_storage_bucket.uploads.name
  role     = "roles/storage.objectUser"
  member = (contains(local.database_apps, each.key)
    ? "serviceAccount:${google_service_account.app[each.key].email}"
    : "${local.pod_principal}/ns/apps/sa/${each.key}"
  )

  depends_on = [google_container_cluster.gke]
}

# Another project's service account gets the role directly. Unlike on AWS, there's no role to assume.
resource "google_storage_bucket_iam_member" "uploads_writer" {
  count  = var.uploads_writer == null ? 0 : 1
  bucket = google_storage_bucket.uploads.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${var.uploads_writer}"
}

# ---------------------------------------------------------------- Secrets
# External Secrets Operator copies these into the cluster.

# Generated here, seen by nobody, not in the state. Rotate it by raising signing_key_version.
ephemeral "random_password" "signing_key" {
  length  = 64
  special = false
}

# Everything but signing-key starts empty: a person puts the value in once.
resource "google_secret_manager_secret" "secret" {
  for_each  = setunion(["signing-key"], var.manual_secrets)
  secret_id = "${var.env}-${each.key}"

  replication {
    user_managed { # auto needs "global" allowed, and org/ only allows Europe
      replicas {
        location = var.region
      }
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "signing_key" {
  secret                 = google_secret_manager_secret.secret["signing-key"].id
  secret_data_wo         = ephemeral.random_password.signing_key.result
  secret_data_wo_version = var.signing_key_version
}

# On each secret, not on the project.
resource "google_secret_manager_secret_iam_member" "external_secrets" {
  for_each  = google_secret_manager_secret.secret
  secret_id = each.value.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "${local.pod_principal}/ns/external-secrets/sa/external-secrets"

  depends_on = [google_container_cluster.gke]
}

# ---------------------------------------------------------------- DNS add-ons

# ExternalDNS writes the A records, cert-manager the temporary TXT ones.
resource "google_dns_managed_zone_iam_member" "dns" {
  for_each     = var.domain == null ? toset([]) : toset(["external-dns", "cert-manager"])
  managed_zone = google_dns_managed_zone.env[0].name
  role         = "roles/dns.admin"
  member       = "${local.pod_principal}/ns/${each.key}/sa/${each.key}"

  depends_on = [google_container_cluster.gke]
}

# They look for the zone by name first, and listing zones can only be allowed on the project.
resource "google_project_iam_member" "dns" {
  for_each = var.domain == null ? toset([]) : toset(["external-dns", "cert-manager"])
  project  = var.project_id
  role     = "roles/dns.reader"
  member   = "${local.pod_principal}/ns/${each.key}/sa/${each.key}"

  depends_on = [google_container_cluster.gke]
}
