project_id  = "my-prod-project"
environment = "prod"
env_cidr    = "10.20.0.0/16" # 256 nodes at most

# Totals across the 3 zones: a multiple of 3 keeps them even
node_pools = {
  system = {
    machine_type = "e2-standard-2"
    min_nodes    = 3
    max_nodes    = 6
  }
  app = {
    machine_type = "e2-standard-4"
    min_nodes    = 3
    max_nodes    = 15
  }
  batch = {
    machine_type = "e2-standard-4"
    min_nodes    = 0
    max_nodes    = 15
    spot         = true
  }
}
