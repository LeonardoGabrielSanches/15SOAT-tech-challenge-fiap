data "azurerm_public_ip" "aks_outbound" {
  name                = basename(local.aks_outbound_ip_id)
  resource_group_name = azurerm_kubernetes_cluster.aks.node_resource_group
}

data "azurerm_client_config" "current" {}