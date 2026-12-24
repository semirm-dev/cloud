# Diagram: GCP DNS and TLS

resource "google_dns_managed_zone" "env" {
  count    = var.domain == null ? 0 : 1
  name     = "${var.env}-zone"
  dns_name = "${var.domain}."

  depends_on = [google_project_service.apis]
}

# Hands a subdomain to another env's zone, like dev.example.com from the prod zone.
resource "google_dns_record_set" "delegation" {
  for_each     = var.domain == null ? {} : var.delegations
  managed_zone = google_dns_managed_zone.env[0].name
  name         = "${each.key}."
  type         = "NS"
  ttl          = 300
  rrdatas      = each.value
}

resource "google_certificate_manager_dns_authorization" "env" {
  count  = var.domain == null ? 0 : 1
  name   = "${var.env}-dnsauth"
  domain = var.domain

  depends_on = [google_project_service.apis]
}

# The proof that the domain is yours. Must stay: Google looks for it again at every renewal.
resource "google_dns_record_set" "cert_proof" {
  count        = var.domain == null ? 0 : 1
  managed_zone = google_dns_managed_zone.env[0].name
  name         = google_certificate_manager_dns_authorization.env[0].dns_resource_record[0].name
  type         = google_certificate_manager_dns_authorization.env[0].dns_resource_record[0].type
  ttl          = 300
  rrdatas      = [google_certificate_manager_dns_authorization.env[0].dns_resource_record[0].data]
}

# Stays pending until the domain points at the zone above.
resource "google_certificate_manager_certificate" "env" {
  count = var.domain == null ? 0 : 1
  name  = "${var.env}-cert"

  managed {
    domains            = [var.domain, "*.${var.domain}"]
    dns_authorizations = [google_certificate_manager_dns_authorization.env[0].id]
  }
}

# The Gateway names this map in its annotation networking.gke.io/certmap.
resource "google_certificate_manager_certificate_map" "env" {
  count = var.domain == null ? 0 : 1
  name  = "${var.env}-certmap"

  depends_on = [google_project_service.apis]
}

resource "google_certificate_manager_certificate_map_entry" "env" {
  for_each     = var.domain == null ? {} : { apex = var.domain, wildcard = "*.${var.domain}" }
  name         = "${var.env}-${each.key}"
  map          = google_certificate_manager_certificate_map.env[0].name
  hostname     = each.value
  certificates = [google_certificate_manager_certificate.env[0].id]
}
