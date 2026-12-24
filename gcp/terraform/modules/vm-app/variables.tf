variable "name" {
  description = "Starts the names of everything here."
  type        = string
}

variable "region" {
  type = string
}

variable "network" {
  type = string
}

variable "subnet_cidr" {
  description = "Range for the VMs."
  type        = string
}

variable "database_cidr" {
  description = "Where Cloud SQL is."
  type        = string
}

variable "bucket" {
  description = "Bucket the app may read."
  type        = string
}

variable "security_policy" {
  description = "Cloud Armor policy in front of the app."
  type        = string
}

variable "ssl_policy" {
  type = string
}

variable "certificate_map_id" {
  description = "Certificate map that covers hostname."
  type        = string
}

variable "dns_zone" {
  description = "Cloud DNS zone for hostname."
  type        = string
}

variable "hostname" {
  description = "Name users open."
  type        = string
}
