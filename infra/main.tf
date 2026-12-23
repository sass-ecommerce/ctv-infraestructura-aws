locals {
  common_tags = {
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  # Buckets en los que las Lambdas (rol ctv-lambda-role-<env>) pueden leer y
  # escribir objetos. Uno por ambiente, según var.environment:
  #   dev  → ctv-bucket-products-dev-01
  #   prod → ctv-bucket-products-prod-01
  # Para dar acceso a un bucket nuevo, agregarlo aquí.
  lambda_s3_bucket_arns = [
    module.s3_products.bucket_arn,
  ]

  # Tablas DynamoDB que las Lambdas pueden leer y escribir. Explícitas: el
  # patrón anterior table/ctv-*-<env> también alcanzaba la tabla de locks del
  # state de Terraform (ctv-terraform-state-lock-<env>).
  lambda_dynamodb_table_arns = [
    module.dynamodb_users.table_arn,
    module.dynamodb_products.table_arn,
    module.dynamodb_collections.table_arn,
    module.dynamodb_categories.table_arn,
    module.dynamodb_categories_write.table_arn,
    module.dynamodb_categories_read.table_arn,
    module.dynamodb_users_write.table_arn,
    module.dynamodb_tenants_write.table_arn,
    module.dynamodb_tenants_read.table_arn,
    module.dynamodb_products_write.table_arn,
    module.dynamodb_products_read.table_arn,
    module.dynamodb_collections_write.table_arn,
    module.dynamodb_collections_read.table_arn,
  ]

  # Streams de las tablas de escritura que leen las Lambdas publicadoras
  # (event source mapping), y sus colas de lotes fallidos.
  lambda_dynamodb_stream_arns = [
    module.dynamodb_categories_write.stream_arn,
    module.dynamodb_tenants_write.stream_arn,
    module.dynamodb_products_write.stream_arn,
    module.dynamodb_collections_write.stream_arn,
  ]
  lambda_stream_dlq_arns = [
    aws_sqs_queue.categories_stream_dlq.arn,
    aws_sqs_queue.tenants_stream_dlq.arn,
    aws_sqs_queue.products_stream_dlq.arn,
    aws_sqs_queue.collections_stream_dlq.arn,
  ]

  # Parámetros SSM que las Lambdas leen en runtime (p. ej. la URL de Postgres,
  # SecureString creado a mano en /<env>/ctv/database/postgres-url).
  lambda_ssm_runtime_parameter_arn = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/${var.environment}/${var.project}/database/*"
}

# ---- S3 ----
module "s3_products" {
  source            = "../modules/s3"
  bucket_name       = "${var.project}-bucket-products-${var.environment}-01"
  environment       = var.environment
  enable_versioning = false
  tags              = local.common_tags
}

# ---- CloudFront (CDN for product images, private bucket via OAC) ----
module "cloudfront_products" {
  source                      = "../modules/cloudfront"
  bucket_name                 = module.s3_products.bucket_name
  bucket_regional_domain_name = module.s3_products.bucket_regional_domain_name
  price_class                 = "PriceClass_100"
  comment                     = "${var.project}-cdn-products-${var.environment}"
  tags                        = local.common_tags
}

resource "aws_s3_bucket_policy" "products_cloudfront" {
  bucket = module.s3_products.bucket_id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowCloudFrontServicePrincipalReadOnly"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:GetObject"
        Resource  = "${module.s3_products.bucket_arn}/*"
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = module.cloudfront_products.distribution_arn
          }
        }
      }
    ]
  })
}

# ---- IAM (Lambda execution role) ----
module "iam_lambda" {
  source              = "../modules/iam"
  role_name           = "${var.project}-lambda-role-${var.environment}"
  assume_role_service = "lambda.amazonaws.com"
  policy_name         = "${var.project}-lambda-policy-${var.environment}"
  policy_json = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:*:*"
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:BatchGetItem",
          "dynamodb:Query",
          "dynamodb:Scan",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:DeleteItem",
          "dynamodb:BatchWriteItem",
          # Validaciones dentro de TransactWriteItems (p. ej. que exista la
          # categoría padre al crear una subcategoría).
          "dynamodb:ConditionCheckItem"
        ]
        Resource = local.lambda_dynamodb_table_arns
      },
      {
        Effect = "Allow"
        # Lectura de los streams de las tablas de escritura por las Lambdas
        # publicadoras (event source mapping).
        Action = [
          "dynamodb:DescribeStream",
          "dynamodb:GetRecords",
          "dynamodb:GetShardIterator"
        ]
        Resource = local.lambda_dynamodb_stream_arns
      },
      {
        Effect = "Allow"
        # ListStreams no admite permisos por recurso.
        Action   = "dynamodb:ListStreams"
        Resource = "*"
      },
      {
        Effect = "Allow"
        # Destino OnFailure del event source mapping: registra los lotes del
        # stream que agotaron sus reintentos.
        Action   = "sqs:SendMessage"
        Resource = local.lambda_stream_dlq_arns
      },
      {
        Effect = "Allow"
        Action = ["s3:GetObject", "s3:PutObject"]
        # Buckets explícitos, sin comodines: un patrón como ctv-*-<env> también
        # alcanzaba el bucket del state de Terraform (ctv-terraform-state-<env>).
        Resource = [for arn in local.lambda_s3_bucket_arns : "${arn}/*"]
      },
      {
        Effect = "Allow"
        # Publicar eventos de dominio (ctv.categories, ctv.products, ...) en el
        # bus del ambiente, como hoy hace el backend Nest.
        Action   = "events:PutEvents"
        Resource = aws_cloudwatch_event_bus.main.arn
      },
      {
        Effect = "Allow"
        # Lectura en runtime de secretos de base de datos. SecureString con la
        # clave administrada aws/ssm: no requiere kms:Decrypt explícito.
        Action   = "ssm:GetParameter"
        Resource = local.lambda_ssm_runtime_parameter_arn
      },
      {
        Effect = "Allow"
        # ListUsers y AdminLinkProviderForUser: el trigger Pre Sign-up vincula
        # una identidad nueva de Google con el usuario nativo (email/contraseña)
        # del mismo email, en vez de dejar que Cognito cree un segundo usuario.
        # AdminUpdateUserAttributes: custom:id (triggers Post Confirmation y Post
        # Authentication), nombres (PATCH /users/me) y custom:tenantId (POST
        # /tenants). AdminDeleteUser: DELETE /users/me.
        Action = [
          "cognito-idp:ListUsers",
          "cognito-idp:AdminLinkProviderForUser",
          "cognito-idp:AdminUpdateUserAttributes",
          "cognito-idp:AdminDeleteUser"
        ]
        Resource = module.cognito.user_pool_arn
      }
    ]
  })
  tags = local.common_tags
}

# ---- DynamoDB ----
# OBSOLETA: copia de usuarios que escribe el backend Nest (users.service.ts) y
# que nadie lee. La reemplaza dynamodb_users_write; se elimina cuando se quiten
# los módulos users y tenants de Nest.
module "dynamodb_users" {
  source     = "../modules/dynamodb"
  table_name = "${var.project}-tbl-users-${var.environment}"
  hash_key   = "id"
  range_key  = "sub"
  tags       = local.common_tags
}

# OBSOLETA: modelo de lectura anterior de products. La reemplaza
# dynamodb_products_read; se elimina cuando event-rule-products,
# event-rule-categories y get-dynamodb-products (lambda-users-products-v1)
# apunten a la tabla nueva.
module "dynamodb_products" {
  source     = "../modules/dynamodb"
  table_name = "${var.project}-tbl-products-${var.environment}"
  hash_key   = "tenantId"
  range_key  = "productId"
  tags       = local.common_tags
}

# OBSOLETA: modelo de lectura anterior de collections. La reemplaza
# dynamodb_collections_read; se elimina cuando event-rule-collections y
# get-dynamodb-collections (lambda-users-products-v1) apunten a la tabla nueva.
module "dynamodb_collections" {
  source     = "../modules/dynamodb"
  table_name = "${var.project}-tbl-collections-${var.environment}"
  hash_key   = "tenantId"
  range_key  = "collectionId"
  tags       = local.common_tags
}

# OBSOLETA: modelo de lectura anterior. La reemplaza dynamodb_categories_read;
# se elimina cuando event-rule-categories, event-rule-products y
# get-dynamodb-categories (lambda-users-products-v1) apunten a la tabla nueva.
module "dynamodb_categories" {
  source     = "../modules/dynamodb"
  table_name = "${var.project}-tbl-categories-${var.environment}"
  hash_key   = "tenantId"
  range_key  = "categoryId"
  tags       = local.common_tags
}

# Convención CQRS por módulo migrado desde Postgres:
#   ctv-tbl-<entidad>-write-<env>: fuente de verdad, la escribe la API (Lambda).
#   ctv-tbl-<entidad>-read-<env>:  proyección para lectura, la escriben los
#                                  consumidores de EventBridge; se puede reconstruir.

# Categories — escritura. Ítems por tenant:
#   sk = CATEGORY#<uuid>  la categoría (borrado lógico con deletedAt)
#   sk = SLUG#<slug>      reserva del slug, garantiza que sea único en el tenant
# El stream alimenta a la Lambda que publica category.* en EventBridge.
module "dynamodb_categories_write" {
  source                        = "../modules/dynamodb"
  table_name                    = "${var.project}-tbl-categories-write-${var.environment}"
  hash_key                      = "tenantId"
  range_key                     = "sk"
  enable_point_in_time_recovery = true
  deletion_protection_enabled   = true
  stream_view_type              = "NEW_AND_OLD_IMAGES"
  tags                          = local.common_tags
}

# Categories — lectura (tienda pública). Misma forma que la tabla obsoleta.
module "dynamodb_categories_read" {
  source                      = "../modules/dynamodb"
  table_name                  = "${var.project}-tbl-categories-read-${var.environment}"
  hash_key                    = "tenantId"
  range_key                   = "categoryId"
  deletion_protection_enabled = true
  tags                        = local.common_tags
}

# Users — escritura. Sin tabla de lectura: ningún consumidor externo lee
# usuarios. La escriben lambda-users-v1 y los triggers Post Confirmation y Post
# Authentication de lambda-cognito-triggers-v1 (mismo formato de ítem):
#   pk = USER#<userId>  sk = PROFILE  el usuario (borrado lógico con deletedAt)
#   pk = EMAIL#<email>  sk = EMAIL    reserva del email, única en el sistema
module "dynamodb_users_write" {
  source                        = "../modules/dynamodb"
  table_name                    = "${var.project}-tbl-users-write-${var.environment}"
  hash_key                      = "pk"
  range_key                     = "sk"
  enable_point_in_time_recovery = true
  deletion_protection_enabled   = true
  tags                          = local.common_tags
}

# Tenants — escritura (lambda-tenants-v1):
#   pk = TENANT#<tenantId>  sk = PROFILE          la tienda
#   pk = TENANT#<tenantId>  sk = MEMBER#<userId>  miembro y su rol
#   pk = DOMAIN#<domain>    sk = DOMAIN           reserva del dominio, único en el sistema
#   pk = USER#<userId>      sk = TENANT           la tienda del usuario (una por usuario)
# El stream alimenta a la Lambda que publica tenant.* en EventBridge.
module "dynamodb_tenants_write" {
  source                        = "../modules/dynamodb"
  table_name                    = "${var.project}-tbl-tenants-write-${var.environment}"
  hash_key                      = "pk"
  range_key                     = "sk"
  enable_point_in_time_recovery = true
  deletion_protection_enabled   = true
  stream_view_type              = "NEW_AND_OLD_IMAGES"
  tags                          = local.common_tags
}

# Tenants — lectura (tienda pública, GET /tenants/by-domain). Reemplaza la caché
# de Redis de Nest. La escribe el consumidor de tenant.* (lambda-users-products-v1).
module "dynamodb_tenants_read" {
  source                      = "../modules/dynamodb"
  table_name                  = "${var.project}-tbl-tenants-read-${var.environment}"
  hash_key                    = "domain"
  deletion_protection_enabled = true
  tags                        = local.common_tags
}

# Products — escritura (lambda-products-v1). Ítems por tenant:
#   sk = PRODUCT#<uuid>  el producto con sus imágenes (borrado lógico con deletedAt)
# lambda-collections-v1 la lee (solo lectura) para validar productos y mostrar
# sus fotos. El stream alimenta a la Lambda que publica product.* en EventBridge.
module "dynamodb_products_write" {
  source                        = "../modules/dynamodb"
  table_name                    = "${var.project}-tbl-products-write-${var.environment}"
  hash_key                      = "tenantId"
  range_key                     = "sk"
  enable_point_in_time_recovery = true
  deletion_protection_enabled   = true
  stream_view_type              = "NEW_AND_OLD_IMAGES"
  tags                          = local.common_tags
}

# Products — lectura (tienda pública). Misma forma que la tabla obsoleta; la
# escriben los consumidores de product.* y category.* (lambda-users-products-v1).
module "dynamodb_products_read" {
  source                      = "../modules/dynamodb"
  table_name                  = "${var.project}-tbl-products-read-${var.environment}"
  hash_key                    = "tenantId"
  range_key                   = "productId"
  deletion_protection_enabled = true
  tags                        = local.common_tags
}

# Collections — escritura (lambda-collections-v1). Ítems por tenant:
#   sk = COLLECTION#<uuid>  la colección con sus productos ({ productId, addedAt })
#                           en el mismo ítem (borrado lógico con deletedAt)
# El stream alimenta a la Lambda que publica collection.* en EventBridge.
module "dynamodb_collections_write" {
  source                        = "../modules/dynamodb"
  table_name                    = "${var.project}-tbl-collections-write-${var.environment}"
  hash_key                      = "tenantId"
  range_key                     = "sk"
  enable_point_in_time_recovery = true
  deletion_protection_enabled   = true
  stream_view_type              = "NEW_AND_OLD_IMAGES"
  tags                          = local.common_tags
}

# Collections — lectura (tienda pública). Misma forma que la tabla obsoleta; la
# escribe el consumidor de collection.* (lambda-users-products-v1).
module "dynamodb_collections_read" {
  source                      = "../modules/dynamodb"
  table_name                  = "${var.project}-tbl-collections-read-${var.environment}"
  hash_key                    = "tenantId"
  range_key                   = "collectionId"
  deletion_protection_enabled = true
  tags                        = local.common_tags
}

# ---- SQS (fallidos del stream de categories) ----
resource "aws_sqs_queue" "categories_stream_dlq" {
  name                      = "${var.project}-sqs-categories-stream-dlq-${var.environment}"
  message_retention_seconds = 1209600 # 14 días, el máximo
  sqs_managed_sse_enabled   = true
  tags                      = local.common_tags
}

# Sin acciones por ahora (no hay tema SNS de alertas): queda en ALARM en la
# consola de CloudWatch mientras haya lotes fallidos sin revisar.
resource "aws_cloudwatch_metric_alarm" "categories_stream_dlq" {
  alarm_name          = "${var.project}-alarm-categories-stream-dlq-${var.environment}"
  alarm_description   = "Hay lotes del stream de categories que no se pudieron publicar en EventBridge. Revisar la cola y reconciliar."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.categories_stream_dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  tags                = local.common_tags
}

# ---- SQS (fallidos del stream de tenants) ----
resource "aws_sqs_queue" "tenants_stream_dlq" {
  name                      = "${var.project}-sqs-tenants-stream-dlq-${var.environment}"
  message_retention_seconds = 1209600 # 14 días, el máximo
  sqs_managed_sse_enabled   = true
  tags                      = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "tenants_stream_dlq" {
  alarm_name          = "${var.project}-alarm-tenants-stream-dlq-${var.environment}"
  alarm_description   = "Hay lotes del stream de tenants que no se pudieron publicar en EventBridge. Revisar la cola y reconciliar."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.tenants_stream_dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  tags                = local.common_tags
}

# ---- SQS (fallidos del stream de products) ----
resource "aws_sqs_queue" "products_stream_dlq" {
  name                      = "${var.project}-sqs-products-stream-dlq-${var.environment}"
  message_retention_seconds = 1209600 # 14 días, el máximo
  sqs_managed_sse_enabled   = true
  tags                      = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "products_stream_dlq" {
  alarm_name          = "${var.project}-alarm-products-stream-dlq-${var.environment}"
  alarm_description   = "Hay lotes del stream de products que no se pudieron publicar en EventBridge. Revisar la cola y reconciliar."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.products_stream_dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  tags                = local.common_tags
}

# ---- SQS (fallidos del stream de collections) ----
resource "aws_sqs_queue" "collections_stream_dlq" {
  name                      = "${var.project}-sqs-collections-stream-dlq-${var.environment}"
  message_retention_seconds = 1209600 # 14 días, el máximo
  sqs_managed_sse_enabled   = true
  tags                      = local.common_tags
}

resource "aws_cloudwatch_metric_alarm" "collections_stream_dlq" {
  alarm_name          = "${var.project}-alarm-collections-stream-dlq-${var.environment}"
  alarm_description   = "Hay lotes del stream de collections que no se pudieron publicar en EventBridge. Revisar la cola y reconciliar."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = aws_sqs_queue.collections_stream_dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  tags                = local.common_tags
}

# ---- Cognito ----
module "cognito" {
  source                   = "../modules/cognito"
  name                     = "${var.project}-user-pool-${var.environment}"
  app_client_name          = "${var.project}-app-client-${var.environment}"
  oauth_callback_urls      = ["app-chapa-tu-venta://"]
  oauth_logout_urls        = ["app-chapa-tu-venta://"]
  oauth_identity_providers = ["COGNITO", "Google"]
  # Solo lo que escriben signUp (app) y el mapeo de Google. custom:id y
  # custom:tenantId quedan fuera: los asigna el backend con
  # AdminUpdateUserAttributes, que no depende de esta lista.
  write_attributes = ["email", "given_name", "family_name", "name"]
  tags             = local.common_tags
}

# Hosted UI (classic) domain, used for federated login (e.g. Google) via OAuth2 authorize/token endpoints.
resource "aws_cognito_user_pool_domain" "this" {
  domain       = "${var.project}-${var.environment}"
  user_pool_id = module.cognito.user_pool_id
}

resource "aws_cognito_identity_provider" "google" {
  user_pool_id  = module.cognito.user_pool_id
  provider_name = "Google"
  provider_type = "Google"

  provider_details = {
    client_id        = var.google_client_id
    client_secret    = var.google_client_secret
    authorize_scopes = "openid email profile"
  }

  attribute_mapping = {
    email       = "email"
    given_name  = "given_name"
    family_name = "family_name"
    username    = "sub"
  }
}

# NOTE: module.cognito's app client references the "Google" identity provider by
# literal name (via oauth_identity_providers), not by resource attribute, to avoid
# a dependency cycle (the identity provider itself depends on module.cognito's
# user_pool_id output). This is safe today because the Google identity provider
# already exists; a from-scratch environment recreation would need it applied first
# (e.g. via `terraform apply -target=aws_cognito_identity_provider.google` once).

# ---- EventBridge ----
resource "aws_cloudwatch_event_bus" "main" {
  name = "${var.project}-event-bus-${var.environment}"
  tags = local.common_tags
}

resource "aws_cloudwatch_event_rule" "products" {
  name           = "${var.project}-rule-products-${var.environment}"
  event_bus_name = aws_cloudwatch_event_bus.main.name
  state          = "ENABLED"

  event_pattern = jsonencode({
    source = ["${var.project}.products"]
  })

  tags = local.common_tags
}

resource "aws_cloudwatch_event_rule" "collections" {
  name           = "${var.project}-rule-collections-${var.environment}"
  event_bus_name = aws_cloudwatch_event_bus.main.name
  state          = "ENABLED"

  event_pattern = jsonencode({
    source = ["${var.project}.collections"]
  })

  tags = local.common_tags
}

# product.deleted → lambda-collections-v1 saca el producto de sus colecciones.
resource "aws_cloudwatch_event_rule" "collections_product_deleted" {
  name           = "${var.project}-rule-collections-product-deleted-${var.environment}"
  event_bus_name = aws_cloudwatch_event_bus.main.name
  state          = "ENABLED"

  event_pattern = jsonencode({
    source        = ["${var.project}.products"]
    "detail-type" = ["product.deleted"]
  })

  tags = local.common_tags
}

resource "aws_cloudwatch_event_rule" "categories" {
  name           = "${var.project}-rule-categories-${var.environment}"
  event_bus_name = aws_cloudwatch_event_bus.main.name
  state          = "ENABLED"

  event_pattern = jsonencode({
    source = ["${var.project}.categories"]
  })

  tags = local.common_tags
}

resource "aws_cloudwatch_event_rule" "tenants" {
  name           = "${var.project}-rule-tenants-${var.environment}"
  event_bus_name = aws_cloudwatch_event_bus.main.name
  state          = "ENABLED"

  event_pattern = jsonencode({
    source = ["${var.project}.tenants"]
  })

  tags = local.common_tags
}

module "secrets" {
  source      = "../modules/secrets"
  environment = var.environment
  app_name    = var.project
  tags        = local.common_tags

  string_parameters = {
    "iam/lambda-role-arn"                              = module.iam_lambda.role_arn
    "cognito/user-pool-id"                             = module.cognito.user_pool_id
    "cognito/app-client-id"                            = module.cognito.client_id
    "cognito/domain"                                   = aws_cognito_user_pool_domain.this.domain
    "s3/products-bucket-arn"                           = module.s3_products.bucket_arn
    "cdn/products-domain-name"                         = module.cloudfront_products.distribution_domain_name
    "cdn/products-distribution-id"                     = module.cloudfront_products.distribution_id
    "eventbridge/event-bus-arn"                        = aws_cloudwatch_event_bus.main.arn
    "eventbridge/rule-products-arn"                    = aws_cloudwatch_event_rule.products.arn
    "eventbridge/rule-collections-arn"                 = aws_cloudwatch_event_rule.collections.arn
    "eventbridge/rule-categories-arn"                  = aws_cloudwatch_event_rule.categories.arn
    "dynamodb/categories-write-stream-arn"             = module.dynamodb_categories_write.stream_arn
    "sqs/categories-stream-dlq-arn"                    = aws_sqs_queue.categories_stream_dlq.arn
    "cognito/user-pool-arn"                            = module.cognito.user_pool_arn
    "eventbridge/rule-tenants-arn"                     = aws_cloudwatch_event_rule.tenants.arn
    "dynamodb/tenants-write-stream-arn"                = module.dynamodb_tenants_write.stream_arn
    "sqs/tenants-stream-dlq-arn"                       = aws_sqs_queue.tenants_stream_dlq.arn
    "dynamodb/products-write-stream-arn"               = module.dynamodb_products_write.stream_arn
    "sqs/products-stream-dlq-arn"                      = aws_sqs_queue.products_stream_dlq.arn
    "dynamodb/collections-write-stream-arn"            = module.dynamodb_collections_write.stream_arn
    "sqs/collections-stream-dlq-arn"                   = aws_sqs_queue.collections_stream_dlq.arn
    "eventbridge/rule-collections-product-deleted-arn" = aws_cloudwatch_event_rule.collections_product_deleted.arn
  }
}

