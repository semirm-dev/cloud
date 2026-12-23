variable "account_id" {
  description = "AWS account ID (one account per environment)"
  type        = string
}

variable "region" {
  description = "Main AWS region"
  type        = string
  default     = "eu-central-1"
}

variable "dr_region" {
  description = "Where prod keeps a second copy of the database backups"
  type        = string
  default     = "eu-west-1"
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
  description = "One block (/16 to /19) per environment, cut up in 04_locals.tf. Give each env its own so they can be peered later."
  type        = string

  validation {
    condition     = can(cidrhost(var.env_cidr, 0)) && try(tonumber(split("/", var.env_cidr)[1]) >= 16 && tonumber(split("/", var.env_cidr)[1]) <= 19, false)
    error_message = "env_cidr must be a CIDR from /16 to /19, e.g. 10.10.0.0/19."
  }
}

variable "enable_nat" {
  description = "Give the private nodes outbound internet access"
  type        = bool
  default     = true
}

variable "kubernetes_version" {
  description = "EKS version. Upgrade one minor version at a time, dev first."
  type        = string
}

variable "kubectl_cidrs" {
  description = "Where kubectl may connect from, like your office or VPN. IAM still decides who gets in."
  type        = list(string)

  validation {
    condition     = length(var.kubectl_cidrs) > 0 && !contains(var.kubectl_cidrs, "0.0.0.0/0")
    error_message = "List your own ranges, not 0.0.0.0/0. An empty list would also mean everyone."
  }
}

variable "node_pools" {
  description = "Map of node pool configurations (min/max are per zone: 3 zones in prod, 1 elsewhere)"
  type = map(object({
    instance_types = list(string)
    min_per_zone   = number
    max_per_zone   = number
    spot           = optional(bool, false)
  }))
}

variable "microservices" {
  description = "Services that get their own IAM role"
  type        = list(string)
  default     = ["orders-api", "payments-api", "billing-worker"]
}

variable "signing_key_version" {
  description = "Increment to rotate the key the APIs sign their tokens with"
  type        = number
  default     = 1
}

variable "monthly_budget_usd" {
  description = "Alerts go out at 50%, 90% and 100% of it"
  type        = number
}

variable "alert_emails" {
  description = "Who gets the budget alerts"
  type        = list(string)
}

variable "import_assets_bucket" {
  description = "Set to true if the assets bucket already exists and should be adopted"
  type        = bool
  default     = false
}
