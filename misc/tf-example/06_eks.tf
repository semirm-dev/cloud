# Created by the kms/ folder, only looked up here
data "aws_kms_alias" "eks_secrets" {
  name = "alias/${local.name_prefix}-eks-secrets"
}

module "eks_cluster" {
  source = "./modules/eks_cluster"

  cluster_name        = local.name_prefix
  kubernetes_version  = var.kubernetes_version
  deletion_protection = local.is_prod
  log_retention_days  = local.is_prod ? 90 : 30

  control_plane_subnet_ids = [for subnet in aws_subnet.control_plane : subnet.id]
  kubectl_cidrs            = var.kubectl_cidrs
  kms_key_arn              = data.aws_kms_alias.eks_secrets.target_key_arn

  # Taken from the associations, not the subnets, so no node starts before its route to NAT exists.
  # A depends_on on the module would also work, but it delays every data source inside until apply.
  node_subnet_ids = { for zone in local.node_zones : zone => aws_route_table_association.private[zone].subnet_id }
  node_pools      = var.node_pools
}
