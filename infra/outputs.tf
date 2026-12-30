output "lambda_role_arn" {
  description = "ARN of the Lambda execution role"
  value       = module.iam_lambda.role_arn
}

output "ssm_parameter_names" {
  description = "Map of parameter key → full SSM path"
  value       = module.secrets.parameter_names
}
output "customer_web_default_domain" {
  description = "Dominio de Amplify de la tienda pública, para probar antes de cambiar el DNS"
  value       = one(module.amplify_customer_web[*].default_domain)
}

output "customer_web_certificate_dns_record" {
  description = "CNAME de validación del certificado de la tienda pública (crearlo en Namecheap)"
  value       = one(module.amplify_customer_web[*].certificate_verification_dns_record)
}

output "customer_web_dns_records" {
  description = "CNAME del dominio y del comodín de la tienda pública hacia Amplify (crearlos en Namecheap)"
  value       = one(module.amplify_customer_web[*].sub_domain_dns_records)
}

output "seller_web_default_domain" {
  description = "Dominio de Amplify del panel de vendedores, para probar antes de crear el DNS"
  value       = one(module.amplify_seller_web[*].default_domain)
}

output "seller_web_certificate_dns_record" {
  description = "CNAME de validación del certificado del panel (crearlo en Namecheap)"
  value       = one(module.amplify_seller_web[*].certificate_verification_dns_record)
}

output "seller_web_dns_records" {
  description = "CNAME del dominio del panel hacia Amplify (crearlo en Namecheap)"
  value       = one(module.amplify_seller_web[*].sub_domain_dns_records)
}
