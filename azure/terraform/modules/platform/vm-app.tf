module "vm_app" {
  count  = var.vm_app == null ? 0 : 1
  source = "../vm-app"

  name           = "${var.env}-vm-app"
  region         = var.region
  resource_group = azurerm_resource_group.network.name
  vnet_name      = azurerm_virtual_network.vnet.name
  gateway_cidr   = local.cidr.vm_gateway
  app_cidr       = local.cidr.vms
  nat_gateway_id = azurerm_nat_gateway.nat.id
  container_id   = azurerm_storage_container.uploads.id
  key_vault_id   = azurerm_key_vault.env.id
  dns_zone       = azurerm_dns_zone.env[0]
  hostname       = "vm"
  ssh_public_key = var.vm_app.ssh_public_key
  tags           = var.tags

  # Making the certificate needs rights inside the vault
  depends_on = [azurerm_role_assignment.vault_admins]
}
