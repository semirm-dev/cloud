resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
    "servicenetworking.googleapis.com",
    "sqladmin.googleapis.com",
  ])

  service            = each.key
  disable_on_destroy = false
}

resource "google_compute_network" "vpc" {
  name                    = "${local.name_prefix}-vpc"
  routing_mode            = "REGIONAL" # switch to GLOBAL for hybrid connectivity
  auto_create_subnetworks = false

  # Nothing here references the API resource, so the order has to be explicit
  depends_on = [google_project_service.apis]
}

resource "google_compute_subnetwork" "gke" {
  name                     = "${local.name_prefix}-subnet"
  ip_cidr_range            = local.cidr.nodes
  network                  = google_compute_network.vpc.id
  private_ip_google_access = true

  dynamic "secondary_ip_range" {
    for_each = { pods = local.cidr.pods, services = local.cidr.services }
    content {
      range_name    = secondary_ip_range.key
      ip_cidr_range = secondary_ip_range.value
    }
  }

  # A sample of the connections to and from every VM, for when something looks wrong
  log_config {
    aggregation_interval = "INTERVAL_5_SEC"
    flow_sampling        = local.is_prod ? 0.2 : 0.1 # billed per GB, raise it while you investigate
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# Needed by regional and internal L7 load balancers (Gateway classes gke-l7-rilb, gke-l7-regional-external-managed)
resource "google_compute_subnetwork" "proxy_only" {
  name          = "${local.name_prefix}-proxy-only"
  network       = google_compute_network.vpc.id
  ip_cidr_range = local.cidr.proxy_only
  purpose       = "REGIONAL_MANAGED_PROXY"
  role          = "ACTIVE"
}

# Lands in us-central1 because of the aliased provider
resource "google_compute_subnetwork" "dr" {
  provider = google.us

  name                     = "${local.name_prefix}-dr-subnet"
  ip_cidr_range            = local.cidr.dr
  network                  = google_compute_network.vpc.id
  private_ip_google_access = true
}

resource "google_compute_router" "router" {
  count = var.enable_cloud_nat ? 1 : 0

  name    = "${local.name_prefix}-router"
  network = google_compute_network.vpc.id
}

# No prevent_destroy, so enable_cloud_nat = false can still drop them. Add it once partners allowlist these.
resource "google_compute_address" "nat" {
  count = local.nat_ip_count

  name = "${local.name_prefix}-nat-${count.index}"

  depends_on = [google_project_service.apis]
}

resource "google_compute_router_nat" "nat" {
  count = var.enable_cloud_nat ? 1 : 0

  name                                = "${local.name_prefix}-nat"
  router                              = google_compute_router.router[0].name
  nat_ip_allocate_option              = "MANUAL_ONLY"
  nat_ips                             = google_compute_address.nat[*].self_link
  source_subnetwork_ip_ranges_to_nat  = "LIST_OF_SUBNETWORKS"
  enable_dynamic_port_allocation      = true  # a busy node gets more ports instead of a fixed 64
  enable_endpoint_independent_mapping = false # must be off with dynamic port allocation
  min_ports_per_vm                    = 64
  max_ports_per_vm                    = 4096

  subnetwork {
    name                    = google_compute_subnetwork.gke.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  # Only the connections NAT had to drop, like when a node ran out of ports
  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

resource "google_compute_firewall" "allow_internal" {
  name          = "${local.name_prefix}-allow-internal"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = [local.cidr.nodes, local.cidr.pods]

  allow {
    protocol = "all"
  }
}

resource "google_compute_firewall" "allow_lb_health_checks" {
  name          = "${local.name_prefix}-allow-lb-health-checks"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 1000
  source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
  target_tags   = [local.node_tag]

  allow {
    protocol = "tcp"
  }
}

# GCP already drops what no rule allows, but that implied rule logs nothing. This one does.
resource "google_compute_firewall" "deny_all_ingress" {
  name          = "${local.name_prefix}-deny-all-ingress"
  network       = google_compute_network.vpc.id
  direction     = "INGRESS"
  priority      = 65534
  source_ranges = ["0.0.0.0/0"]

  deny {
    protocol = "all"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# Private connection between the VPC and Google-managed services (Cloud SQL)
resource "google_compute_global_address" "sql_range" {
  name          = "${local.name_prefix}-sql-range"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  address       = cidrhost(local.cidr.sql, 0)
  prefix_length = tonumber(split("/", local.cidr.sql)[1])
  network       = google_compute_network.vpc.id
}

resource "google_service_networking_connection" "sql" {
  network                 = google_compute_network.vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.sql_range.name]
  deletion_policy         = "ABANDON" # otherwise destroy fails while Cloud SQL still holds the range
}
