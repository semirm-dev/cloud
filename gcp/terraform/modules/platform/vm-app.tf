module "vm_app" {
  count  = var.vm_app ? 1 : 0
  source = "../vm-app"

  name               = "${var.env}-vm-app"
  region             = var.region
  network            = google_compute_network.vpc.id
  subnet_cidr        = local.cidr.vms
  database_cidr      = local.cidr.psa
  bucket             = google_storage_bucket.uploads.name
  security_policy    = google_compute_security_policy.waf[0].id
  ssl_policy         = google_compute_ssl_policy.env[0].id
  certificate_map_id = google_certificate_manager_certificate_map.env[0].id
  dns_zone           = google_dns_managed_zone.env[0].name
  hostname           = "vm.${var.domain}"

  depends_on = [google_project_service.apis]
}
