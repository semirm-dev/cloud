variable "cluster_name" {
  type = string
}

variable "kubernetes_version" {
  type = string
}

variable "deletion_protection" {
  type = bool
}

variable "log_retention_days" {
  description = "How long to keep the control plane logs"
  type        = number
}

variable "control_plane_subnet_ids" {
  description = "In at least 2 zones"
  type        = list(string)
}

variable "node_subnet_ids" {
  description = "Zone => private subnet. Every pool gets a node group in each."
  type        = map(string)
}

variable "kubectl_cidrs" {
  description = "Where the public API endpoint may be reached from"
  type        = list(string)
}

variable "kms_key_arn" {
  description = "KMS key that encrypts Kubernetes Secrets"
  type        = string
}

variable "node_pools" {
  description = "min/max are per zone. Spot pools are tainted, so at least one pool must not be Spot."
  type = map(object({
    instance_types = list(string)
    min_per_zone   = number
    max_per_zone   = number
    spot           = optional(bool, false)
  }))

  validation {
    condition     = anytrue([for pool in var.node_pools : !pool.spot && pool.min_per_zone > 0])
    error_message = "One pool must be on-demand with min_per_zone above 0, DNS and the add-ons run there."
  }
}
