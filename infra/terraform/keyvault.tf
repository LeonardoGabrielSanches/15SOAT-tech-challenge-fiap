resource "azurerm_key_vault" "main" {
  name                       = "kv-${local.name_suffix}"
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  purge_protection_enabled   = false
  soft_delete_retention_days = 7
  tags                       = local.common_tags
}

resource "azurerm_key_vault_secret" "pg_connection" {
  name         = "oficina-connection-string"
  key_vault_id = azurerm_key_vault.main.id
  value        = "Host=${azurerm_postgresql_flexible_server.pg.fqdn};Port=5432;Database=${azurerm_postgresql_flexible_server_database.oficina.name};Username=${azurerm_postgresql_flexible_server.pg.administrator_login};Password=${random_password.pg_admin.result};SSL Mode=Require;Maximum Pool Size=5"

  depends_on = [azurerm_role_assignment.me_kv_officer]
}

resource "azurerm_key_vault_secret" "keycloak_db_password" {
  name         = "keycloak-db-password"
  key_vault_id = azurerm_key_vault.main.id
  value        = random_password.pg_admin.result

  depends_on = [azurerm_role_assignment.me_kv_officer]
}

resource "azurerm_key_vault_secret" "keycloak_admin_password" {
  name         = "keycloak-admin-password"
  key_vault_id = azurerm_key_vault.main.id
  value        = random_password.keycloak_admin.result

  depends_on = [azurerm_role_assignment.me_kv_officer]
}

resource "azurerm_key_vault_secret" "keycloak_client_secret_web" {
  name         = "keycloak-client-secret-web"
  key_vault_id = azurerm_key_vault.main.id
  value        = random_password.keycloak_client_secret_web.result

  depends_on = [azurerm_role_assignment.me_kv_officer]
}