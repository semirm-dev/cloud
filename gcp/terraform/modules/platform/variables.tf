variable "env" {
  description = "Environment name, e.g. dev or prod. Starts the names of this env's resources."
  type        = string
}

variable "project_id" {
  description = "The env's GCP project, where its cluster and everything else lives."
  type        = string
}

variable "region" {
  description = "GCP region every env shares, e.g. europe-west1. The network, NAT, Cloud SQL and keys live here; the cluster goes where location says."
  type        = string
}

variable "location" {
  description = "Where the GKE cluster runs: the region for HA (regional cluster), else any one zone in it (zonal cluster), e.g. europe-west1-b. Changing it after the cluster exists replaces the cluster."
  type        = string
}

variable "env_cidr" {
  description = "One block (/12 to /19) per env per region. The module cuts it up with cidrsubnet()."
  type        = string
}

variable "ha" {
  description = "true gives Cloud SQL a standby in another zone and a bigger tier. The cluster's zones come from location, not from this."
  type        = bool
}

variable "prod" {
  description = "true: production. Picks the STABLE release channel, longer backups and denser flow logs."
  type        = bool
}

variable "nat_ip_count" {
  description = "Static external IPs on the Cloud NAT. Outbound traffic leaves from these, so they are what third parties allowlist."
  type        = number
}

variable "node_machine_type" {
  description = "Machine type for the app nodes, e.g. e2-standard-4."
  type        = string
}

variable "node_disk_type" {
  description = "Boot disk type for the app nodes, set by the machine family: pd-balanced, or hyperdisk-balanced for n4."
  type        = string
}

variable "node_spot" {
  description = "true: app nodes are Spot VMs, cheaper but GCP can take them back at any time. Adds on-demand system nodes and taints the Spot ones."
  type        = bool
}

variable "node_min" {
  description = "Fewest app nodes, in total across all zones."
  type        = number
}

variable "node_max" {
  description = "Most app nodes the autoscaler may add, in total across all zones."
  type        = number
}

variable "max_pods_per_node" {
  description = "Pods one node may run. GKE gives each node twice this in pod IPs, rounded up to a power of 2, so a higher cap means fewer nodes fit the pod range. Fixed once the cluster exists."
  type        = number
}

variable "domain" {
  description = "DNS zone of this env, like dev.example.com. Gets a wildcard certificate and Cloud Armor; null for an env without HTTPS."
  type        = string
  default     = null
}

variable "delegations" {
  description = "Subdomains that live in another env's zone => its 4 name servers, each ending in a dot."
  type        = map(list(string))
  default     = {}
}

variable "control_plane_cidr" {
  description = "Where GKE's control plane comes from, to open 9443 for webhooks. Known after the first apply."
  type        = string
  default     = null
}

variable "apps" {
  description = "Apps in namespace apps, by service account name. database: may log in to Cloud SQL. uploads: may read and write the uploads bucket."
  type = map(object({
    database = optional(bool, false)
    uploads  = optional(bool, false)
  }))
  default = {}
}

variable "signing_key_version" {
  description = "Raise it to rotate the generated signing key."
  type        = number
  default     = 1
}

variable "manual_secrets" {
  description = "Empty secrets to create as <env>-<name>. A person puts the value in."
  type        = set(string)
  default     = []
}

variable "uploads_writer" {
  description = "Email of a service account in another project that may write to the uploads bucket."
  type        = string
  default     = null
}

variable "replica_region" {
  description = "A read replica of the database in this second region."
  type        = string
  default     = null
}

variable "cnpg_backups" {
  description = "true: a bucket and an identity for CloudNativePG backups."
  type        = bool
  default     = false
}

variable "vpc_peers" {
  description = "VPCs to peer with: name => projects/<project>/global/networks/<network>."
  type        = map(string)
  default     = {}
}

variable "ncc_hub" {
  description = "Network Connectivity Center hub to join: projects/<project>/locations/global/hubs/<hub>."
  type        = string
  default     = null
}

variable "office_vpn" {
  description = "HA VPN: the public IP and BGP number of the router in the data center. Raise key_version for a new key."
  type = object({
    router_ip   = string
    asn         = number
    key_version = optional(number, 1)
  })
  default = null
}

variable "private_services" {
  description = "Services to reach on a private IP: name => service attachment."
  type        = map(string)
  default     = {}
}

variable "vm_app" {
  description = "true: also run an app on plain VMs behind a load balancer, without Kubernetes."
  type        = bool
  default     = false

  validation {
    condition     = !var.vm_app || var.domain != null
    error_message = "vm_app needs a domain, for its name and certificate."
  }
}
