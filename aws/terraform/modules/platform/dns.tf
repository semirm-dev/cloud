# Diagram: AWS DNS and TLS

resource "aws_route53_zone" "env" {
  count = var.domain == null ? 0 : 1
  name  = var.domain
}

# Hands a subdomain to another env's zone, like dev.example.com from the prod zone.
resource "aws_route53_record" "delegation" {
  for_each = var.domain == null ? {} : var.delegations
  zone_id  = aws_route53_zone.env[0].zone_id
  name     = each.key
  type     = "NS"
  ttl      = 300
  records  = each.value
}

# The load balancer controller finds it by hostname. Stays pending until the domain points at the
# zone above, so nothing here waits for it.
resource "aws_acm_certificate" "env" {
  count                     = var.domain == null ? 0 : 1
  domain_name               = var.domain
  subject_alternative_names = ["*.${var.domain}"]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # The domain and its wildcard share one proof
  cert_proof = one(flatten([for cert in aws_acm_certificate.env : [
    for o in cert.domain_validation_options : o if o.domain_name == var.domain
  ]]))
}

# Must stay: ACM looks for it again at every renewal.
resource "aws_route53_record" "cert_proof" {
  count   = var.domain == null ? 0 : 1
  zone_id = aws_route53_zone.env[0].zone_id
  name    = local.cert_proof.resource_record_name
  type    = local.cert_proof.resource_record_type
  records = [local.cert_proof.resource_record_value]
  ttl     = 300
}
