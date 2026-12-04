data "google_project" "current" {}

locals {
  name_prefix = "gke-${var.environment}-eu"
  is_prod     = var.environment == "prod"

  common_labels = {
    environment = var.environment
    managed_by  = "terraform"
    team        = "platform"
  }

  # Project numbers are unique, so this bucket name is too
  assets_bucket = "assets-${data.google_project.current.number}"

  # { "orders-api" = "sa-orders-api", ... }
  sa_map = { for svc in var.microservices : svc => "sa-${svc}" }

  # ["orders-api", "payments-api"]
  apis_only = [for svc in var.microservices : svc if endswith(svc, "-api")]
}
