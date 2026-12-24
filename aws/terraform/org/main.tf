# Diagram: AWS Accounts (A), AWS IAM (A person)
# The organization: one account per env, limits nobody can undo, and people in groups. Apply once from
# the management account, and run nothing else there. Turn on IAM Identity Center and create the
# groups developers and admins (with MFA) in the console first, Terraform can't switch it on.

terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # The ops account doesn't exist before this root is applied, so its state stays in a bucket of the
  # management account.
  backend "s3" {
    bucket       = "acme-org-tfstate"
    key          = "org.tfstate"
    region       = "eu-west-1"
    profile      = "acme-management"
    use_lockfile = true
  }
}

provider "aws" {
  region  = "eu-west-1"
  profile = "acme-management"

  default_tags {
    tags = {
      platform   = "acme"
      managed-by = "terraform"
    }
  }
}

locals {
  regions = ["eu-west-1", "eu-central-1", "us-east-1"] # us-east-1 is where the global services live

  # Every account needs an email address AWS hasn't seen before.
  accounts = {
    acme-ops  = { email = "aws+ops@example.com", ou = "ops" }
    acme-dev  = { email = "aws+dev@example.com", ou = "test" }
    acme-prod = { email = "aws+prod@example.com", ou = "prod" }
  }

  # Everyone on dev, a few on prod.
  access = {
    dev-developers = { account = "acme-dev", group = "developers", role = "admin" }
    prod-read      = { account = "acme-prod", group = "developers", role = "read-only" }
    prod-admins    = { account = "acme-prod", group = "admins", role = "admin" }
    ops-admins     = { account = "acme-ops", group = "admins", role = "admin" }
  }

  permission_sets = {
    admin     = "arn:aws:iam::aws:policy/AdministratorAccess"
    read-only = "arn:aws:iam::aws:policy/job-function/ViewOnlyAccess"
  }
}

# Already have an organization? Import it: terraform import aws_organizations_organization.org <o-...>
resource "aws_organizations_organization" "org" {
  feature_set                   = "ALL"
  enabled_policy_types          = ["SERVICE_CONTROL_POLICY"]
  aws_service_access_principals = ["cloudtrail.amazonaws.com", "sso.amazonaws.com"]

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_organizations_organizational_unit" "ou" {
  for_each  = toset([for account in local.accounts : account.ou])
  name      = each.key
  parent_id = aws_organizations_organization.org.roots[0].id
}

resource "aws_organizations_account" "account" {
  for_each  = local.accounts
  name      = each.key
  email     = each.value.email
  parent_id = aws_organizations_organizational_unit.ou[each.value.ou].id

  lifecycle {
    prevent_destroy = true
  }
}

# ---------------------------------------------------------------- What nobody may do, admins included

resource "aws_organizations_policy" "guardrails" {
  name = "guardrails"
  type = "SERVICE_CONTROL_POLICY"
  content = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "OnlyOurRegions"
        Effect   = "Deny"
        Resource = "*"
        # Global services, which don't run in one of our regions
        NotAction = [
          "account:*", "acm:*", "budgets:*", "ce:*", "cloudfront:*", "globalaccelerator:*", "health:*", "iam:*",
          "kms:*", "organizations:*", "route53:*", "route53domains:*", "s3:GetAccountPublic*", "s3:ListAllMyBuckets",
          "s3:PutAccountPublic*", "shield:*", "sts:*", "support:*", "trustedadvisor:*", "waf:*", "wafv2:*",
        ]
        Condition = { StringNotEquals = { "aws:RequestedRegion" = local.regions } }
      },
      {
        Sid      = "KeepTheLogsAndStay"
        Effect   = "Deny"
        Resource = "*"
        Action   = ["cloudtrail:DeleteTrail", "cloudtrail:StopLogging", "organizations:LeaveOrganization"]
      },
    ]
  })
}

resource "aws_organizations_policy_attachment" "guardrails" {
  for_each  = aws_organizations_organizational_unit.ou
  policy_id = aws_organizations_policy.guardrails.id
  target_id = each.value.id
}

# ---------------------------------------------------------------- People

data "aws_ssoadmin_instances" "sso" {}

locals {
  sso_arn        = tolist(data.aws_ssoadmin_instances.sso.arns)[0]
  identity_store = tolist(data.aws_ssoadmin_instances.sso.identity_store_ids)[0]
}

data "aws_identitystore_group" "group" {
  for_each          = toset([for a in local.access : a.group])
  identity_store_id = local.identity_store

  alternate_identifier {
    unique_attribute {
      attribute_path  = "DisplayName"
      attribute_value = each.key
    }
  }
}

resource "aws_ssoadmin_permission_set" "set" {
  for_each         = local.permission_sets
  name             = each.key
  instance_arn     = local.sso_arn
  session_duration = "PT4H"
}

resource "aws_ssoadmin_managed_policy_attachment" "set" {
  for_each           = local.permission_sets
  instance_arn       = local.sso_arn
  permission_set_arn = aws_ssoadmin_permission_set.set[each.key].arn
  managed_policy_arn = each.value
}

resource "aws_ssoadmin_account_assignment" "access" {
  for_each           = local.access
  instance_arn       = local.sso_arn
  permission_set_arn = aws_ssoadmin_permission_set.set[each.value.role].arn
  principal_type     = "GROUP"
  principal_id       = data.aws_identitystore_group.group[each.value.group].group_id
  target_type        = "AWS_ACCOUNT"
  target_id          = aws_organizations_account.account[each.value.account].id

  depends_on = [aws_ssoadmin_managed_policy_attachment.set]
}

# ---------------------------------------------------------------- Who did what, in every account

data "aws_caller_identity" "management" {}

locals {
  trail_arn = "arn:aws:cloudtrail:eu-west-1:${data.aws_caller_identity.management.account_id}:trail/acme-org"
}

resource "aws_s3_bucket" "trail" {
  bucket = "acme-org-cloudtrail"
}

resource "aws_s3_bucket_public_access_block" "trail" {
  bucket                  = aws_s3_bucket.trail.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "trail" {
  bucket = aws_s3_bucket.trail.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.trail.arn
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource = [
          "${aws_s3_bucket.trail.arn}/AWSLogs/${data.aws_caller_identity.management.account_id}/*",
          "${aws_s3_bucket.trail.arn}/AWSLogs/${aws_organizations_organization.org.id}/*",
        ]
        Condition = { StringEquals = {
          "aws:SourceArn" = local.trail_arn
          "s3:x-amz-acl"  = "bucket-owner-full-control"
        } }
      },
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.trail]
}

resource "aws_cloudtrail" "org" {
  name                       = "acme-org"
  s3_bucket_name             = aws_s3_bucket.trail.id
  is_organization_trail      = true
  is_multi_region_trail      = true
  enable_log_file_validation = true

  depends_on = [aws_s3_bucket_policy.trail]
}

output "account_ids" {
  value = { for name, account in aws_organizations_account.account : name => account.id }
}
