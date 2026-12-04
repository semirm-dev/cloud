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

variable "admin_cidr" {
  description = "CIDR allowed to reach the Kubernetes API (your office/VPN/home IP)"
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0))
    error_message = "admin_cidr must be a valid CIDR, e.g. 203.0.113.10/32."
  }
}

variable "secondary_ranges" {
  description = "Secondary subnet ranges. GKE needs the keys pods and services."
  type        = map(string)
  default = {
    pods     = "10.16.0.0/16"
    services = "10.17.0.0/20"
  }
}

variable "enable_cloud_nat" {
  description = "Give the private nodes outbound internet access"
  type        = bool
  default     = true
}

variable "node_pools" {
  description = "Map of GKE node pool configurations (min/max are per zone)"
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
