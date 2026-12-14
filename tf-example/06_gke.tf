# Created by the kms/ folder, only looked up here
data "google_kms_crypto_key" "gke_secrets" {
  name     = "gke-secrets"
  key_ring = "projects/${var.project_id}/locations/${var.region}/keyRings/${local.name_prefix}"
}

# GKE's own service agent encrypts and decrypts Secrets with the key
resource "google_kms_crypto_key_iam_member" "gke_secrets" {
  crypto_key_id = data.google_kms_crypto_key.gke_secrets.id
  role          = "roles/cloudkms.cryptoKeyEncrypterDecrypter"
  member        = "serviceAccount:service-${data.google_project.current.number}@container-engine-robot.iam.gserviceaccount.com"

  depends_on = [google_project_service.apis] # enabling container.googleapis.com creates this agent
}

module "gke_cluster" {
  source = "./modules/gke_cluster"

  project_id   = var.project_id
  cluster_name = local.name_prefix

  # Prod is regional (3 zones), everything else is one cheap zone
  location            = local.is_prod ? var.region : "${var.region}-b"
  release_channel     = local.is_prod ? "STABLE" : "REGULAR"
  deletion_protection = local.is_prod

  # Prod upgrades on quiet weekends, dev on weekdays, when people are around to notice breakage
  maintenance_recurrence = local.is_prod ? "FREQ=WEEKLY;BYDAY=SA,SU" : "FREQ=WEEKLY;BYDAY=TU,WE"

  network_id = google_compute_network.vpc.id
  subnet_id  = google_compute_subnetwork.gke.id
  kms_key_id = data.google_kms_crypto_key.gke_secrets.id
  node_tag   = local.node_tag
  node_pools = var.node_pools

  # Private nodes can't pull public images until NAT is up, and GKE can't encrypt without the key grant
  depends_on = [google_compute_router_nat.nat, google_kms_crypto_key_iam_member.gke_secrets]
}
