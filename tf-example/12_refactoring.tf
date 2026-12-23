# On a fresh account these do nothing. They matter when state already has
# the old addresses, and can be deleted once every environment is applied.

# The node group used to be a plain root resource, now it lives in the module's for_each
moved {
  from = aws_eks_node_group.default
  to   = module.eks_cluster.aws_eks_node_group.pools["system-eu-central-1a"]
}

# Importing something that doesn't exist is an error, hence the toggle
import {
  for_each = var.import_assets_bucket ? toset([local.assets_bucket]) : toset([])
  to       = aws_s3_bucket.assets
  id       = each.key
}

# Forget the old security group but leave it running in AWS
removed {
  from = aws_security_group.legacy

  lifecycle {
    destroy = false
  }
}
