output "name" {
  value = google_container_cluster.primary.name
}

output "location" {
  value = google_container_cluster.primary.location
}

output "dns_endpoint" {
  value = google_container_cluster.primary.control_plane_endpoints_config[0].dns_endpoint_config[0].endpoint
}

output "workload_pool" {
  value = google_container_cluster.primary.workload_identity_config[0].workload_pool
}

output "node_pool_ids" {
  value = { for name, pool in google_container_node_pool.pools : name => pool.id }
}
