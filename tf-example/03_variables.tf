variable "project_id" {
  description = "GCP project ID (one project per environment)"
  type        = string
}

variable "region" {
  description = "Main GCP region"
  type        = string
  default     = "europe-west1"
}

variable "environment" {
  description = "Deployment environment name"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be dev, staging, or prod."
  }
}

variable "env_cidr" {
  description = "One block (/12 to /19) per environment, cut up in 04_locals.tf. Give each env its own so they can be peered later."
  type        = string

  validation {
    condition     = can(cidrhost(var.env_cidr, 0)) && try(tonumber(split("/", var.env_cidr)[1]) >= 12 && tonumber(split("/", var.env_cidr)[1]) <= 19, false)
    error_message = "env_cidr must be a CIDR from /12 to /19, e.g. 10.10.0.0/19."
  }
}

variable "enable_cloud_nat" {
  description = "Give the private nodes outbound internet access"
  type        = bool
  default     = true
}

variable "node_pools" {
  description = "Map of GKE node pool configurations (min/max are totals across all zones)"
  type = map(object({
    machine_type = string
    min_nodes    = number
    max_nodes    = number
    spot         = optional(bool, false)
  }))
}

variable "microservices" {
  description = "Services that get their own Google service account"
  type        = list(string)
  default     = ["orders-api", "payments-api", "billing-worker"]
}

variable "db_password_version" {
  description = "Increment to rotate the database password"
  type        = number
  default     = 1
}

variable "import_assets_bucket" {
  description = "Set to true if the assets bucket already exists and should be adopted"
  type        = bool
  default     = false
}
