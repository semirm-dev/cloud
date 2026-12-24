variable "name" {
  description = "Starts the names of everything here."
  type        = string
}

variable "region" {
  type = string
}

variable "resource_group" {
  type = string
}

variable "vnet_name" {
  type = string
}

variable "gateway_cidr" {
  description = "Range for the Application Gateway, nothing else."
  type        = string
}

variable "app_cidr" {
  description = "Range for the VMs."
  type        = string
}

variable "nat_gateway_id" {
  description = "The way out for the VMs."
  type        = string
}

variable "container_id" {
  description = "Storage container the app may read."
  type        = string
}

variable "key_vault_id" {
  description = "Where the certificate is kept."
  type        = string
}

variable "dns_zone" {
  type = object({ name = string, resource_group_name = string })
}

variable "hostname" {
  description = "Name in the DNS zone, without the domain."
  type        = string
}

variable "ssh_public_key" {
  type = string
}

variable "tags" {
  type = map(string)
}
