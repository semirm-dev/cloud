# Diagrams: GCP Projects (A), GCP IAM (A person)
# The organization: one project per env, limits nobody can undo, and people in groups. Apply once, as
# an organization admin. Two things come first, by hand: the acme-ops project, which holds this
# state, and the Google groups developers and admins, with MFA. See the README.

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
    prefix = "org"
  }
}

variable "org_id" {
  description = "Organization number, from: gcloud organizations list"
  type        = string
}

variable "billing_account" {
  description = "Who pays, from: gcloud billing accounts list"
  type        = string
}

# These APIs need a quota project when you apply with your own credentials.
provider "google" {
  project               = "acme-ops"
  region                = "europe-west1"
  billing_project       = "acme-ops"
  user_project_override = true

  default_labels = {
    platform   = "acme"
    managed-by = "terraform"
  }
}

locals {
  org = "organizations/${var.org_id}"

  projects = {
    acme-dev  = "test"
    acme-prod = "prod"
  }

  # Everyone on dev, a few on prod.
  access = {
    dev-developers = { project = "acme-dev", group = "developers@example.com", role = "roles/editor" }
    prod-read      = { project = "acme-prod", group = "developers@example.com", role = "roles/viewer" }
    dev-admins     = { project = "acme-dev", group = "admins@example.com", role = "roles/owner" }
    prod-admins    = { project = "acme-prod", group = "admins@example.com", role = "roles/owner" }
  }
}

resource "google_project_service" "apis" {
  for_each = toset([
    "cloudbilling.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "iam.googleapis.com",
    "logging.googleapis.com",
    "orgpolicy.googleapis.com",
    "serviceusage.googleapis.com",
  ])
  service            = each.value
  disable_on_destroy = false
}

# ---------------------------------------------------------------- Folders and projects

resource "google_folder" "env" {
  for_each     = toset(values(local.projects))
  display_name = each.key
  parent       = local.org

  depends_on = [google_project_service.apis]
}

resource "google_project" "env" {
  for_each            = local.projects
  name                = each.key
  project_id          = each.key # unique across all of Google Cloud
  folder_id           = google_folder.env[each.value].name
  billing_account     = var.billing_account
  auto_create_network = false # the default network lets SSH and RDP in from anywhere
  deletion_policy     = "PREVENT"
}

# ---------------------------------------------------------------- What nobody may do, owners included

resource "google_org_policy_policy" "enforced" {
  for_each = toset([
    "compute.skipDefaultNetworkCreation",
    "iam.disableServiceAccountKeyCreation", # no keys: pods, VMs and CI all log in without one
    "storage.publicAccessPrevention",
  ])
  name   = "${local.org}/policies/${each.key}"
  parent = local.org

  spec {
    rules {
      enforce = "TRUE"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_org_policy_policy" "no_public_vms" {
  name   = "${local.org}/policies/compute.vmExternalIpAccess"
  parent = local.org

  spec {
    rules {
      deny_all = "TRUE"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_org_policy_policy" "only_europe" {
  name   = "${local.org}/policies/gcp.resourceLocations"
  parent = local.org

  spec {
    rules {
      values {
        allowed_values = ["in:eu-locations"]
      }
    }
  }

  depends_on = [google_project_service.apis]
}

# ---------------------------------------------------------------- People

resource "google_project_iam_member" "access" {
  for_each = local.access
  project  = google_project.env[each.value.project].project_id
  role     = each.value.role
  member   = "group:${each.value.group}"
}

# ---------------------------------------------------------------- Who did what, in every project

# Reading a secret isn't logged by default.
resource "google_organization_iam_audit_config" "secrets" {
  org_id  = var.org_id
  service = "secretmanager.googleapis.com"

  audit_log_config {
    log_type = "DATA_READ"
  }
}

resource "google_logging_project_bucket_config" "audit" {
  project        = "acme-ops"
  location       = "europe-west1"
  bucket_id      = "org-audit"
  retention_days = 365

  depends_on = [google_project_service.apis]
}

resource "google_logging_organization_sink" "audit" {
  name             = "org-audit"
  org_id           = var.org_id
  include_children = true
  destination      = "logging.googleapis.com/${google_logging_project_bucket_config.audit.id}"
  filter           = "logName:\"cloudaudit.googleapis.com\""
}

resource "google_project_iam_member" "audit_writer" {
  project = "acme-ops"
  role    = "roles/logging.bucketWriter"
  member  = google_logging_organization_sink.audit.writer_identity
}
