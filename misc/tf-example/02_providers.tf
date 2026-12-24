provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id] # stops you from applying dev.tfvars while logged in to prod

  # Set on every resource that takes tags, so billing and the console can filter by them
  default_tags {
    tags = local.tags
  }
}

# Used by the database backup copies in 07_database.tf
provider "aws" {
  alias               = "dr"
  region              = var.dr_region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = local.tags
  }
}
