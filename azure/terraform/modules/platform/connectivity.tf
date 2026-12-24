# Diagram: Azure Connectivity. Everything here is off until its variable is set.
# IP ranges must not overlap. Peering has to be created from the other side too.

# ---------------------------------------------------------------- VNet peering, one to one

resource "azurerm_virtual_network_peering" "peer" {
  for_each                  = var.vnet_peers
  name                      = each.key
  resource_group_name       = azurerm_resource_group.network.name
  virtual_network_name      = azurerm_virtual_network.vnet.name
  remote_virtual_network_id = each.value
}

# ---------------------------------------------------------------- Hub VNet, many networks through one firewall

resource "azurerm_virtual_network_peering" "hub" {
  count                     = var.hub == null ? 0 : 1
  name                      = "hub"
  resource_group_name       = azurerm_resource_group.network.name
  virtual_network_name      = azurerm_virtual_network.vnet.name
  remote_virtual_network_id = var.hub.vnet_id
  allow_forwarded_traffic   = true # what the firewall passes on comes from other networks
}

# Peering only reaches the hub itself. For what's behind it, name the firewall as the next stop.
resource "azurerm_route_table" "nodes" {
  count               = var.hub == null ? 0 : 1
  name                = "${var.env}-nodes"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags
}

resource "azurerm_route" "hub" {
  for_each               = var.hub == null ? toset([]) : toset(var.hub.cidrs)
  name                   = replace(each.value, "/", "-")
  resource_group_name    = azurerm_resource_group.network.name
  route_table_name       = azurerm_route_table.nodes[0].name
  address_prefix         = each.value
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = var.hub.firewall_ip
}

resource "azurerm_subnet_route_table_association" "nodes" {
  count          = var.hub == null ? 0 : 1
  subnet_id      = azurerm_subnet.nodes.id
  route_table_id = azurerm_route_table.nodes[0].id
}

# ---------------------------------------------------------------- Site-to-site VPN, a data center to this VNet

# The name is fixed, Azure looks for it.
resource "azurerm_subnet" "vpn" {
  count                = var.office_vpn == null ? 0 : 1
  name                 = "GatewaySubnet"
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [local.cidr.vpn]
}

resource "azurerm_public_ip" "vpn" {
  count               = var.office_vpn == null ? 0 : 1
  name                = "${var.env}-vpn"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

# Takes about 30 minutes to create.
resource "azurerm_virtual_network_gateway" "vpn" {
  count               = var.office_vpn == null ? 0 : 1
  name                = "${var.env}-vpn"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  type                = "Vpn"
  sku                 = "VpnGw1AZ"
  tags                = var.tags

  ip_configuration {
    subnet_id            = azurerm_subnet.vpn[0].id
    public_ip_address_id = azurerm_public_ip.vpn[0].id
  }
}

# The router in the data center, as Azure sees it.
resource "azurerm_local_network_gateway" "office" {
  count               = var.office_vpn == null ? 0 : 1
  name                = "${var.env}-office"
  location            = var.region
  resource_group_name = azurerm_resource_group.network.name
  gateway_address     = var.office_vpn.router_ip
  address_space       = var.office_vpn.cidrs
  tags                = var.tags
}

# The one secret that does end up in the state: this resource has no write-only argument.
resource "random_password" "vpn" {
  count   = var.office_vpn == null ? 0 : 1
  length  = 32
  special = false
}

resource "azurerm_virtual_network_gateway_connection" "office" {
  count                      = var.office_vpn == null ? 0 : 1
  name                       = "${var.env}-office"
  location                   = var.region
  resource_group_name        = azurerm_resource_group.network.name
  type                       = "IPsec"
  virtual_network_gateway_id = azurerm_virtual_network_gateway.vpn[0].id
  local_network_gateway_id   = azurerm_local_network_gateway.office[0].id
  shared_key                 = random_password.vpn[0].result
  tags                       = var.tags
}

# Whoever sets up the router reads the key here.
resource "azurerm_key_vault_secret" "vpn" {
  count            = var.office_vpn == null ? 0 : 1
  name             = "office-vpn-key"
  key_vault_id     = azurerm_key_vault.env.id
  value_wo         = random_password.vpn[0].result
  value_wo_version = 1
  tags             = var.tags

  depends_on = [azurerm_role_assignment.vault_admins]
}

# ---------------------------------------------------------------- Private Link, Key Vault on a private IP

resource "azurerm_subnet" "endpoints" {
  count                             = var.private_endpoint ? 1 : 0
  name                              = "endpoints"
  resource_group_name               = azurerm_resource_group.network.name
  virtual_network_name              = azurerm_virtual_network.vnet.name
  address_prefixes                  = [local.cidr.endpoints]
  private_endpoint_network_policies = "Enabled" # otherwise network security groups don't apply to it
}

# Makes the normal vault name resolve to the private IP.
resource "azurerm_private_dns_zone" "vault" {
  count               = var.private_endpoint ? 1 : 0
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = azurerm_resource_group.env.name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "vault" {
  count               = var.private_endpoint ? 1 : 0
  name                = "${var.env}-vnet"
  private_dns_zone_id = azurerm_private_dns_zone.vault[0].id
  virtual_network_id  = azurerm_virtual_network.vnet.id
  tags                = var.tags
}

resource "azurerm_private_endpoint" "vault" {
  count               = var.private_endpoint ? 1 : 0
  name                = "${var.env}-vault"
  location            = var.region
  resource_group_name = azurerm_resource_group.env.name
  subnet_id           = azurerm_subnet.endpoints[0].id
  tags                = var.tags

  private_service_connection {
    name                           = "vault"
    private_connection_resource_id = azurerm_key_vault.env.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "vault"
    private_dns_zone_ids = [azurerm_private_dns_zone.vault[0].id]
  }
}
