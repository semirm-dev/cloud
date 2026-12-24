# Diagram: Azure Databases (C). A copy in a second region, a bit behind the primary. If the region
# fails, promote it by hand: the virtual endpoint's name follows. It copies mistakes too, so it's no backup.

resource "azurerm_virtual_network" "replica" {
  count               = var.replica == null ? 0 : 1
  name                = "${var.env}-replica-vnet"
  location            = var.replica.region
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [var.replica.cidr]
  tags                = var.tags
}

resource "azurerm_subnet" "replica" {
  count                = var.replica == null ? 0 : 1
  name                 = "database"
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.replica[0].name
  address_prefixes     = [var.replica.cidr]

  service_endpoint {
    service = "Microsoft.Storage"
  }

  delegation {
    name = "database"

    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_network_security_group" "replica" {
  count               = var.replica == null ? 0 : 1
  name                = "${var.env}-replica"
  location            = var.replica.region
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags

  # The primary, and the app's nodes: after a promotion they connect across regions.
  security_rule {
    name                       = "primary-region"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefixes    = [local.cidr.database, local.cidr.nodes, var.replica.cidr]
    source_port_range          = "*"
    destination_address_prefix = var.replica.cidr
    destination_port_range     = "5432"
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

resource "azurerm_subnet_network_security_group_association" "replica" {
  count                     = var.replica == null ? 0 : 1
  subnet_id                 = azurerm_subnet.replica[0].id
  network_security_group_id = azurerm_network_security_group.replica[0].id
}

# Peering, from both sides.
resource "azurerm_virtual_network_peering" "to_replica" {
  count                     = var.replica == null ? 0 : 1
  name                      = "replica"
  resource_group_name       = azurerm_resource_group.network.name
  virtual_network_name      = azurerm_virtual_network.vnet.name
  remote_virtual_network_id = azurerm_virtual_network.replica[0].id
}

resource "azurerm_virtual_network_peering" "from_replica" {
  count                     = var.replica == null ? 0 : 1
  name                      = "primary"
  resource_group_name       = azurerm_resource_group.network.name
  virtual_network_name      = azurerm_virtual_network.replica[0].name
  remote_virtual_network_id = azurerm_virtual_network.vnet.id
}

resource "azurerm_private_dns_zone_virtual_network_link" "replica" {
  count               = var.replica == null ? 0 : 1
  name                = "${var.env}-replica"
  private_dns_zone_id = azurerm_private_dns_zone.pg.id
  virtual_network_id  = azurerm_virtual_network.replica[0].id
  tags                = var.tags
}

resource "azurerm_postgresql_flexible_server" "replica" {
  count               = var.replica == null ? 0 : 1
  name                = "${var.name}-pg-replica"
  location            = var.replica.region
  resource_group_name = azurerm_resource_group.env.name
  create_mode         = "Replica"
  source_server_id    = azurerm_postgresql_flexible_server.pg.id
  sku_name            = azurerm_postgresql_flexible_server.pg.sku_name

  delegated_subnet_id           = azurerm_subnet.replica[0].id
  private_dns_zone_id           = azurerm_private_dns_zone.pg.id
  public_network_access_enabled = false
  auto_grow_enabled             = true

  authentication {
    active_directory_auth_enabled = true
    password_auth_enabled         = false
    tenant_id                     = data.azurerm_subscription.current.tenant_id
  }

  tags = var.tags

  lifecycle {
    ignore_changes = [zone]
  }

  depends_on = [
    azurerm_private_dns_zone_virtual_network_link.replica,
    azurerm_subnet_network_security_group_association.replica,
    azurerm_virtual_network_peering.to_replica,
    azurerm_virtual_network_peering.from_replica,
    azurerm_postgresql_flexible_server_active_directory_administrator.pg,
  ]
}

# The name apps connect to. It points at whichever server is the primary.
resource "azurerm_postgresql_flexible_server_virtual_endpoint" "pg" {
  count             = var.replica == null ? 0 : 1
  name              = "${var.name}-pg-rw"
  source_server_id  = azurerm_postgresql_flexible_server.pg.id
  replica_server_id = azurerm_postgresql_flexible_server.replica[0].id
  type              = "ReadWrite"
}
