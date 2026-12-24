account_id         = "222222222222"
environment        = "prod"
env_cidr           = "10.20.0.0/16"
kubernetes_version = "1.36"
kubectl_cidrs      = ["203.0.113.10/32"] # your office or VPN

monthly_budget_usd = 1500
alert_emails       = ["you@example.com"]

# Per zone, and prod has 3 of them
node_pools = {
  system = {
    instance_types = ["t3a.large"]
    min_per_zone   = 1
    max_per_zone   = 2
  }
  app = {
    instance_types = ["m7a.xlarge"]
    min_per_zone   = 1
    max_per_zone   = 5
  }
  # Several types of the same size, so there's nearly always Spot capacity
  batch = {
    instance_types = ["m7a.xlarge", "m6a.xlarge", "m7i.xlarge"]
    min_per_zone   = 0
    max_per_zone   = 5
    spot           = true
  }
}
