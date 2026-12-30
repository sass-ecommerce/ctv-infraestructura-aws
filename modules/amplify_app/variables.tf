variable "name" {
  type        = string
  description = "Nombre de la app de Amplify"
}

variable "repository" {
  type        = string
  description = "URL HTTPS del repositorio de GitHub"
}

variable "github_access_token" {
  type        = string
  description = "Token de GitHub con permiso para crear el webhook y la deploy key del repo. Solo se usa al crear la app"
  sensitive   = true
}

variable "branch_name" {
  type        = string
  description = "Rama del repo que se despliega"
}

variable "stage" {
  type        = string
  description = "Etapa de la rama: DEVELOPMENT o PRODUCTION"
}

variable "domain_name" {
  type        = string
  description = "Dominio propio"
}

variable "wildcard_domain" {
  type        = bool
  description = "Publica también el comodín (*.<dominio>)"
  default     = true
}

variable "environment_variables" {
  type        = map(string)
  description = "Variables de entorno del build (y, vía amplify.yml, del servidor)"
  default     = {}
}

variable "tags" {
  type    = map(string)
  default = {}
}
