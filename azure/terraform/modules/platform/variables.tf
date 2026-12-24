variable "env" {
  description = "Environment name, e.g. dev or prod. Starts the names of this env's resources."
  type        = string
}

variable "name" {
  description = "Subscription name, the start of names that are global across Azure."
  type        = string
}

variable "region" {
  description = "Azure region every env shares, e.g. northeurope. Everything in this env lives here."
  type        = string
}

variable "env_cidr" {
  description = "One block (/16 to /21) per env per region. The module cuts it up with cidrsubnet()."
  type        = string
}

variable "registry_id" {
  description = "The container registry in the ops subscription the nodes pull from."
  type        = string
}

variable "flow_logs_account" {
  description = "Storage account for flow logs. Global: 3-24 lowercase letters and digits."
  type        = string
}

variable "ha" {
  description = "true spreads nodes over 3 zones, gives the database a standby and a bigger size, and turns on the cluster's uptime SLA. false keeps everything in one zone, which is cheaper."
  type        = bool
}

variable "prod" {
  description = "true: production. The cluster has the uptime SLA, and backups and logs are kept longer."
  type        = bool
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version. Upgrade one minor version at a time, the least important env first. AKS supports each for about a year: https://learn.microsoft.com/azure/aks/supported-kubernetes-versions"
  type        = string
}

variable "kubectl_cidrs" {
  description = "Public ranges kubectl may connect from, such as your office or VPN. Entra ID still decides who gets in."
  type        = list(string)
}

variable "node_machine_type" {
  description = "VM size for the app nodes."
  type        = string
}

variable "node_spot" {
  description = "true: app nodes are Spot VMs, cheaper but Azure can take them back at any time."
  type        = bool
}

variable "node_min" {
  description = "Fewest app nodes, across all zones, so a multiple of 3 with HA."
  type        = number
}

variable "node_max" {
  description = "Most app nodes the autoscaler may add, across all zones."
  type        = number
}

variable "max_pods_per_node" {
  description = "30 to 250. Doesn't change how many nodes fit: each takes a /24 of pod IPs either way."
  type        = number
}

variable "domain" {
  description = "DNS zone of this env, like dev.example.com. Gets a public load balancer and a WAF; null for an env without HTTPS."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags on every resource, so billing and inventory can filter by them."
  type        = map(string)
}

variable "budget_amount" {
  description = "Monthly budget for the env in the billing currency; alerts at 50%, 90% and 100% of it. Null for no budget."
  type        = number
  default     = null
}

variable "alert_emails" {
  description = "Get the budget alerts."
  type        = list(string)
  default     = []
}

variable "admins_group" {
  description = "Entra group that administers the cluster, the database and the key vault. Whoever applies must be in it."
  type = object({
    name      = string
    object_id = string
  })
}

variable "delegations" {
  description = "Subdomains that live in another env's zone, like dev => its 4 name servers."
  type        = map(list(string))
  default     = {}
}

variable "apps" {
  description = "Apps in namespace apps, by service account name. uploads: may read and write the uploads container."
  type = map(object({
    uploads = optional(bool, false)
  }))
  default = {}
}

variable "uploads_account" {
  description = "Storage account for uploads. Global: 3-24 lowercase letters and digits."
  type        = string
}

variable "uploads_writer_principal_id" {
  description = "An identity in another subscription of this tenant that may write uploads."
  type        = string
  default     = null
}

variable "signing_key_version" {
  description = "Raise it to rotate the generated signing key."
  type        = number
  default     = 1
}

variable "replica" {
  description = "A read replica of the database in a second region, in a small VNet of its own (/24 to /28)."
  type = object({
    region = string
    cidr   = string
  })
  default = null

  validation {
    condition     = var.replica == null || var.ha
    error_message = "A replica needs ha = true: the small burstable servers can't have one."
  }
}

variable "backup_account" {
  description = "Storage account for CloudNativePG backups; null without it. Global: 3-24 lowercase letters and digits."
  type        = string
  default     = null
}

variable "vnet_peers" {
  description = "VNets to peer with: name => ID."
  type        = map(string)
  default     = {}
}

variable "hub" {
  description = "Hub VNet to join, its firewall, and the networks behind it."
  type = object({
    vnet_id     = string
    firewall_ip = string
    cidrs       = list(string)
  })
  default = null
}

variable "office_vpn" {
  description = "Site-to-site VPN: the public IP of the router in the data center, and the networks behind it."
  type = object({
    router_ip = string
    cidrs     = list(string)
  })
  default = null
}

variable "private_endpoint" {
  description = "true: reach Key Vault on a private IP. Paid per hour."
  type        = bool
  default     = false
}

variable "vm_app" {
  description = "Set it to also run an app on plain VMs behind an Application Gateway, without Kubernetes."
  type = object({
    ssh_public_key = string
  })
  default = null

  validation {
    condition     = var.vm_app == null || var.domain != null
    error_message = "vm_app needs a domain, for its name and certificate."
  }
}
