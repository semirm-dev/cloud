data "aws_availability_zones" "available" {
  state            = "available"
  exclude_zone_ids = ["use1-az3", "cac1-az3"] # EKS can't place a control plane in these

  filter {
    name   = "zone-type"
    values = ["availability-zone"] # no Local Zones
  }
}

locals {
  name_prefix = "${var.environment}-platform"
  is_prod     = var.environment == "prod"

  tags = {
    env        = var.environment
    platform   = "eks"
    managed-by = "terraform"
  }

  # Subnets always span 3 zones, they're free. Nodes and NAT gateways cost money, so only prod has them in all 3.
  zones      = slice(sort(data.aws_availability_zones.available.names), 0, 3)
  node_zones = local.is_prod ? local.zones : slice(local.zones, 0, 1)
  nat_zones  = var.enable_nat ? local.node_zones : []

  # Zone => range. Offsets are relative to env_cidr, of any size; the comments show a /16.
  cidr = {
    private       = { for i, zone in local.zones : zone => cidrsubnet(var.env_cidr, 2, i) }       # x.x.0.0/18, x.x.64.0/18, x.x.128.0/18
    public        = { for i, zone in local.zones : zone => cidrsubnet(var.env_cidr, 6, 48 + i) }  # x.x.192.0/22, ...
    database      = { for i, zone in local.zones : zone => cidrsubnet(var.env_cidr, 6, 52 + i) }  # x.x.208.0/22, ...
    control_plane = { for i, zone in local.zones : zone => cidrsubnet(var.env_cidr, 8, 224 + i) } # x.x.224.0/24, ...
  }

  # Bucket names are global, the account ID makes them unique
  assets_bucket    = "${local.name_prefix}-assets-${var.account_id}"
  flow_logs_bucket = "${local.name_prefix}-flow-logs-${var.account_id}"

  # { "orders-api" = "dev-platform-orders-api", ... }
  service_roles = { for svc in var.microservices : svc => "${local.name_prefix}-${svc}" }

  # ["orders-api", "payments-api"]
  apis_only = [for svc in var.microservices : svc if endswith(svc, "-api")]
}
