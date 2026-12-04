terraform {
  required_version = "~> 1.11" # 1.11 is the first version with write-only arguments

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.5"
    }
  }

  # Backends can't read variables, so the bucket is passed at init:
  # terraform init -backend-config="bucket=<your-state-bucket>"
  backend "gcs" {
    prefix = "gke-platform"
  }
}
