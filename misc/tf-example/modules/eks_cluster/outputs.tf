output "name" {
  value = aws_eks_cluster.primary.name
}

output "endpoint" {
  value = aws_eks_cluster.primary.endpoint
}

output "ca_certificate" {
  value = base64decode(aws_eks_cluster.primary.certificate_authority[0].data)
}

output "security_group_id" {
  description = "Created by EKS, on every node and pod"
  value       = aws_eks_cluster.primary.vpc_config[0].cluster_security_group_id
}

output "node_group_ids" {
  value = { for name, group in aws_eks_node_group.pools : name => group.id }
}
