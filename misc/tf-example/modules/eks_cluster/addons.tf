# The default version for the cluster's Kubernetes version, so add-ons follow cluster upgrades
data "aws_eks_addon_version" "default" {
  for_each = toset(["eks-pod-identity-agent", "kube-proxy", "vpc-cni", "coredns", "aws-ebs-csi-driver"])

  addon_name         = each.key
  kubernetes_version = var.kubernetes_version
}

# ---- Before the nodes

resource "aws_eks_addon" "pod_identity" {
  cluster_name                = aws_eks_cluster.primary.name
  addon_name                  = "eks-pod-identity-agent"
  addon_version               = data.aws_eks_addon_version.default["eks-pod-identity-agent"].version
  resolve_conflicts_on_update = "OVERWRITE"
}

resource "aws_eks_addon" "kube_proxy" {
  cluster_name                = aws_eks_cluster.primary.name
  addon_name                  = "kube-proxy"
  addon_version               = data.aws_eks_addon_version.default["kube-proxy"].version
  resolve_conflicts_on_update = "OVERWRITE"
}

resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.primary.name
  addon_name                  = "vpc-cni"
  addon_version               = data.aws_eks_addon_version.default["vpc-cni"].version
  resolve_conflicts_on_update = "OVERWRITE"

  configuration_values = jsonencode({
    enableNetworkPolicy = "true"
    env                 = { ENABLE_PREFIX_DELEGATION = "true" } # pod IPs in blocks of 16: more pods per node
  })

  # Its own role, so the nodes themselves can't change network interfaces
  pod_identity_association {
    role_arn        = aws_iam_role.addons["vpc-cni"].arn
    service_account = "aws-node"
  }

  depends_on = [aws_eks_addon.pod_identity, aws_iam_role_policy_attachment.addons]
}

# ---- After the nodes, these need somewhere to run

resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.primary.name
  addon_name                  = "coredns"
  addon_version               = data.aws_eks_addon_version.default["coredns"].version
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.pools]
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.primary.name
  addon_name                  = "aws-ebs-csi-driver"
  addon_version               = data.aws_eks_addon_version.default["aws-ebs-csi-driver"].version
  resolve_conflicts_on_update = "OVERWRITE"

  pod_identity_association {
    role_arn        = aws_iam_role.addons["ebs-csi"].arn
    service_account = "ebs-csi-controller-sa"
  }

  depends_on = [aws_eks_node_group.pools, aws_iam_role_policy_attachment.addons]
}

# ---- Roles, through Pod Identity

data "aws_iam_policy_document" "pod_identity" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "addons" {
  for_each = toset(["vpc-cni", "ebs-csi", "cluster-autoscaler"])

  name               = "${var.cluster_name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod_identity.json
}

resource "aws_iam_role_policy_attachment" "addons" {
  for_each = {
    vpc-cni = "AmazonEKS_CNI_Policy"
    ebs-csi = "AmazonEBSCSIDriverPolicyV2"
  }

  role       = aws_iam_role.addons[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

# The autoscaler itself isn't an add-on. Install its Helm chart, this is the role it gets.
resource "aws_eks_pod_identity_association" "cluster_autoscaler" {
  cluster_name    = aws_eks_cluster.primary.name
  namespace       = "kube-system"
  service_account = "cluster-autoscaler"
  role_arn        = aws_iam_role.addons["cluster-autoscaler"].arn
}

data "aws_iam_policy_document" "cluster_autoscaler" {
  statement {
    actions = [
      "autoscaling:DescribeAutoScalingGroups",
      "autoscaling:DescribeAutoScalingInstances",
      "autoscaling:DescribeLaunchConfigurations",
      "autoscaling:DescribeScalingActivities",
      "ec2:DescribeImages",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeLaunchTemplateVersions",
      "ec2:GetInstanceTypesFromInstanceRequirements",
      "eks:DescribeNodegroup",
    ]
    resources = ["*"]
  }

  # Changes only to this cluster's node groups, EKS sets the tag on them
  statement {
    actions   = ["autoscaling:SetDesiredCapacity", "autoscaling:TerminateInstanceInAutoScalingGroup"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/k8s.io/cluster-autoscaler/${var.cluster_name}"
      values   = ["owned"]
    }
  }
}

resource "aws_iam_role_policy" "cluster_autoscaler" {
  name   = "cluster-autoscaler"
  role   = aws_iam_role.addons["cluster-autoscaler"].name
  policy = data.aws_iam_policy_document.cluster_autoscaler.json
}
