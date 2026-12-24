terraform {
  required_version = ">= 1.11"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
  }

  backend "azurerm" {
    storage_account_name = "acmetfstate"
    container_name       = "tfstate"
    key                  = "platform/prod.tfstate"
    use_azuread_auth     = true
    use_cli              = true
  }
}

locals {
  subscriptions = jsondecode(file("${path.module}/../../subscriptions.json"))
}

provider "azurerm" {
  subscription_id     = local.subscriptions["acme-prod"]
  storage_use_azuread = true

  # The Azure services used here. New subscriptions have them switched off.
  resource_providers_to_register = [
    "Microsoft.Compute",
    "Microsoft.Consumption",
    "Microsoft.ContainerService",
    "Microsoft.DBforPostgreSQL",
    "Microsoft.Insights",
    "Microsoft.KeyVault",
    "Microsoft.ManagedIdentity",
    "Microsoft.Network",
    "Microsoft.NetworkFunction",
    "Microsoft.OperationalInsights",
    "Microsoft.ServiceNetworking",
    "Microsoft.Storage",
  ]

  features {}
}

module "platform" {
  source = "../../modules/platform"

  env                = "prod"
  name               = "acme-prod"
  region             = "northeurope"
  env_cidr           = "10.20.0.0/21"
  registry_id        = "/subscriptions/${local.subscriptions["acme-ops"]}/resourceGroups/ops/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  flow_logs_account  = "acmeprodflow"
  ha                 = true
  prod               = true
  kubernetes_version = "1.36"
  kubectl_cidrs      = ["203.0.113.0/24"]
  node_machine_type  = "Standard_D16as_v6"
  node_spot          = false
  node_min           = 3
  node_max           = 6
  max_pods_per_node  = 110
  domain             = "example.com"
  uploads_account    = "acmeproduploads"

  # Add team, cost-center, ... as your org needs.
  tags = {
    env        = "prod"
    platform   = "acme"
    managed-by = "terraform"
  }

  # From the output of org/
  admins_group = {
    name      = "admins"
    object_id = "00000000-0000-0000-0000-000000000000"
  }

  apps = {
    orders-api     = { uploads = true }
    billing-worker = {}
  }

  # A copy in a second region, for when an hour of downtime costs a lot. Doubles the database bill.
  # replica = { region = "westeurope", cidr = "10.21.0.0/24" }
}

output "platform" {
  value = module.platform
}
