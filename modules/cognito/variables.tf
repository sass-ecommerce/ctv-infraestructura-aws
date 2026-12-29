variable "name" {
  type        = string
  description = "User pool name"
}

variable "password_min_length" {
  type        = number
  description = "Minimum password length"
  default     = 8
}

variable "app_client_name" {
  type        = string
  description = "App client name"
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "oauth_callback_urls" {
  type        = list(string)
  description = "Allowed OAuth callback URLs for the Hosted UI (e.g. federated Google sign-in). Leave empty to keep OAuth/Hosted UI disabled for the app client."
  default     = []
}

variable "oauth_logout_urls" {
  type        = list(string)
  description = "Allowed OAuth sign-out URLs for the Hosted UI. Required to clear the Hosted UI session cookie via the /logout endpoint."
  default     = []
}

variable "oauth_identity_providers" {
  type        = list(string)
  description = "Identity providers allowed for the OAuth (Hosted UI) flow."
  default     = ["COGNITO"]
}

variable "write_attributes" {
  type        = list(string)
  description = "User attributes the app client may write (SignUp, UpdateUserAttributes, federated attribute mapping). Leave out custom attributes used for authorization (custom:id, custom:tenantId): those are set only through admin APIs (AdminUpdateUserAttributes)."
}

variable "web_client_name" {
  type        = string
  description = "Nombre del app client del panel web"
}

variable "web_callback_urls" {
  type        = list(string)
  description = "URLs del panel web a las que vuelve el login con Google. Vacío: Google desactivado en la web."
  default     = []
}

variable "web_logout_urls" {
  type        = list(string)
  description = "URLs del panel web a las que vuelve el cierre de sesión de Cognito"
  default     = []
}

variable "web_refresh_token_days" {
  type        = number
  description = "Días que dura la sesión web sin volver a iniciar sesión"
  default     = 7
}
