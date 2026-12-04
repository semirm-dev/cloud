module "gke_cluster" {
  source = "./modules/gke_cluster"

  project_id   = var.project_id
  cluster_name = local.name_prefix

  # Prod is regional (3 zones), everything else is one cheap zone
  location            = local.is_prod ? var.region : "${var.region}-b"
  release_channel     = local.is_prod ? "REGULAR" : "RAPID"
  deletion_protection = local.is_prod

  network_id = google_compute_network.vpc.id
  subnet_id  = google_compute_subnetwork.gke.id
  admin_cidr = var.admin_cidr
  node_pools = var.node_pools
  labels     = local.common_labels

  # Private nodes can't pull public images until NAT is up
  depends_on = [google_compute_router_nat.nat]
}
