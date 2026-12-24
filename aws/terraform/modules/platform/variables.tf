variable "env" {
  description = "Environment name, e.g. dev or prod. Starts the names of this env's resources."
  type        = string
}

variable "account" {
  description = "Account name, the start of bucket names."
  type        = string
}

variable "region" {
  description = "AWS region every env shares, e.g. eu-west-1. Everything in this env lives here."
  type        = string
}

variable "env_cidr" {
  description = "One block (/16 to /19) per env per region. The module cuts it up with cidrsubnet()."
  type        = string
}

variable "ha" {
  description = "true spreads nodes and NAT gateways over 3 zones, and gives RDS a standby and a bigger instance. false keeps everything in one zone, which is cheaper."
  type        = bool
}

variable "prod" {
  description = "true: production. Keeps database backups and logs longer."
  type        = bool
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version. Upgrade one minor version at a time, the least important env first. EKS supports each for 14 months: https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html"
  type        = string
}

variable "kubectl_cidrs" {
  description = "Public ranges kubectl may connect from, such as your office or VPN. IAM still decides who gets in."
  type        = list(string)

  validation {
    condition     = !contains(var.kubectl_cidrs, "0.0.0.0/0")
    error_message = "Don't open the control plane to everyone, list your own ranges."
  }
}

variable "node_machine_types" {
  description = "Instance types for the app nodes. More than one only with Spot, all the same size: the autoscaler assumes equal nodes."
  type        = list(string)
}

variable "node_spot" {
  description = "true: app nodes run on Spot, cheaper but AWS can take them back at any time. Adds on-demand system nodes and taints the Spot ones."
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

variable "domain" {
  description = "DNS zone of this env, like dev.example.com. Gets a wildcard certificate and a WAF; null for an env without HTTPS."
  type        = string
  default     = null
}

variable "budget_amount" {
  description = "Monthly budget for the env in USD; alerts at 50%, 90% and 100% of it. Null for no budget."
  type        = number
  default     = null
}

variable "alert_emails" {
  description = "Get the budget alerts."
  type        = list(string)
  default     = []
}

variable "delegations" {
  description = "Subdomains that live in another env's zone => its 4 name servers."
  type        = map(list(string))
  default     = {}
}

variable "cluster_admin_role_arns" {
  description = "IAM roles with full access to the cluster, such as the ones Identity Center creates."
  type        = set(string)
  default     = []
}

variable "apps" {
  description = "Apps in namespace apps, by service account name. database: may log in to Postgres. uploads: may read and write the uploads bucket."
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
  description = "Empty secrets to create as <env>/<name>. A person puts the value in."
  type        = set(string)
  default     = []
}

variable "uploads_writer_role_arn" {
  description = "A role in another account that may write to the uploads bucket."
  type        = string
  default     = null
}

variable "replica" {
  description = "A read replica of the database in a second region, in a small VPC of its own (/24 to /26)."
  type = object({
    region = string
    cidr   = string
  })
  default = null
}

variable "cnpg_backups" {
  description = "true: a bucket and a role for CloudNativePG backups."
  type        = bool
  default     = false
}

variable "vpc_peers" {
  description = "VPCs to peer with, by name."
  type = map(object({
    vpc_id     = string
    account_id = string
    cidr       = string
  }))
  default = {}
}

variable "transit_gateway" {
  description = "Hub to join, and the networks behind it."
  type = object({
    id    = string
    cidrs = list(string)
  })
  default = null
}

variable "office_vpn" {
  description = "Site-to-Site VPN: the public IP of the router in the data center, and the networks behind it."
  type = object({
    router_ip = string
    cidrs     = list(string)
  })
  default = null
}

variable "interface_endpoints" {
  description = "AWS services to reach on a private IP, like secretsmanager or sqs. Paid per zone and hour."
  type        = set(string)
  default     = []
}

variable "vm_app" {
  description = "true: also run an app on plain EC2 behind an ALB, without Kubernetes."
  type        = bool
  default     = false

  validation {
    condition     = !var.vm_app || var.domain != null
    error_message = "vm_app needs a domain, for its name and certificate."
  }
}
