resource "azurerm_user_assigned_identity" "github_actions" {
  name                = "id-github-${local.name_suffix}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = local.common_tags
}

resource "azurerm_federated_identity_credential" "github_actions" {
  name                      = "github-main"
  user_assigned_identity_id = azurerm_user_assigned_identity.github_actions.id
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:LeonardoGabrielSanches@51983317/15SOAT-tech-challenge-fiap@1423636056:ref:refs/heads/main"
  audience                  = ["api://AzureADTokenExchange"]
}

resource "azurerm_role_assignment" "github_acr_push" {
  principal_id         = azurerm_user_assigned_identity.github_actions.principal_id
  role_definition_name = "AcrPush"
  scope                = azurerm_container_registry.acr-oficina.id
}
