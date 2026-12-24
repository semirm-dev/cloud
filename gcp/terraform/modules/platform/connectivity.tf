# Diagram: GCP Connectivity. Everything here is off until its variable is set.
# A connection alone isn't enough: firewall rules must allow the traffic too. IP ranges must not overlap.

# ---------------------------------------------------------------- VPC peering, one to one

# The other side has to create one back. Subnet routes then appear on their own.
resource "google_compute_network_peering" "peer" {
  for_each     = var.vpc_peers
  name         = "${var.env}-${each.key}"
  network      = google_compute_network.vpc.self_link
  peer_network = each.value
}

# ---------------------------------------------------------------- Network Connectivity Center, many networks through one hub

# The hub belongs to the network project, whose admin accepts this spoke.
resource "google_network_connectivity_spoke" "hub" {
  count    = var.ncc_hub == null ? 0 : 1
  name     = "${var.env}-vpc"
  location = "global"
  hub      = var.ncc_hub

  linked_vpc_network {
    uri = google_compute_network.vpc.self_link
  }

  depends_on = [google_project_service.apis]
}

# ---------------------------------------------------------------- HA VPN, a data center to this VPC

resource "google_compute_ha_vpn_gateway" "office" {
  count   = var.office_vpn == null ? 0 : 1
  name    = "${var.env}-office"
  region  = var.region
  network = google_compute_network.vpc.id
}

resource "google_compute_external_vpn_gateway" "office" {
  count           = var.office_vpn == null ? 0 : 1
  name            = "${var.env}-office"
  redundancy_type = "SINGLE_IP_INTERNALLY_REDUNDANT"

  interface {
    id         = 0
    ip_address = var.office_vpn.router_ip
  }

  depends_on = [google_project_service.apis]
}

# Learns the data center's routes over BGP, and tells it ours.
resource "google_compute_router" "office" {
  count   = var.office_vpn == null ? 0 : 1
  name    = "${var.env}-office"
  region  = var.region
  network = google_compute_network.vpc.id

  bgp {
    asn = 64514
  }
}

# One key for both tunnels. Whoever sets up the router reads it from Secret Manager.
ephemeral "random_password" "vpn" {
  length  = 32
  special = false
}

resource "google_secret_manager_secret" "vpn" {
  count     = var.office_vpn == null ? 0 : 1
  secret_id = "${var.env}-office-vpn-key"

  replication {
    user_managed { # auto needs "global" allowed, and org/ only allows Europe
      replicas {
        location = var.region
      }
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "vpn" {
  count                  = var.office_vpn == null ? 0 : 1
  secret                 = google_secret_manager_secret.vpn[0].id
  secret_data_wo         = ephemeral.random_password.vpn.result
  secret_data_wo_version = var.office_vpn.key_version
}

resource "google_compute_vpn_tunnel" "office" {
  count                           = var.office_vpn == null ? 0 : 2
  name                            = "${var.env}-office-${count.index}"
  region                          = var.region
  router                          = google_compute_router.office[0].id
  vpn_gateway                     = google_compute_ha_vpn_gateway.office[0].id
  vpn_gateway_interface           = count.index
  peer_external_gateway           = google_compute_external_vpn_gateway.office[0].id
  peer_external_gateway_interface = 0
  shared_secret_wo                = ephemeral.random_password.vpn.result
  shared_secret_wo_version        = var.office_vpn.key_version # the same number as above, so both get the same key
}

resource "google_compute_router_interface" "office" {
  count      = var.office_vpn == null ? 0 : 2
  name       = "office-${count.index}"
  region     = var.region
  router     = google_compute_router.office[0].name
  ip_range   = "169.254.${10 + count.index}.1/30" # the router in the data center gets .2
  vpn_tunnel = google_compute_vpn_tunnel.office[count.index].name
}

resource "google_compute_router_peer" "office" {
  count           = var.office_vpn == null ? 0 : 2
  name            = "office-${count.index}"
  region          = var.region
  router          = google_compute_router.office[0].name
  interface       = google_compute_router_interface.office[count.index].name
  peer_ip_address = "169.254.${10 + count.index}.2"
  peer_asn        = var.office_vpn.asn
}

# ---------------------------------------------------------------- Private Service Connect, one service on a private IP

resource "google_compute_address" "psc" {
  for_each     = var.private_services
  name         = "${var.env}-${each.key}"
  region       = var.region
  subnetwork   = google_compute_subnetwork.gke.id
  address_type = "INTERNAL"
}

resource "google_compute_forwarding_rule" "psc" {
  for_each              = var.private_services
  name                  = "${var.env}-${each.key}"
  region                = var.region
  network               = google_compute_network.vpc.id
  ip_address            = google_compute_address.psc[each.key].id
  target                = each.value
  load_balancing_scheme = "" # empty for Private Service Connect
}
