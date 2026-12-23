# Only a warning if it fails. EKS answers /healthz without a login, but only from the ranges in kubectl_cidrs.
check "cluster_health" {
  data "http" "healthz" {
    url         = "${module.eks_cluster.endpoint}/healthz"
    ca_cert_pem = module.eks_cluster.ca_certificate
  }

  assert {
    condition     = data.http.healthz.status_code == 200
    error_message = "Kubernetes API health check returned ${data.http.healthz.status_code}!"
  }
}
