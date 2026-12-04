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

variable "admin_cidr" {
  type = string
}

variable "node_pools" {
  type = map(object({
    machine_type = string
    min_nodes    = number
    max_nodes    = number
    spot         = optional(bool, false)
  }))
}

variable "labels" {
  type = map(string)
}
