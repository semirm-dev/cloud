# Only a warning if it fails. The DNS endpoint checks your Google login on
# every request, so the check sends the same token Terraform runs with.
data "google_client_config" "current" {}

check "cluster_health" {
  data "http" "healthz" {
    url = "https://${module.gke_cluster.dns_endpoint}/healthz"
    request_headers = {
      Authorization = "Bearer ${data.google_client_config.current.access_token}"
    }
  }

  assert {
    condition     = data.http.healthz.status_code == 200
    error_message = "Kubernetes API health check returned ${data.http.healthz.status_code}!"
  }
}
