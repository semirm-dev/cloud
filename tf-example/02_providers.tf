provider "google" {
  project = var.project_id
  region  = var.region

  # Set on every resource that takes labels, so billing and the console can filter by them
  default_labels = {
    env        = var.environment
    platform   = "gke"
    managed-by = "terraform"
  }
}

# Used by the DR subnet in 05_network.tf
provider "google" {
  alias   = "us"
  project = var.project_id
  region  = "us-central1"

  default_labels = {
    env        = var.environment
    platform   = "gke"
    managed-by = "terraform"
  }
}
