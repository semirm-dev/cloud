data "google_project" "current" {}

locals {
  name_prefix = "gke-${var.environment}-eu"
  is_prod     = var.environment == "prod"
  node_tag    = "${local.name_prefix}-nodes"

  # Offsets are relative to env_cidr, of any size; the comments show a /16
  cidr = {
    nodes      = cidrsubnet(var.env_cidr, 6, 0) # x.x.0.0/22
    dr         = cidrsubnet(var.env_cidr, 6, 1) # x.x.4.0/22, the us-central1 subnet
    proxy_only = cidrsubnet(var.env_cidr, 7, 4) # x.x.8.0/23
    sql        = cidrsubnet(var.env_cidr, 4, 1) # x.x.16.0/20
    services   = cidrsubnet(var.env_cidr, 4, 2) # x.x.32.0/20
    pods       = cidrsubnet(var.env_cidr, 1, 1) # x.x.128.0/17
  }

  # Static so partners can allowlist them. Two in prod, so one can be swapped without an outage.
  nat_ip_count = var.enable_cloud_nat ? (local.is_prod ? 2 : 1) : 0

  # Project numbers are unique, so this bucket name is too
  assets_bucket = "assets-${data.google_project.current.number}"

  # { "orders-api" = "sa-orders-api", ... }
  sa_map = { for svc in var.microservices : svc => "sa-${svc}" }

  # ["orders-api", "payments-api"]
  apis_only = [for svc in var.microservices : svc if endswith(svc, "-api")]
}
