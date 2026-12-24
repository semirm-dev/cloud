# Diagram: Azure DNS and TLS
# No certificate here: Application Gateway for Containers can't read Key Vault, so cert-manager makes
# it in the cluster.

resource "azurerm_dns_zone" "env" {
  count               = local.https ? 1 : 0
  name                = var.domain
  resource_group_name = azurerm_resource_group.env.name
  tags                = var.tags
}

# Hands a subdomain to another env's zone: "dev" for dev.example.com in the prod zone.
resource "azurerm_dns_ns_record" "delegation" {
  for_each            = local.https ? var.delegations : {}
  name                = each.key
  zone_name           = azurerm_dns_zone.env[0].name
  resource_group_name = azurerm_resource_group.env.name
  ttl                 = 300
  records             = each.value
  tags                = var.tags
}
