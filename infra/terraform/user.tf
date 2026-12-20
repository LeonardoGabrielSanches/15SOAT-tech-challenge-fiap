# api 
resource "azurerm_role_assignment" "me_kv_officer" {
  principal_id         = data.azurerm_client_config.current.object_id
  role_definition_name = "Key Vault Secrets Officer"
  scope                = azurerm_key_vault.main.id
}

resource "azurerm_role_assignment" "api_kv_reader" {
  principal_id         = azurerm_user_assigned_identity.api_oficina.principal_id
  role_definition_name = "Key Vault Secrets User"
  scope                = azurerm_key_vault.main.id
}

resource "azurerm_user_assigned_identity" "api_oficina" {
  name                = "id-api-${local.name_suffix}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.common_tags
}

resource "azurerm_federated_identity_credential" "api_oficina" {
  name                      = "aks-oficina-api"
  user_assigned_identity_id = azurerm_user_assigned_identity.api_oficina.id
  issuer                    = azurerm_kubernetes_cluster.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:oficina:api-oficina"
  audience                  = ["api://AzureADTokenExchange"]
}

#keycloak
resource "azurerm_user_assigned_identity" "keycloak" {
  name                = "id-keycloak-${local.name_suffix}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.common_tags
}

resource "azurerm_federated_identity_credential" "keycloak" {
  name                      = "aks-keycloak"
  user_assigned_identity_id = azurerm_user_assigned_identity.keycloak.id
  issuer                    = azurerm_kubernetes_cluster.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:keycloak:keycloak"
  audience                  = ["api://AzureADTokenExchange"]
}

resource "azurerm_role_assignment" "keycloak_kv_reader" {
  principal_id         = azurerm_user_assigned_identity.keycloak.principal_id
  role_definition_name = "Key Vault Secrets User"
  scope                = azurerm_key_vault.main.id
}