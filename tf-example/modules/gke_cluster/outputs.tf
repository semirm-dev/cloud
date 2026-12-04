output "name" {
  value = google_container_cluster.primary.name
}

output "location" {
  value = google_container_cluster.primary.location
}

output "endpoint" {
  value = google_container_cluster.primary.endpoint
}

output "ca_certificate" {
  value = base64decode(google_container_cluster.primary.master_auth[0].cluster_ca_certificate)
}

output "workload_pool" {
  value = google_container_cluster.primary.workload_identity_config[0].workload_pool
}

output "node_pool_ids" {
  value = { for name, pool in google_container_node_pool.pools : name => pool.id }
}
