output "subnet_id" {
  description = "ID of the GKE worker nodes subnet"
  value       = google_compute_subnetwork.gke.id
}

output "kubeconfig_command" {
  description = "Run this to point kubectl at the cluster"
  value       = "gcloud container clusters get-credentials ${module.gke_cluster.name} --location ${module.gke_cluster.location} --project ${var.project_id}"
}

output "node_pool_ids" {
  description = "Node pool name => ID"
  value       = module.gke_cluster.node_pool_ids
}

output "service_account_emails" {
  description = "Microservice => Google service account email"
  value       = { for svc, sa in google_service_account.services : svc => sa.email }
}

output "db_private_ip" {
  description = "Private IP of the Postgres instance"
  value       = google_sql_database_instance.main.private_ip_address
}
