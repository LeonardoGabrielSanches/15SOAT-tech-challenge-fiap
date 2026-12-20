resource "random_password" "pg_admin" {
  length  = 24
  special = false
}

resource "azurerm_postgresql_flexible_server" "pg" {
  name                   = "psql-${local.name_suffix}"
  resource_group_name    = azurerm_resource_group.main.name
  location               = var.pg_region
  version                = var.pg_version
  sku_name               = var.pg_sku
  storage_mb             = 32768
  backup_retention_days  = 7
  administrator_login    = "pgadmin"
  administrator_password = random_password.pg_admin.result
  tags                   = local.common_tags

  lifecycle {
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "oficina" {
  name      = "db-${local.name_suffix}"
  server_id = azurerm_postgresql_flexible_server.pg.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_postgresql_flexible_server_database" "keycloak" {
  name      = "keycloak"
  server_id = azurerm_postgresql_flexible_server.pg.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_postgresql_flexible_server_firewall_rule" "aks" {
  name             = "aks-outbound"
  server_id        = azurerm_postgresql_flexible_server.pg.id
  start_ip_address = data.azurerm_public_ip.aks_outbound.ip_address
  end_ip_address   = data.azurerm_public_ip.aks_outbound.ip_address
}