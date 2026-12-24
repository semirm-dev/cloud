terraform {
  required_version = ">= 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }

  backend "gcs" {
    bucket = "acme-tfstate"
    prefix = "platform/prod"
  }
}

provider "google" {
  project = "acme-prod"
  region  = "europe-west1"

  # Set on every resource that takes labels, so billing and inventory can filter by them.
  # Add team, cost-center, ... as your org needs.
  default_labels = {
    env        = "prod"
    platform   = "acme"
    managed-by = "terraform"
  }
}

module "platform" {
  source = "../../modules/platform"

  env               = "prod"
  project_id        = "acme-prod"
  region            = "europe-west1"
  location          = "europe-west1"
  env_cidr          = "10.20.0.0/18"
  ha                = true
  prod              = true
  nat_ip_count      = 2
  node_machine_type = "n2d-standard-16"
  node_disk_type    = "pd-balanced"
  node_spot         = false
  node_min          = 3
  node_max          = 6
  max_pods_per_node = 64
  domain            = "example.com"

  apps = {
    orders-api     = { database = true, uploads = true }
    billing-worker = { uploads = true }
  }
  manual_secrets = ["smtp-password"]

  # A copy in a second region, for when an hour of downtime costs a lot. Doubles the database bill.
  # replica_region = "europe-west4"
}

output "platform" {
  value = module.platform
}
