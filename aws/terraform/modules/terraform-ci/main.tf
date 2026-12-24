# What lets GitHub Actions run Terraform in one env's account: a role that can only read, for plans,
# and one that can change things, for a job in the env's GitHub environment.

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "github_subject" {
  description = "How GitHub names the infra repo in its tokens, like repo:acme/infra"
  type        = string
}

variable "github_environment" {
  type = string
}

variable "state_arn" {
  description = "The env's state file, the only object the plan role may read"
  type        = string
}

locals {
  trust = {
    plan  = ["${var.github_subject}:pull_request", "${var.github_subject}:ref:refs/heads/main"]
    apply = ["${var.github_subject}:environment:${var.github_environment}"]
  }
}

# An account has one provider per URL: if it already has it, import it instead
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "trust" {
  for_each = local.trust

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }

    # Not on plan: a pull request runs its own copy of the workflow anyway
    dynamic "condition" {
      for_each = each.key == "apply" ? [1] : []
      content {
        test     = "StringEquals"
        variable = "token.actions.githubusercontent.com:job_workflow_ref"
        values   = ["acme/infra/.github/workflows/terraform-env.yaml@refs/heads/main"]
      }
    }
  }
}

resource "aws_iam_role" "ci" {
  for_each             = local.trust
  name                 = "terraform-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = each.key == "apply" ? 7200 : 3600
}

# Plan: read settings, but not data. A pull request can run its own code with this role.
resource "aws_iam_role_policy_attachment" "plan" {
  role       = aws_iam_role.ci["plan"].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "no_data" {
  statement {
    effect        = "Deny"
    actions       = ["s3:GetObject*"]
    not_resources = [var.state_arn]
  }

  statement {
    effect        = "Deny"
    actions       = ["ssm:GetParameter*"]
    not_resources = ["arn:aws:ssm:*::parameter/aws/service/*"] # AWS's own public ones, like AMI IDs
  }

  statement {
    effect = "Deny"
    actions = [
      "athena:GetQueryResults",
      "dynamodb:BatchGetItem",
      "dynamodb:GetItem",
      "dynamodb:GetRecords",
      "dynamodb:Query",
      "dynamodb:Scan",
      "kinesis:GetRecords",
      "logs:FilterLogEvents",
      "logs:GetLogEvents",
      "logs:GetQueryResults",
      "secretsmanager:BatchGetSecretValue",
      "secretsmanager:GetSecretValue",
      "sqs:ReceiveMessage",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "no-data"
  role   = aws_iam_role.ci["plan"].id
  policy = data.aws_iam_policy_document.no_data.json
}

# Apply: admin, because modules/platform creates IAM roles, and whoever can do that can get the rest.
# What guards it is the trust above and the reviewers on the GitHub environment.
resource "aws_iam_role_policy_attachment" "apply" {
  role       = aws_iam_role.ci["apply"].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

output "role_arns" {
  value = { for name, role in aws_iam_role.ci : name => role.arn }
}
