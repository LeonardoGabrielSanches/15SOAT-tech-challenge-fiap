variable "project" {
  type        = string
  description = "Nome do projeto"
  default     = "oficina"
}

variable "environment" {
  type        = string
  description = "Ambiente: qa ou prod"

  validation {
    condition     = contains(["qa", "prod"], var.environment)
    error_message = "O ambiente deve ser 'qa' ou 'prod'."
  }
}

variable "location" {
  type        = string
  description = "Região do Azure"
  default     = "eastus"
}

variable "acr_sku" {
  type        = string
  description = "SKU do Azure Container Registry"
  default     = "Basic"

  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.acr_sku)
    error_message = "acr_sku deve ser Basic, Standard ou Premium."
  }
}

variable "aks_sku_tier" {
  type        = string
  description = "SKU do Azure Kubernetes Service"
  default     = "Free"

  validation {
    condition     = contains(["Free", "Standard", "Premium"], var.aks_sku_tier)
    error_message = "aks_sku_tier deve ser Free, Standard ou Premium."
  }
}

variable "aks_node_count" {
  type        = number
  description = "Número de nós no pool padrão do AKS"
  default     = 1

  validation {
    condition     = var.aks_node_count > 0
    error_message = "aks_node_count deve ser maior que zero."
  }
}

variable "aks_vm_size" {
  type        = string
  description = "Tamanho da VM para os nós do AKS"
  default     = "Standard_D2s_v4"
}

variable "pg_region" {
  type        = string
  description = "Região do PostgreSQL Flexible Server"
  default     = "canadacentral"
}

variable "pg_sku" {
  type        = string
  description = "SKU do PostgreSQL Flexible Server"
  default     = "B_Standard_B1ms"
}

variable "pg_version" {
  type        = string
  description = "Versão principal do PostgreSQL"
  default     = "18"
}