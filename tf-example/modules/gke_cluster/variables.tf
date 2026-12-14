variable "project_id" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "location" {
  description = "Region for a regional cluster, zone for a zonal one"
  type        = string
}

variable "release_channel" {
  type = string
}

variable "deletion_protection" {
  type = bool
}

variable "network_id" {
  type = string
}

variable "subnet_id" {
  description = "Subnet with secondary ranges named pods and services"
  type        = string
}

variable "maintenance_recurrence" {
  description = "RRULE for the upgrade window, e.g. FREQ=WEEKLY;BYDAY=SA,SU"
  type        = string
}

variable "kms_key_id" {
  description = "KMS key that encrypts Kubernetes Secrets"
  type        = string
}

variable "node_tag" {
  description = "Network tag on every node, for firewall rules"
  type        = string
}

variable "node_pools" {
  description = "min/max are totals across all zones"
  type = map(object({
    machine_type = string
    min_nodes    = number
    max_nodes    = number
    spot         = optional(bool, false)
  }))
}
