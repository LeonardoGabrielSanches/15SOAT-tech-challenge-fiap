resource "random_password" "keycloak_admin" {
  length  = 24
  special = false
}

resource "random_password" "keycloak_client_secret_web" {
  length  = 24
  special = false
}