account_id         = "111111111111"
environment        = "dev"
env_cidr           = "10.10.0.0/19"
kubernetes_version = "1.36"
kubectl_cidrs      = ["203.0.113.10/32"] # your own IP: curl -4 ifconfig.me

monthly_budget_usd = 100
alert_emails       = ["you@example.com"]

node_pools = {
  system = {
    instance_types = ["t3a.large"]
    min_per_zone   = 1
    max_per_zone   = 2
  }
}
