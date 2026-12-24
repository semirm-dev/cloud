output "cluster_name" {
  value = aws_eks_cluster.eks.name
}

output "vpc_id" {
  value = local.vpc_id
}

# Give these to partners who need to allowlist your egress.
output "nat_ips" {
  value = aws_eip.nat[*].public_ip
}

output "db_endpoint" {
  value = aws_db_instance.pg.address
}

# Secrets Manager secret with the admin user and password.
output "db_secret_arn" {
  value = aws_db_instance.pg.master_user_secret[0].secret_arn
}

# Paste these at your registrar, or into delegations of the env that has the parent zone.
output "name_servers" {
  value = one(aws_route53_zone.env[*].name_servers)
}

output "certificate_arn" {
  value = one(aws_acm_certificate.env[*].arn)
}

# For the wafv2-acl-arn annotation.
output "waf_arn" {
  value = one(aws_wafv2_web_acl.env[*].arn)
}
