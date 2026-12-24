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
    prefix = "platform/dev"
  }
}

provider "google" {
  project = "acme-dev"
  region  = "europe-west1"

  # Set on every resource that takes labels, so billing and inventory can filter by them.
  # Add team, cost-center, ... as your org needs.
  default_labels = {
    env        = "dev"
    platform   = "acme"
    managed-by = "terraform"
  }
}

module "platform" {
  source = "../../modules/platform"

  env               = "dev"
  project_id        = "acme-dev"
  region            = "europe-west1"
  location          = "europe-west1-b"
  env_cidr          = "10.10.0.0/19"
  ha                = false
  prod              = false
  nat_ip_count      = 1
  node_machine_type = "e2-standard-4"
  node_disk_type    = "pd-balanced"
  node_spot         = false
  node_min          = 2
  node_max          = 4
  max_pods_per_node = 64
  domain            = "dev.example.com"

  apps = {
    orders-api     = { database = true, uploads = true }
    billing-worker = { uploads = true }
  }
  manual_secrets = ["smtp-password"]
}

output "platform" {
  value = module.platform
}
