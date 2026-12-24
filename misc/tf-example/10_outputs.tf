output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.vpc.id
}

output "kubeconfig_command" {
  description = "Run this to point kubectl at the cluster"
  value       = "aws eks update-kubeconfig --name ${module.eks_cluster.name} --region ${var.region}"
}

output "node_group_ids" {
  description = "Node group (<pool>-<zone>) => ID"
  value       = module.eks_cluster.node_group_ids
}

output "service_role_arns" {
  description = "Microservice => IAM role"
  value       = { for svc, role in aws_iam_role.services : svc => role.arn }
}

output "db_endpoint" {
  description = "Private hostname of the Postgres instance"
  value       = aws_db_instance.main.address
}

output "db_admin_secret_arn" {
  description = "Secrets Manager secret with the admin user and password"
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}

output "signing_key_secret_arn" {
  description = "Secrets Manager secret the APIs read their signing key from"
  value       = aws_secretsmanager_secret.signing_key.arn
}

output "nat_ips" {
  description = "Outbound traffic leaves from these. Give them to partners who allowlist you."
  value       = [for ip in aws_eip.nat : ip.public_ip]
}
