# The key that encrypts the cluster's Kubernetes Secrets. Apply this once per
# environment, before the main folder, and never destroy it: GCP never deletes
# a key ring and its name stays taken, so keeping it here lets the main folder
# be destroyed and rebuilt.

terraform {
  required_version = "~> 1.11"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }

  # terraform init -backend-config="bucket=<your-state-bucket>"
  backend "gcs" {
    prefix = "gke-platform-kms"
  }
}

variable "project_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type    = string
  default = "europe-west1"
}

provider "google" {
  project = var.project_id
  region  = var.region

  default_labels = {
    env        = var.environment
    platform   = "gke"
    managed-by = "terraform"
  }
}

resource "google_project_service" "cloudkms" {
  service            = "cloudkms.googleapis.com"
  disable_on_destroy = false
}

# Same name 06_gke.tf looks up
resource "google_kms_key_ring" "gke" {
  name     = "gke-${var.environment}-eu"
  location = var.region

  depends_on = [google_project_service.cloudkms]
}

resource "google_kms_crypto_key" "gke_secrets" {
  name            = "gke-secrets"
  key_ring        = google_kms_key_ring.gke.id
  rotation_period = "7776000s" # 90 days

  lifecycle {
    prevent_destroy = true # without this key every Secret in the cluster is unreadable
  }
}

output "gke_secrets_key" {
  value = google_kms_crypto_key.gke_secrets.id
}
