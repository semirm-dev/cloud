# On a fresh project these do nothing. They matter when state already has
# the old addresses, and can be deleted once every environment is applied.

# The pool used to be a plain root resource, now it lives in the module's for_each
moved {
  from = google_container_node_pool.default
  to   = module.gke_cluster.google_container_node_pool.pools["system"]
}

# Importing something that doesn't exist is an error, hence the toggle
import {
  for_each = var.import_assets_bucket ? toset([local.assets_bucket]) : toset([])
  to       = google_storage_bucket.assets
  id       = each.key
}

# Forget the old firewall rule but leave it running in GCP
removed {
  from = google_compute_firewall.legacy_rule

  lifecycle {
    destroy = false
  }
}
