output "cluster_id" {
  value = azurerm_kubernetes_cluster.aks.id
}

# Give this to partners who need to allowlist your egress.
output "nat_ip" {
  value = azurerm_public_ip.nat.ip_address
}

output "db_endpoint" {
  value = azurerm_postgresql_flexible_server.pg.fqdn
}

# ExternalDNS points your hostnames at this with CNAMEs.
output "gateway_fqdn" {
  value = one(azurerm_application_load_balancer_frontend.gateway[*].fully_qualified_domain_name)
}

# What the Gateway (annotation alb-id) and the load balancer controller need.
output "alb_id" {
  value = one(azurerm_application_load_balancer.gateway[*].id)
}

output "alb_client_id" {
  value = one(azurerm_user_assigned_identity.alb[*].client_id)
}

# Paste these at your registrar, or into delegations of the env that has the parent zone.
output "name_servers" {
  value = one(azurerm_dns_zone.env[*].name_servers)
}

output "key_vault_uri" {
  value = azurerm_key_vault.env.vault_uri
}

# For the annotation azure.workload.identity/client-id on each service account.
output "pod_client_ids" {
  value = { for name, identity in azurerm_user_assigned_identity.pod : name => identity.client_id }
}

# For the policy in the cluster that turns the WAF on.
output "waf_policy_id" {
  value = one(azurerm_web_application_firewall_policy.gateway[*].id)
}
