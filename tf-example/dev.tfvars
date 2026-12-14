project_id  = "my-dev-project"
environment = "dev"
env_cidr    = "10.10.0.0/19" # 32 nodes at most

node_pools = {
  system = {
    machine_type = "e2-standard-2"
    min_nodes    = 1
    max_nodes    = 2
    spot         = true
  }
}
