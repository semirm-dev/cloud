terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}

locals {
  # Offsets are relative to env_cidr, of any size; the comments show a /16.
  cidr = {
    nodes      = cidrsubnet(var.env_cidr, 6, 0) # x.x.0.0/22
    proxy_only = cidrsubnet(var.env_cidr, 7, 4) # x.x.8.0/23
    vms        = cidrsubnet(var.env_cidr, 6, 3) # x.x.12.0/22, only used by vm_app
    psa        = cidrsubnet(var.env_cidr, 4, 1) # x.x.16.0/20
    services   = cidrsubnet(var.env_cidr, 4, 2) # x.x.32.0/20
    pods       = cidrsubnet(var.env_cidr, 1, 1) # x.x.128.0/17
  }
  node_tag = "gke-${var.env}"
}

locals {
  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.gke.id
}

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "iam.googleapis.com",
    "servicenetworking.googleapis.com",
    "sqladmin.googleapis.com",
    "certificatemanager.googleapis.com",
    "dns.googleapis.com",
    "networkconnectivity.googleapis.com",
    "secretmanager.googleapis.com",
    "storage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}
