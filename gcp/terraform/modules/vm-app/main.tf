# Diagrams: GCP VPC, GCP Security, GCP IAM (App on a VM)
# The same path as on GKE, without Kubernetes: load balancer -> backend service -> VMs -> Cloud SQL.
# Tags are only labels on the VMs. The firewall rules that name them do the checking.

terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

# Its Cloud NAT is the one of the env, which covers every subnet.
resource "google_compute_subnetwork" "vms" {
  name                     = var.name
  region                   = var.region
  network                  = var.network
  ip_cidr_range            = var.subnet_cidr
  private_ip_google_access = true
}

# ---------------------------------------------------------------- Firewall

resource "google_compute_firewall" "allow_lb" {
  name          = "${var.name}-allow-lb"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = ["130.211.0.0/22", "35.191.0.0/16"] # Google's load balancers and health checks, always these two
  target_tags   = ["app"]

  allow {
    protocol = "tcp"
    ports    = ["8080"]
  }
}

resource "google_compute_firewall" "allow_cache" {
  name        = "${var.name}-allow-cache"
  network     = var.network
  direction   = "INGRESS"
  source_tags = ["app"]
  target_tags = ["cache"]

  allow {
    protocol = "tcp"
    ports    = ["6379"]
  }
}

# SSH only through Identity-Aware Proxy, after a Google login: gcloud compute ssh <vm> --tunnel-through-iap
resource "google_compute_firewall" "allow_iap_ssh" {
  name          = "${var.name}-allow-iap-ssh"
  network       = var.network
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["app", "cache"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# Cloud SQL sits in Google's network, where our inbound rules don't apply. So limit the way out.
resource "google_compute_firewall" "allow_out" {
  for_each = {
    sql   = { ports = ["5432"], cidr = var.database_cidr }
    cache = { ports = ["6379"], cidr = var.subnet_cidr } # outbound rules can't name a tag
    https = { ports = ["443"], cidr = "0.0.0.0/0" }      # Google APIs
  }
  name               = "${var.name}-allow-out-${each.key}"
  network            = var.network
  direction          = "EGRESS"
  destination_ranges = [each.value.cidr]
  target_tags        = ["app"]

  allow {
    protocol = "tcp"
    ports    = each.value.ports
  }
}

resource "google_compute_firewall" "deny_out" {
  name               = "${var.name}-deny-out"
  network            = var.network
  direction          = "EGRESS"
  priority           = 65000 # after the rules above
  destination_ranges = ["0.0.0.0/0"]
  target_tags        = ["app"]

  deny {
    protocol = "all"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# ---------------------------------------------------------------- Identity

resource "google_service_account" "app" {
  account_id   = var.name
  display_name = var.name
}

resource "google_storage_bucket_iam_member" "app" {
  bucket = var.bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.app.email}"
}

# ---------------------------------------------------------------- Servers

resource "google_compute_region_instance_template" "app" {
  name_prefix  = "${var.name}-"
  region       = var.region
  machine_type = "e2-small"
  tags         = ["app"]

  disk {
    source_image = "debian-cloud/debian-12"
    boot         = true
  }

  network_interface {
    subnetwork = google_compute_subnetwork.vms.id
  }

  service_account {
    email  = google_service_account.app.email
    scopes = ["cloud-platform"] # the roles decide the access, not scopes
  }

  shielded_instance_config {
    enable_secure_boot = true
  }

  # A stand-in that answers on 8080. Replace it with your app.
  metadata_startup_script = <<-EOT
    mkdir -p /srv/app && echo ok > /srv/app/healthz
    systemd-run --unit=app --property=Restart=always --property=DynamicUser=yes \
      python3 -m http.server 8080 --directory /srv/app
  EOT

  metadata = {
    enable-oslogin = "TRUE"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_health_check" "app" {
  name = var.name

  http_health_check {
    port         = 8080
    request_path = "/healthz"
  }
}

resource "google_compute_region_instance_group_manager" "app" {
  name               = var.name
  region             = var.region
  base_instance_name = var.name
  target_size        = 2

  version {
    instance_template = google_compute_region_instance_template.app.id
  }

  named_port {
    name = "http"
    port = 8080
  }

  auto_healing_policies {
    health_check      = google_compute_health_check.app.id
    initial_delay_sec = 120
  }
}

# Only shows how a tag guards it. Nothing listens on 6379 until you install a cache.
resource "google_compute_instance" "cache" {
  name         = "${var.name}-cache"
  zone         = "${var.region}-b"
  machine_type = "e2-small"
  tags         = ["cache"]

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.vms.id
  }

  shielded_instance_config {
    enable_secure_boot = true
  }

  metadata = {
    enable-oslogin = "TRUE"
  }
}

# ---------------------------------------------------------------- Load balancer

resource "google_compute_backend_service" "app" {
  name                  = var.name
  load_balancing_scheme = "EXTERNAL_MANAGED"
  protocol              = "HTTP"
  port_name             = "http"
  health_checks         = [google_compute_health_check.app.id]
  security_policy       = var.security_policy

  backend {
    group = google_compute_region_instance_group_manager.app.instance_group
  }
}

resource "google_compute_url_map" "web" {
  name            = var.name
  default_service = google_compute_backend_service.app.id
}

resource "google_compute_target_https_proxy" "web" {
  name            = var.name
  url_map         = google_compute_url_map.web.id
  certificate_map = "//certificatemanager.googleapis.com/${var.certificate_map_id}"
  ssl_policy      = var.ssl_policy
}

resource "google_compute_global_address" "web" {
  name = var.name
}

resource "google_compute_global_forwarding_rule" "web" {
  name                  = var.name
  load_balancing_scheme = "EXTERNAL_MANAGED"
  target                = google_compute_target_https_proxy.web.id
  ip_address            = google_compute_global_address.web.id
  port_range            = "443"
}

resource "google_dns_record_set" "web" {
  managed_zone = var.dns_zone
  name         = "${var.hostname}."
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_global_address.web.address]
}
