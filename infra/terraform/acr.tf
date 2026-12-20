resource "azurerm_container_registry" "acr-oficina" {
  name                = "acr${local.name_suffix_clean}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = var.acr_sku
  tags                = local.common_tags
}