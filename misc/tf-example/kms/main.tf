# The keys that encrypt the cluster's Kubernetes data (all of it, not only Secrets) and the
# copied database backups. Apply this once per environment, before the main folder. Never
# destroy a key that's in use: the cluster stops working and the backups are unreadable.
# Keeping them here lets the main folder be destroyed and rebuilt.

terraform {
  required_version = "~> 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # terraform init -backend-config="bucket=<your-state-bucket>"
  backend "s3" {
    key          = "kms.tfstate"
    region       = "eu-central-1"
    use_lockfile = true
  }
}

variable "account_id" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type    = string
  default = "eu-central-1"
}

variable "dr_region" {
  type    = string
  default = "eu-west-1"
}

locals {
  name_prefix = "${var.environment}-platform" # same as in 04_locals.tf, which looks the keys up by name

  tags = {
    env        = var.environment
    platform   = "eks"
    managed-by = "terraform"
  }
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = local.tags
  }
}

provider "aws" {
  alias               = "dr"
  region              = var.dr_region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = local.tags
  }
}

resource "aws_kms_key" "eks_secrets" {
  description         = "Kubernetes Secrets of ${local.name_prefix}"
  enable_key_rotation = true # a new key version every year, old data stays readable

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "eks_secrets" {
  name          = "alias/${local.name_prefix}-eks-secrets"
  target_key_id = aws_kms_key.eks_secrets.id
}

# Only prod copies its database backups to the second region
resource "aws_kms_key" "db_backups" {
  count    = var.environment == "prod" ? 1 : 0
  provider = aws.dr

  description         = "Copied database backups of ${local.name_prefix}"
  enable_key_rotation = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "db_backups" {
  count    = var.environment == "prod" ? 1 : 0
  provider = aws.dr

  name          = "alias/${local.name_prefix}-db-backups"
  target_key_id = aws_kms_key.db_backups[0].id
}

output "eks_secrets_key" {
  value = aws_kms_key.eks_secrets.arn
}
