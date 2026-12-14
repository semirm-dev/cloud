terraform {
  required_providers {
    google = {
      source = "hashicorp/google"
    }
  }
}

resource "google_service_account" "nodes" {
  account_id   = "${var.cluster_name}-nodes"
  display_name = "GKE worker nodes"
}

# Logs and metrics, the minimum a node needs
resource "google_project_iam_member" "nodes" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.nodes.member
}

resource "google_project_iam_member" "nodes_registry" {
  project = var.project_id
  role    = "roles/artifactregistry.reader"
  member  = google_service_account.nodes.member
}

resource "google_container_cluster" "primary" {
  name                = var.cluster_name
  location            = var.location
  deletion_protection = var.deletion_protection

  network                   = var.network_id
  subnetwork                = var.subnet_id
  networking_mode           = "VPC_NATIVE"
  default_max_pods_per_node = 64                  # a /25 of pod IPs per node
  datapath_provider         = "ADVANCED_DATAPATH" # Dataplane V2, enforces NetworkPolicy

  # Node pools are managed separately below.
  # Deprecated in google provider 8.x; its replacement, initial_node_count = 0, needs 8.x.
  remove_default_node_pool = true
  initial_node_count       = 1

  release_channel {
    channel = var.release_channel
  }

  # Upgrades start only inside this window. GKE needs at least 48 hours of it every 32 days.
  maintenance_policy {
    recurring_window {
      start_time = "2026-01-03T02:00:00Z"
      end_time   = "2026-01-03T08:00:00Z"
      recurrence = var.maintenance_recurrence
    }
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = true
  }

  # kubectl goes through the DNS endpoint, and Google checks your IAM login on every request
  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = true
    }
  }

  master_authorized_networks_config {
    gcp_public_cidrs_access_enabled = false
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  database_encryption {
    state    = "ENCRYPTED"
    key_name = var.kms_key_id
  }

  gateway_api_config {
    channel = "CHANNEL_STANDARD"
  }

  # GKE's defaults today, pinned so a change in them doesn't silently drop app logs or Prometheus
  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  # No enable_components: listing them would turn off the metric packages GKE adds by default
  monitoring_config {
    managed_prometheus {
      enabled = true
    }
  }
}

resource "google_container_node_pool" "pools" {
  for_each = var.node_pools

  name     = "${each.key}-pool"
  cluster  = google_container_cluster.primary.id
  location = var.location

  autoscaling {
    total_min_node_count = each.value.min_nodes
    total_max_node_count = each.value.max_nodes
    location_policy      = "BALANCED"
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  upgrade_settings {
    strategy        = "SURGE"
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = each.value.machine_type
    spot            = each.value.spot
    disk_type       = "pd-balanced"
    disk_size_gb    = 100
    image_type      = "COS_CONTAINERD"
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    tags            = [var.node_tag]

    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }
  }

  # Nodes fail to register if they boot before their role is granted
  depends_on = [google_project_iam_member.nodes, google_project_iam_member.nodes_registry]
}
