provider "google" {
  project = var.project_id
  region  = var.region
}

# Used by the DR subnet in 05_network.tf
provider "google" {
  alias   = "us"
  project = var.project_id
  region  = "us-central1"
}
