# Only a warning if it fails. Run Terraform from an IP inside admin_cidr,
# otherwise the API server is unreachable.
check "cluster_health" {
  data "http" "healthz" {
    url         = "https://${module.gke_cluster.endpoint}/healthz"
    ca_cert_pem = module.gke_cluster.ca_certificate
  }

  assert {
    condition     = data.http.healthz.status_code == 200
    error_message = "Kubernetes API health check returned ${data.http.healthz.status_code}!"
  }
}
