# Diagrams: Azure VNet, Azure Security

locals {
  env_bits = tonumber(split("/", var.env_cidr)[1])

  # Fixed sizes from the start of env_cidr, a /16 to /21. Subnets span all zones.
  slash_24 = [for i in range(8) : cidrsubnet(var.env_cidr, 24 - local.env_bits, i)]
  cidr = {
    nodes      = cidrsubnet(var.env_cidr, 23 - local.env_bits, 0) # x.x.0.0/23
    gateway    = local.slash_24[2]                                # the load balancer takes exactly a /24
    database   = local.slash_24[3]
    endpoints  = local.slash_24[4]
    vpn        = local.slash_24[5]
    vm_gateway = local.slash_24[6]
    vms        = local.slash_24[7]
  }
}

resource "azurerm_resource_group" "network" {
  name     = "${var.env}-network"
  location = var.region
  tags     = var.tags
}

resource "azurerm_virtual_network" "vnet" {
  name                = "${var.env}-vnet"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [var.env_cidr]
  tags                = var.tags
}

# Nodes only: pods have their own overlay range. No public IPs; they go out through NAT.
resource "azurerm_subnet" "nodes" {
  name                            = "nodes"
  resource_group_name             = azurerm_resource_group.network.name
  virtual_network_name            = azurerm_virtual_network.vnet.name
  address_prefixes                = [local.cidr.nodes]
  default_outbound_access_enabled = false

  # Free, and keeps storage traffic (backups) off the NAT gateway, which bills per GB.
  service_endpoint {
    service = "Microsoft.Storage"
  }
}

# Application Gateway for Containers, nothing else.
resource "azurerm_subnet" "gateway" {
  name                 = "gateway"
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [local.cidr.gateway]

  delegation {
    name = "gateway"

    service_delegation {
      name    = "Microsoft.ServiceNetworking/trafficControllers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# The Postgres server, nothing else.
resource "azurerm_subnet" "database" {
  name                 = "database"
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [local.cidr.database]

  service_endpoint {
    service = "Microsoft.Storage" # where the server writes its backups
  }

  delegation {
    name = "database"

    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

# Without rules, anything in the network, or later peered with it, can reach the database.
resource "azurerm_network_security_group" "database" {
  name                = "${var.env}-database"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags

  security_rule {
    name                       = "apps"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefixes    = concat([local.cidr.nodes], var.vm_app == null ? [] : [local.cidr.vms]) # pods too: they leave the node with its IP
    source_port_range          = "*"
    destination_address_prefix = local.cidr.database
    destination_port_range     = "5432"
  }

  security_rule {
    name                       = "standby"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_address_prefix      = local.cidr.database
    source_port_range          = "*"
    destination_address_prefix = local.cidr.database
    destination_port_range     = "*"
  }

  dynamic "security_rule" {
    for_each = var.replica == null ? [] : [var.replica.cidr]
    content {
      name                       = "replica"
      priority                   = 120
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_address_prefix      = security_rule.value
      source_port_range          = "*"
      destination_address_prefix = local.cidr.database
      destination_port_range     = "5432"
    }
  }

  security_rule {
    name                       = "nothing-else"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "VirtualNetwork"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "database" {
  subnet_id                 = azurerm_subnet.database.id
  network_security_group_id = azurerm_network_security_group.database.id
}

# ---------------------------------------------------------------- NAT

resource "azurerm_public_ip" "nat" {
  name                = "${var.env}-nat"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "StandardV2"
  tags                = var.tags

  lifecycle {
    prevent_destroy = true # partners allowlist this; a new IP breaks their firewall rules
  }
}

# StandardV2 runs in all zones, so one is enough with HA too.
resource "azurerm_nat_gateway" "nat" {
  name                = "${var.env}-nat"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  sku_name            = "StandardV2"
  tags                = var.tags
}

resource "azurerm_nat_gateway_public_ip_association" "nat" {
  nat_gateway_id       = azurerm_nat_gateway.nat.id
  public_ip_address_id = azurerm_public_ip.nat.id
}

resource "azurerm_subnet_nat_gateway_association" "nodes" {
  subnet_id      = azurerm_subnet.nodes.id
  nat_gateway_id = azurerm_nat_gateway.nat.id

  depends_on = [azurerm_nat_gateway_public_ip_association.nat]
}

# ---------------------------------------------------------------- Flow logs

# Who talked to whom, for investigations. Flow logs sign in with the account's keys, so those stay on.
resource "azurerm_storage_account" "flow_logs" {
  name                            = var.flow_logs_account
  location                        = var.region
  resource_group_name             = azurerm_resource_group.network.name
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  allow_nested_items_to_be_public = false
  tags                            = var.tags
}

# Hangs off the Network Watcher from the bootstrap in the README; Azure allows one per region.
resource "azurerm_network_watcher_flow_log" "vnet" {
  name                 = "${var.env}-vnet"
  network_watcher_name = "NetworkWatcher_${var.region}"
  resource_group_name  = "NetworkWatcherRG"
  target_resource_id   = azurerm_virtual_network.vnet.id
  storage_account_id   = azurerm_storage_account.flow_logs.id
  enabled              = true

  retention_policy {
    enabled = true
    days    = var.prod ? 90 : 30
  }

  tags = var.tags
}
