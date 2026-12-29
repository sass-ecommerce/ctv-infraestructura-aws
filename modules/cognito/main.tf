resource "aws_cognito_user_pool" "this" {
  name = var.name

  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  username_configuration {
    case_sensitive = false
  }

  password_policy {
    minimum_length                   = var.password_min_length
    require_uppercase                = true
    require_lowercase                = true
    require_numbers                  = true
    require_symbols                  = false
    temporary_password_validity_days = 7
  }

  mfa_configuration = "OFF"

  email_configuration {
    email_sending_account = "COGNITO_DEFAULT"
  }

  schema {
    name                = "id"
    attribute_data_type = "String"
    mutable             = true
    required            = false

    string_attribute_constraints {
      min_length = 1
      max_length = 36
    }
  }

  schema {
    name                = "tenantId"
    attribute_data_type = "String"
    mutable             = true
    required            = false

    string_attribute_constraints {
      min_length = 1
      max_length = 36
    }
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  tags = var.tags

  # lambda_config (pre-token-generation, post-confirmation triggers) is managed
  # out-of-band by a separate repo. Ignore it here so applies from this repo
  # never overwrite/clear those triggers.
  lifecycle {
    ignore_changes = [lambda_config]
  }
}

resource "aws_cognito_user_pool_client" "this" {
  name         = var.app_client_name
  user_pool_id = aws_cognito_user_pool.this.id

  generate_secret = false

  # Explicit write list: without it, any user holding an access token with the
  # aws.cognito.signin.user.admin scope could change every mutable attribute of
  # their own profile, custom:tenantId included, via UpdateUserAttributes.
  write_attributes = var.write_attributes

  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_USER_SRP_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }

  access_token_validity  = 1
  id_token_validity      = 1
  refresh_token_validity = 30

  # OAuth / Hosted UI (e.g. federated Google sign-in). Disabled unless callback URLs are provided.
  allowed_oauth_flows_user_pool_client = length(var.oauth_callback_urls) > 0
  allowed_oauth_flows                  = length(var.oauth_callback_urls) > 0 ? ["code"] : null
  allowed_oauth_scopes                 = length(var.oauth_callback_urls) > 0 ? ["openid", "email", "profile", "aws.cognito.signin.user.admin"] : null
  callback_urls                        = length(var.oauth_callback_urls) > 0 ? var.oauth_callback_urls : null
  logout_urls                          = length(var.oauth_logout_urls) > 0 ? var.oauth_logout_urls : null
  supported_identity_providers         = var.oauth_identity_providers
}

# Cliente del panel web: mismos usuarios que la app, configuración propia.
# Público (sin secreto), porque el login con Amplify corre en el navegador.
resource "aws_cognito_user_pool_client" "web" {
  name         = var.web_client_name
  user_pool_id = aws_cognito_user_pool.this.id

  generate_secret  = false
  write_attributes = var.write_attributes

  explicit_auth_flows = [
    "ALLOW_USER_SRP_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]

  # No revela si un correo tiene cuenta al fallar el login o al pedir un código.
  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }

  access_token_validity  = 1
  id_token_validity      = 1
  refresh_token_validity = var.web_refresh_token_days

  # Login con Google. Sin URLs de regreso queda desactivado (solo correo).
  allowed_oauth_flows_user_pool_client = length(var.web_callback_urls) > 0
  allowed_oauth_flows                  = length(var.web_callback_urls) > 0 ? ["code"] : null
  allowed_oauth_scopes                 = length(var.web_callback_urls) > 0 ? ["openid", "email", "profile"] : null
  callback_urls                        = length(var.web_callback_urls) > 0 ? var.web_callback_urls : null
  logout_urls                          = length(var.web_logout_urls) > 0 ? var.web_logout_urls : null
  supported_identity_providers         = var.oauth_identity_providers
}
