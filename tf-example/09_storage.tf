resource "google_storage_bucket" "assets" {
  name                        = local.assets_bucket
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  labels                      = local.common_labels
}
