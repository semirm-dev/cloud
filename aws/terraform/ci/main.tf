# Diagrams: AWS CICD, AWS IAM (GitHub Actions)
# The image registry in acme-ops, and what lets GitHub Actions push to it with no access keys.
# Apply once. Its own root, so images and CI access stay when an env is destroyed.

terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "acme-tfstate"
    key          = "ci.tfstate"
    region       = "eu-west-1"
    profile      = "acme-ops"
    use_lockfile = true # one apply at a time; S3 has no locking without this
  }
}

provider "aws" {
  region  = "eu-west-1"
  profile = "acme-ops"

  default_tags {
    tags = {
      platform   = "acme"
      managed-by = "terraform"
    }
  }
}

# How GitHub names the repo in its tokens. Repos created, renamed or transferred after 15 July 2026
# have IDs in it (repo:owner@123/name@456), so look it up, see the README.
variable "github_subject" {
  type = string

  validation {
    condition     = replace(var.github_subject, "/@[0-9]+/", "") == "repo:acme/shop"
    error_message = "Must be repo:acme/shop, with or without @<id> after each name. See the README."
  }
}

variable "env_account_ids" {
  description = "Accounts whose nodes may pull the images, from the output of org/."
  type        = list(string)
}

locals {
  images = toset(["shop"]) # ECR has one repository per image
}

# ---------------------------------------------------------------- Registry

# Tags can't be moved, so nobody can swap an image that was already tested.
resource "aws_ecr_repository" "app" {
  for_each             = local.images
  name                 = "apps/${each.key}"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  lifecycle {
    prevent_destroy = true
  }
}

# The other half of cross-account access. The node roles already allow pulling on their side.
resource "aws_ecr_repository_policy" "pull" {
  for_each   = local.images
  repository = aws_ecr_repository.app[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "EnvAccountsPull"
      Effect    = "Allow"
      Principal = { AWS = [for id in var.env_account_ids : "arn:aws:iam::${id}:root"] }
      Action    = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    }]
  })
}

# ---------------------------------------------------------------- GitHub Actions

# An account has one provider per URL: if acme-ops already has it, import it instead 
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# Only app.yaml on main of this one repo can assume the role. Pull requests, forks and every
# other workflow, in this repo too, are rejected here.
data "aws_iam_policy_document" "ci_trust" {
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
      values   = ["${var.github_subject}:ref:refs/heads/main"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:job_workflow_ref"
      values   = ["acme/shop/.github/workflows/app.yaml@refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "ci" {
  name                 = "github-ci"
  assume_role_policy   = data.aws_iam_policy_document.ci_trust.json
  max_session_duration = 3600
}

# Push to these repositories, nothing else in the account
resource "aws_iam_role_policy" "ci" {
  name = "push-apps"
  role = aws_iam_role.ci.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:CompleteLayerUpload",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:PutImage",
          "ecr:UploadLayerPart",
        ]
        Resource = [for repo in aws_ecr_repository.app : repo.arn]
      },
    ]
  })
}

output "ci_role_arn" {
  value = aws_iam_role.ci.arn
}

output "repositories" {
  value = { for name, repo in aws_ecr_repository.app : name => repo.repository_url }
}
