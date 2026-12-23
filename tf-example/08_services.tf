resource "aws_iam_role" "services" {
  for_each = local.service_roles

  name               = each.value
  assume_role_policy = data.aws_iam_policy_document.pod_identity.json
}

data "aws_iam_policy_document" "pod_identity" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

# A pod with the Kubernetes service account app/<service> gets the role, without any keys
resource "aws_eks_pod_identity_association" "services" {
  for_each = local.service_roles

  cluster_name    = module.eks_cluster.name
  namespace       = "app"
  service_account = each.key
  role_arn        = aws_iam_role.services[each.key].arn
}

# New value on every run, never stored in state. It is only sent to AWS when signing_key_version changes.
ephemeral "random_password" "signing_key" {
  length  = 64
  special = false
}

# A deleted secret keeps its name for 30 days, name_prefix lets you rebuild before that
resource "aws_secretsmanager_secret" "signing_key" {
  name_prefix = "${local.name_prefix}-signing-key-"
}

resource "aws_secretsmanager_secret_version" "signing_key" {
  secret_id                = aws_secretsmanager_secret.signing_key.id
  secret_string_wo         = ephemeral.random_password.signing_key.result
  secret_string_wo_version = var.signing_key_version
}

# Only the APIs use the database and the signing key, the worker doesn't
data "aws_iam_policy_document" "api" {
  statement {
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.region}:${var.account_id}:dbuser:${aws_db_instance.main.resource_id}/orders_svc"]
  }

  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.signing_key.arn]
  }
}

resource "aws_iam_role_policy" "api" {
  for_each = toset(local.apis_only)

  name   = "database-and-signing-key"
  role   = aws_iam_role.services[each.key].name
  policy = data.aws_iam_policy_document.api.json
}
