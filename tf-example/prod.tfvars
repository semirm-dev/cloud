project_id  = "my-prod-project"
environment = "prod"
admin_cidr  = "203.0.113.0/24" # Replace with your office/VPN range

node_pools = {
  system = {
    machine_type = "e2-standard-2"
    min_nodes    = 1
    max_nodes    = 2
  }
  app = {
    machine_type = "e2-standard-4"
    min_nodes    = 1
    max_nodes    = 5
  }
  batch = {
    machine_type = "e2-standard-4"
    min_nodes    = 0
    max_nodes    = 5
    spot         = true
  }
}
