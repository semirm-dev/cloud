# What lets GitHub Actions in acme/infra run Terraform for envs/dev and envs/prod, with no access keys.
# The workflows are in ../../ci. This root is applied by hand: the pipeline must not change its own access.

variable "github_infra_subject" {
  description = "Like github_subject, for the repo that holds this Terraform"
  type        = string

  validation {
    condition     = replace(var.github_infra_subject, "/@[0-9]+/", "") == "repo:acme/infra"
    error_message = "Must be repo:acme/infra, with or without @<id> after each name. See the README."
  }
}

locals {
  state_bucket = "arn:aws:s3:::acme-tfstate"
}

provider "aws" {
  alias   = "dev"
  region  = "eu-west-1"
  profile = "acme-dev"

  default_tags {
    tags = {
      env        = "dev"
      platform   = "acme"
      managed-by = "terraform"
    }
  }
}

provider "aws" {
  alias   = "prod"
  region  = "eu-west-1"
  profile = "acme-prod"

  default_tags {
    tags = {
      env        = "prod"
      platform   = "acme"
      managed-by = "terraform"
    }
  }
}

module "terraform_dev" {
  source    = "../modules/terraform-ci"
  providers = { aws = aws.dev }

  github_subject     = var.github_infra_subject
  github_environment = "dev"
  state_arn          = "${local.state_bucket}/platform/dev.tfstate"
}

module "terraform_prod" {
  source    = "../modules/terraform-ci"
  providers = { aws = aws.prod }

  github_subject     = var.github_infra_subject
  github_environment = "production"
  state_arn          = "${local.state_bucket}/platform/prod.tfstate"
}

locals {
  terraform_roles = {
    dev  = module.terraform_dev.role_arns
    prod = module.terraform_prod.role_arns
  }
}

# The state is in acme-ops, the roles are not. Each reaches its own env's state and no other.
data "aws_iam_policy_document" "state" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket]
    principals {
      type        = "AWS"
      identifiers = flatten([for roles in local.terraform_roles : values(roles)])
    }
  }

  dynamic "statement" {
    for_each = local.terraform_roles
    content {
      actions   = ["s3:GetObject"]
      resources = ["${local.state_bucket}/platform/${statement.key}.tfstate"]
      principals {
        type        = "AWS"
        identifiers = values(statement.value)
      }
    }
  }

  dynamic "statement" {
    for_each = local.terraform_roles
    content {
      actions = ["s3:GetObject", "s3:PutObject"]
      resources = [
        "${local.state_bucket}/platform/${statement.key}.tfstate",
        "${local.state_bucket}/platform/${statement.key}.tfstate.tflock",
      ]
      principals {
        type        = "AWS"
        identifiers = [statement.value.apply]
      }
    }
  }

  dynamic "statement" {
    for_each = local.terraform_roles
    content {
      actions   = ["s3:DeleteObject"]
      resources = ["${local.state_bucket}/platform/${statement.key}.tfstate.tflock"]
      principals {
        type        = "AWS"
        identifiers = [statement.value.apply]
      }
    }
  }
}

# A bucket has one policy, and this replaces it: if yours already has one, add its statements above.
resource "aws_s3_bucket_policy" "state" {
  bucket = "acme-tfstate"
  policy = data.aws_iam_policy_document.state.json
}

output "terraform_roles" {
  value = local.terraform_roles
}
