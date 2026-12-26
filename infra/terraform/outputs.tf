output "acr_login_server" {
  value = azurerm_container_registry.acr-oficina.login_server
}

output "pg_host" {
  value = azurerm_postgresql_flexible_server.pg.fqdn
}

output "pg_password" {
  value     = random_password.pg_admin.result
  sensitive = true
}

output "kv_name" {
  value = azurerm_key_vault.main.name
}

output "api_oficina_client_id" {
  value = azurerm_user_assigned_identity.api_oficina.client_id
}

output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "keycloak_client_id" {
  value = azurerm_user_assigned_identity.keycloak.client_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "github_actions_client_id" {
  value = azurerm_user_assigned_identity.github_actions.client_id
}
