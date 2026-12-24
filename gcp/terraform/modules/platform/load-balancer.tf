# Diagrams: GCP GKE, GCP Load Balancing (A)
# GKE builds the load balancer from your Gateway. These are the parts it takes by name.

resource "google_compute_global_address" "ingress" {
  count = var.domain == null ? 0 : 1
  name  = "${var.env}-ingress-ip"

  lifecycle {
    prevent_destroy = true # DNS points here; a new IP means downtime until DNS catches up
  }

  depends_on = [google_project_service.apis]
}

# GCP's default SSL policy still accepts TLS 1.0. Attach this one with a GCPGatewayPolicy.
resource "google_compute_ssl_policy" "env" {
  count           = var.domain == null ? 0 : 1
  name            = "${var.env}-tls12"
  profile         = "MODERN"
  min_tls_version = "TLS_1_2"

  depends_on = [google_project_service.apis]
}

# Cloud Armor. Attach it to each Service with a GCPBackendPolicy.
resource "google_compute_security_policy" "waf" {
  count = var.domain == null ? 0 : 1
  name  = "${var.env}-waf"

  dynamic "rule" {
    for_each = { sqli-v33-stable = 1000, xss-v33-stable = 1010 }
    content {
      action   = "deny(403)"
      priority = rule.value

      match {
        expr {
          expression = "evaluatePreconfiguredWaf('${rule.key}', {'sensitivity': 1})"
        }
      }
    }
  }

  rule {
    action   = "throttle"
    priority = 2000

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }

    rate_limit_options {
      conform_action = "allow"
      exceed_action  = "deny(429)"
      enforce_on_key = "IP"

      rate_limit_threshold {
        count        = 400
        interval_sec = 60
      }
    }
  }

  rule {
    action      = "allow"
    priority    = 2147483647
    description = "default"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }

  depends_on = [google_project_service.apis]
}
