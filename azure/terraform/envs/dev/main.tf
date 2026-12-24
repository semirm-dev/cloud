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
    key                  = "platform/dev.tfstate"
    use_azuread_auth     = true
    use_cli              = true
  }
}

locals {
  subscriptions = jsondecode(file("${path.module}/../../subscriptions.json"))
}

provider "azurerm" {
  subscription_id     = local.subscriptions["acme-dev"]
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

  env                = "dev"
  name               = "acme-dev"
  region             = "northeurope"
  env_cidr           = "10.10.0.0/21"
  registry_id        = "/subscriptions/${local.subscriptions["acme-ops"]}/resourceGroups/ops/providers/Microsoft.ContainerRegistry/registries/acmeimages"
  flow_logs_account  = "acmedevflow"
  ha                 = false
  prod               = false
  kubernetes_version = "1.36"
  kubectl_cidrs      = ["203.0.113.0/24"]
  node_machine_type  = "Standard_D4as_v5"
  node_spot          = false
  node_min           = 2
  node_max           = 4
  max_pods_per_node  = 110
  domain             = "dev.example.com"
  uploads_account    = "acmedevuploads"

  # Add team, cost-center, ... as your org needs.
  tags = {
    env        = "dev"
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
}

output "platform" {
  value = module.platform
}
