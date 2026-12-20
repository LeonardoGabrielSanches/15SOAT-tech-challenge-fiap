locals {
  name_suffix       = "${var.project}-${var.environment}"
  name_suffix_clean = replace(local.name_suffix, "-", "")
  common_tags = {
    project     = var.project
    environment = var.environment
    managed_by  = "terraform"
  }
  aks_outbound_ip_id = one(azurerm_kubernetes_cluster.aks.network_profile[0].load_balancer_profile[0].effective_outbound_ips)
}