resource "google_service_account" "services" {
  for_each = local.sa_map

  account_id   = each.value
  display_name = each.key

  depends_on = [google_project_service.apis]
}

# Lets the Kubernetes service account default/<service> act as the Google one
resource "google_service_account_iam_member" "workload_identity" {
  for_each = local.sa_map

  service_account_id = google_service_account.services[each.key].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${module.gke_cluster.workload_pool}[default/${each.key}]"
}

# Only the APIs talk to the database, the worker doesn't
resource "google_secret_manager_secret_iam_member" "db_pass" {
  for_each = toset(local.apis_only)

  secret_id = google_secret_manager_secret.db_pass.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.services[each.key].member
}
