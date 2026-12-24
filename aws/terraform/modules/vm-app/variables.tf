variable "name" {
  description = "Starts the names of everything here."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnets" {
  description = "For the load balancer, in at least 2 zones."
  type        = list(string)
}

variable "private_subnets" {
  description = "For the servers."
  type        = list(string)
}

variable "certificate_arn" {
  description = "ACM certificate that covers hostname."
  type        = string
}

variable "web_acl_arn" {
  description = "WAF in front of the load balancer."
  type        = string
}

variable "database_sg_id" {
  description = "Security group of the database the app connects to."
  type        = string
}

variable "bucket_arn" {
  description = "Bucket the app may read."
  type        = string
}

variable "zone_id" {
  description = "Route 53 zone for hostname."
  type        = string
}

variable "hostname" {
  description = "Name users open."
  type        = string
}
