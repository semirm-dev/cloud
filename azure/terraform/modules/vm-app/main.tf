# Diagrams: Azure VNet, Azure Security, Azure IAM (App on a VM)
# The same path as on AKS, without Kubernetes: Application Gateway -> scale set -> Postgres.
# Network security groups hold the rules, application security groups only name the VMs in them.

terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
  }
}

# ---------------------------------------------------------------- Subnets

resource "azurerm_subnet" "gateway" {
  name                 = "vm-gateway" # only the gateway may be in it
  resource_group_name  = var.resource_group
  virtual_network_name = var.vnet_name
  address_prefixes     = [var.gateway_cidr]
}

resource "azurerm_subnet" "app" {
  name                            = "vm-app"
  resource_group_name             = var.resource_group
  virtual_network_name            = var.vnet_name
  address_prefixes                = [var.app_cidr]
  default_outbound_access_enabled = false
}

resource "azurerm_subnet_nat_gateway_association" "app" {
  subnet_id      = azurerm_subnet.app.id
  nat_gateway_id = var.nat_gateway_id
}

# ---------------------------------------------------------------- Firewalls

resource "azurerm_network_security_group" "gateway" {
  name                = "${var.name}-gateway"
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags

  security_rule {
    name                       = "users"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "Internet"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "443"
  }

  # Azure manages the gateway through these ports. Block them and it breaks.
  security_rule {
    name                       = "azure"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "GatewayManager"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "65200-65535"
  }
}

resource "azurerm_subnet_network_security_group_association" "gateway" {
  subnet_id                 = azurerm_subnet.gateway.id
  network_security_group_id = azurerm_network_security_group.gateway.id
}

resource "azurerm_application_security_group" "tier" {
  for_each            = toset(["app", "cache"])
  name                = "${var.name}-${each.key}"
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags
}

resource "azurerm_network_security_group" "app" {
  name                = var.name
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags

  # The gateway can't be in an application security group, so it goes by its range.
  security_rule {
    name                                       = "gateway-to-app"
    priority                                   = 100
    direction                                  = "Inbound"
    access                                     = "Allow"
    protocol                                   = "Tcp"
    source_address_prefix                      = var.gateway_cidr
    source_port_range                          = "*"
    destination_application_security_group_ids = [azurerm_application_security_group.tier["app"].id]
    destination_port_range                     = "8080"
  }

  security_rule {
    name                                       = "app-to-cache"
    priority                                   = 110
    direction                                  = "Inbound"
    access                                     = "Allow"
    protocol                                   = "Tcp"
    source_application_security_group_ids      = [azurerm_application_security_group.tier["app"].id]
    source_port_range                          = "*"
    destination_application_security_group_ids = [azurerm_application_security_group.tier["cache"].id]
    destination_port_range                     = "6379"
  }

  # The VNet is allowed by default, so without this the rules above limit nothing.
  security_rule {
    name                       = "nothing-else"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.app.id
}

# ---------------------------------------------------------------- Certificate

# shortcut: self-signed, so browsers warn. Before real users, import one from a CA under the same name.
resource "azurerm_key_vault_certificate" "web" {
  name         = var.name
  key_vault_id = var.key_vault_id
  tags         = var.tags

  certificate_policy {
    issuer_parameters {
      name = "Self"
    }

    key_properties {
      exportable = true
      key_type   = "RSA"
      key_size   = 2048
      reuse_key  = false
    }

    secret_properties {
      content_type = "application/x-pkcs12"
    }

    x509_certificate_properties {
      subject            = "CN=${var.hostname}.${var.dns_zone.name}"
      validity_in_months = 12
      key_usage          = ["digitalSignature", "keyEncipherment"]

      subject_alternative_names {
        dns_names = ["${var.hostname}.${var.dns_zone.name}"]
      }
    }

    lifetime_action {
      action {
        action_type = "AutoRenew"
      }

      trigger {
        days_before_expiry = 30
      }
    }
  }
}

resource "azurerm_user_assigned_identity" "gateway" {
  name                = "${var.name}-gateway"
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags
}

# The gateway reads a certificate as a secret. Only this one, not the whole vault.
resource "azurerm_role_assignment" "gateway_certificate" {
  scope                = "${var.key_vault_id}/secrets/${azurerm_key_vault_certificate.web.name}"
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.gateway.principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- Application Gateway

resource "azurerm_public_ip" "gateway" {
  name                = "${var.name}-gateway"
  location            = var.region
  resource_group_name = var.resource_group
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_web_application_firewall_policy" "web" {
  name                = "${var.name}-waf"
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags

  policy_settings {
    mode = "Prevention"
  }

  managed_rules {
    managed_rule_set {
      type    = "Microsoft_DefaultRuleSet"
      version = "2.1"
    }
  }
}

resource "azurerm_application_gateway" "web" {
  name                = var.name
  location            = var.region
  resource_group_name = var.resource_group
  firewall_policy_id  = azurerm_web_application_firewall_policy.web.id
  zones               = ["1", "2", "3"]
  tags                = var.tags

  sku {
    name = "WAF_v2"
    tier = "WAF_v2"
  }

  autoscale_configuration {
    min_capacity = 1
    max_capacity = 3
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.gateway.id]
  }

  gateway_ip_configuration {
    name      = "gateway"
    subnet_id = azurerm_subnet.gateway.id
  }

  frontend_ip_configuration {
    name                 = "public"
    public_ip_address_id = azurerm_public_ip.gateway.id
  }

  frontend_port {
    name = "https"
    port = 443
  }

  ssl_certificate {
    name                = "web"
    key_vault_secret_id = azurerm_key_vault_certificate.web.versionless_secret_id # no version, so it follows renewals
  }

  ssl_policy {
    policy_type = "Predefined"
    policy_name = "AppGwSslPolicy20220101" # TLS 1.2 and up
  }

  http_listener {
    name                           = "https"
    frontend_ip_configuration_name = "public"
    frontend_port_name             = "https"
    protocol                       = "Https"
    ssl_certificate_name           = "web"
  }

  backend_address_pool {
    name = "app"
  }

  probe {
    name                = "healthz"
    protocol            = "Http"
    host                = "127.0.0.1"
    path                = "/healthz"
    interval            = 10
    timeout             = 5
    unhealthy_threshold = 3
  }

  backend_http_settings {
    name                  = "app"
    protocol              = "Http"
    port                  = 8080
    cookie_based_affinity = "Disabled"
    request_timeout       = 30
    probe_name            = "healthz"
  }

  request_routing_rule {
    name                       = "app"
    priority                   = 100
    rule_type                  = "Basic"
    http_listener_name         = "https"
    backend_address_pool_name  = "app"
    backend_http_settings_name = "app"
  }

  depends_on = [
    azurerm_role_assignment.gateway_certificate,
    azurerm_subnet_network_security_group_association.gateway,
  ]
}

resource "azurerm_dns_a_record" "web" {
  name                = var.hostname
  zone_name           = var.dns_zone.name
  resource_group_name = var.dns_zone.resource_group_name
  ttl                 = 300
  records             = [azurerm_public_ip.gateway.ip_address]
  tags                = var.tags
}

# ---------------------------------------------------------------- Identity

resource "azurerm_user_assigned_identity" "app" {
  name                = var.name
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags
}

resource "azurerm_role_assignment" "app" {
  scope                = var.container_id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- Servers

resource "azurerm_linux_virtual_machine_scale_set" "app" {
  name                = var.name
  location            = var.region
  resource_group_name = var.resource_group
  sku                 = "Standard_B2s"
  instances           = 2
  zones               = ["1", "2", "3"]
  admin_username      = "azureuser"
  tags                = var.tags

  # A stand-in that answers on 8080. Replace it with your app. The SDK needs AZURE_CLIENT_ID to pick
  # the right identity.
  custom_data = base64encode(<<-EOT
    #!/bin/bash
    mkdir -p /srv/app && echo ok > /srv/app/healthz
    systemd-run --unit=app --property=Restart=always --property=DynamicUser=yes \
      --setenv=AZURE_CLIENT_ID=${azurerm_user_assigned_identity.app.client_id} \
      python3 -m http.server 8080 --directory /srv/app
  EOT
  )

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.ssh_public_key
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app.id]
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  network_interface {
    name    = "app"
    primary = true

    ip_configuration {
      name                                         = "app"
      primary                                      = true
      subnet_id                                    = azurerm_subnet.app.id
      application_security_group_ids               = [azurerm_application_security_group.tier["app"].id]
      application_gateway_backend_address_pool_ids = [for pool in azurerm_application_gateway.web.backend_address_pool : pool.id]
    }
  }

  # Boots straight into the internet to install things, so its way out comes first.
  depends_on = [azurerm_subnet_nat_gateway_association.app, azurerm_subnet_network_security_group_association.app]
}

# Only shows how a group guards it. Nothing listens on 6379 until you install a cache.
resource "azurerm_network_interface" "cache" {
  name                = "${var.name}-cache"
  location            = var.region
  resource_group_name = var.resource_group
  tags                = var.tags

  ip_configuration {
    name                          = "cache"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_network_interface_application_security_group_association" "cache" {
  network_interface_id          = azurerm_network_interface.cache.id
  application_security_group_id = azurerm_application_security_group.tier["cache"].id
}

resource "azurerm_linux_virtual_machine" "cache" {
  name                  = "${var.name}-cache"
  location              = var.region
  resource_group_name   = var.resource_group
  size                  = "Standard_B2s"
  admin_username        = "azureuser"
  network_interface_ids = [azurerm_network_interface.cache.id]
  tags                  = var.tags

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.ssh_public_key
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  depends_on = [azurerm_network_interface_application_security_group_association.cache]
}
