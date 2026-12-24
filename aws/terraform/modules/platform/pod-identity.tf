# Diagram: AWS IAM (Pod in EKS)
# Pod Identity: a pod running as the named service account gets the role, without keys.
locals {
  pod_roles = merge({
    ebs-csi            = null # these two are associated by their add-ons
    vpc-cni            = null
    cluster-autoscaler = { namespace = "kube-system", service_account = "cluster-autoscaler" }
    lbc                = { namespace = "kube-system", service_account = "aws-load-balancer-controller" }
    external-secrets   = { namespace = "external-secrets", service_account = "external-secrets" }
    },
    var.domain == null ? {} : {
      external-dns = { namespace = "external-dns", service_account = "external-dns" }
      cert-manager = { namespace = "cert-manager", service_account = "cert-manager" }
    },
    var.cnpg_backups ? { pg-backup = { namespace = "db", service_account = "pg" } } : {},
  )
}

data "aws_iam_policy_document" "pod_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "pod" {
  for_each           = local.pod_roles
  name               = "${local.cluster}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.pod_assume.json
}

resource "aws_eks_pod_identity_association" "pod" {
  for_each        = { for k, v in local.pod_roles : k => v if v != null }
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = each.value.namespace
  service_account = each.value.service_account
  role_arn        = aws_iam_role.pod[each.key].arn
}

resource "aws_iam_role_policy_attachment" "vpc_cni" {
  role       = aws_iam_role.pod["vpc-cni"].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.pod["ebs-csi"].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEBSCSIDriverPolicyV2"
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
  statement {
    actions   = ["autoscaling:SetDesiredCapacity", "autoscaling:TerminateInstanceInAutoScalingGroup"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/k8s.io/cluster-autoscaler/${local.cluster}"
      values   = ["owned"] # EKS tags its node groups' scaling groups with this
    }
  }
}

resource "aws_iam_role_policy" "cluster_autoscaler" {
  name   = "cluster-autoscaler"
  role   = aws_iam_role.pod["cluster-autoscaler"].name
  policy = data.aws_iam_policy_document.cluster_autoscaler.json
}

# The controller's own policy for v3.7.1, from its repo (docs/install/iam_policy.json). Take the
# new one when you upgrade it.
resource "aws_iam_policy" "lbc" {
  name   = "${local.cluster}-lbc"
  policy = file("${path.module}/lbc-policy.json")
}

resource "aws_iam_role_policy_attachment" "lbc" {
  role       = aws_iam_role.pod["lbc"].name
  policy_arn = aws_iam_policy.lbc.arn
}

# Reads this env's secrets, and no others.
resource "aws_iam_role_policy" "external_secrets" {
  name = "read-secrets"
  role = aws_iam_role.pod["external-secrets"].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource = "arn:aws:secretsmanager:${var.region}:${aws_vpc.vpc.owner_id}:secret:${var.env}/*"
    }]
  })
}

# ExternalDNS writes the A records, cert-manager the temporary TXT ones. Only in this env's zone.
data "aws_iam_policy_document" "dns" {
  count = var.domain == null ? 0 : 1
  statement {
    actions   = ["route53:ChangeResourceRecordSets", "route53:ListResourceRecordSets"]
    resources = [aws_route53_zone.env[0].arn]
  }
  statement {
    actions   = ["route53:GetChange"]
    resources = ["arn:aws:route53:::change/*"]
  }
  # These can't be limited to one zone
  statement {
    actions   = ["route53:ListHostedZones", "route53:ListHostedZonesByName", "route53:ListTagsForResources"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "dns" {
  for_each = var.domain == null ? toset([]) : toset(["external-dns", "cert-manager"])
  name     = "dns-records"
  role     = aws_iam_role.pod[each.key].name
  policy   = data.aws_iam_policy_document.dns[0].json
}
