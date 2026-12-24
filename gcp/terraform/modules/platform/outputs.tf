output "cluster_name" {
  value = google_container_cluster.gke.name
}

output "cluster_location" {
  value = google_container_cluster.gke.location
}

# Give these to partners who need to allowlist your egress.
output "nat_ips" {
  value = google_compute_address.nat[*].address
}

output "sql_private_ip" {
  value = google_sql_database_instance.pg.private_ip_address
}

output "sql_connection_name" {
  value = google_sql_database_instance.pg.connection_name
}

output "ingress_ip" {
  value = one(google_compute_global_address.ingress[*].address)
}

# Paste these at your registrar, or into delegations of the env that has the parent zone.
output "name_servers" {
  value = one(google_dns_managed_zone.env[*].name_servers)
}

# Names for the Gateway and its policies.
output "gateway" {
  value = {
    address         = one(google_compute_global_address.ingress[*].name)
    certificate_map = one(google_certificate_manager_certificate_map.env[*].name)
    ssl_policy      = one(google_compute_ssl_policy.env[*].name)
    security_policy = one(google_compute_security_policy.waf[*].name)
  }
}

# For the annotation iam.gke.io/gcp-service-account on each app's Kubernetes service account.
output "app_service_accounts" {
  value = { for name, account in google_service_account.app : name => account.email }
}
