# Diagrams: AWS EKS, AWS Load Balancing (A)
# The load balancer itself comes from your Ingress or Gateway, through the AWS Load Balancer
# Controller. It attaches this with the annotation alb.ingress.kubernetes.io/wafv2-acl-arn.

resource "aws_wafv2_web_acl" "env" {
  count = var.domain == null ? 0 : 1
  name  = "${var.env}-web"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  # The common set also blocks request bodies over 8 KB. Uploads need an exception.
  dynamic "rule" {
    for_each = { AWSManagedRulesCommonRuleSet = 10, AWSManagedRulesKnownBadInputsRuleSet = 20 }
    content {
      name     = rule.key
      priority = rule.value

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit"
    priority = 30

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = 2000 # requests per IP in 5 minutes
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.env}-web"
    sampled_requests_enabled   = true
  }
}
