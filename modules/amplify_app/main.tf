# App de Amplify Hosting con render en servidor (Next.js SSR), una rama
# conectada al repo y un dominio propio, con comodín (*.<dominio>) si cada
# tienda usa un subdominio. El build lo define amplify.yml del repo.

# Rol con el que Amplify escribe los logs del servidor (SSR) en CloudWatch.
resource "aws_iam_role" "service" {
  name = "${var.name}-amplify-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "amplify.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "ssr_logs" {
  name = "ssr-logs"
  role = aws_iam_role.service.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:DescribeLogGroups"]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
        ]
        Resource = "arn:aws:logs:*:*:log-group:/aws/amplify/*"
      },
    ]
  })
}

resource "aws_amplify_app" "this" {
  name                 = var.name
  repository           = var.repository
  platform             = "WEB_COMPUTE"
  iam_service_role_arn = aws_iam_role.service.arn

  # Token de GitHub: Amplify lo usa una sola vez, al crear la app, para
  # registrar el webhook y la deploy key del repo; no lo guarda.
  access_token = var.github_access_token

  environment_variables = var.environment_variables

  tags = var.tags

  lifecycle {
    ignore_changes = [access_token]
  }
}

resource "aws_amplify_branch" "this" {
  app_id            = aws_amplify_app.this.id
  branch_name       = var.branch_name
  stage             = var.stage
  framework         = "Next.js - SSR"
  enable_auto_build = true

  tags = var.tags
}

resource "aws_amplify_domain_association" "this" {
  app_id      = aws_amplify_app.this.id
  domain_name = var.domain_name

  # El DNS está fuera de AWS (Namecheap): los registros se crean a mano con
  # los valores de los outputs, así que el apply no espera la verificación.
  wait_for_verification = false

  certificate_settings {
    type = "AMPLIFY_MANAGED"
  }

  # El dominio mismo (prefijo vacío) y, si se pide, el comodín.
  sub_domain {
    branch_name = aws_amplify_branch.this.branch_name
    prefix      = ""
  }

  dynamic "sub_domain" {
    for_each = var.wildcard_domain ? ["*"] : []
    content {
      branch_name = aws_amplify_branch.this.branch_name
      prefix      = sub_domain.value
    }
  }
}
