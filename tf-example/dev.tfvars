project_id  = "my-dev-project"
environment = "dev"
admin_cidr  = "203.0.113.10/32" # Replace with your IP

node_pools = {
  system = {
    machine_type = "e2-standard-2"
    min_nodes    = 1
    max_nodes    = 2
    spot         = true
  }
}
