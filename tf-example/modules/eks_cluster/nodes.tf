locals {
  # { "app-eu-central-1a" = { pool = "app", zone = "eu-central-1a" }, ... }
  # One group per zone, so the autoscaler can add a node in the zone a pod's disk is in
  node_groups = {
    for pair in setproduct(keys(var.node_pools), keys(var.node_subnet_ids)) :
    "${pair[0]}-${pair[1]}" => { pool = pair[0], zone = pair[1] }
  }
}

data "aws_default_tags" "current" {}

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "nodes" {
  name               = "${var.cluster_name}-nodes"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

# Join the cluster and pull images, the minimum a node needs
resource "aws_iam_role_policy_attachment" "nodes" {
  for_each = toset(["AmazonEKSWorkerNodePolicy", "AmazonEC2ContainerRegistryPullOnly"])

  role       = aws_iam_role.nodes.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_launch_template" "nodes" {
  name                   = "${var.cluster_name}-nodes"
  update_default_version = true

  # One hop keeps pods away from the node's credentials, they get their own through Pod Identity
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_type = "gp3"
      volume_size = 100
      encrypted   = true
    }
  }

  # The provider's default tags don't reach what the template creates
  dynamic "tag_specifications" {
    for_each = toset(["instance", "volume"])
    content {
      resource_type = tag_specifications.value
      tags          = merge(data.aws_default_tags.current.tags, { Name = "${var.cluster_name}-node" })
    }
  }
}

resource "aws_eks_node_group" "pools" {
  for_each = local.node_groups

  cluster_name    = aws_eks_cluster.primary.name
  node_group_name = each.key
  node_role_arn   = aws_iam_role.nodes.arn
  subnet_ids      = [var.node_subnet_ids[each.value.zone]]
  version         = aws_eks_cluster.primary.version
  ami_type        = "AL2023_x86_64_STANDARD"
  instance_types  = var.node_pools[each.value.pool].instance_types
  capacity_type   = var.node_pools[each.value.pool].spot ? "SPOT" : "ON_DEMAND"

  labels = { pool = each.value.pool }

  launch_template {
    id      = aws_launch_template.nodes.id
    version = aws_launch_template.nodes.latest_version
  }

  scaling_config {
    min_size     = var.node_pools[each.value.pool].min_per_zone
    max_size     = var.node_pools[each.value.pool].max_per_zone
    desired_size = var.node_pools[each.value.pool].min_per_zone
  }

  update_config {
    max_unavailable = 1
  }

  node_repair_config {
    enabled = true
  }

  # AWS can take Spot nodes back at any time, so only pods that tolerate that run there
  dynamic "taint" {
    for_each = var.node_pools[each.value.pool].spot ? [1] : []
    content {
      key    = "spot"
      value  = "true"
      effect = "NO_SCHEDULE"
    }
  }

  lifecycle {
    ignore_changes = [scaling_config[0].desired_size] # the cluster autoscaler's job
  }

  # A node can't join without its permissions, and isn't Ready without a pod network
  depends_on = [
    aws_iam_role_policy_attachment.nodes,
    aws_eks_addon.kube_proxy,
    aws_eks_addon.vpc_cni,
  ]
}
