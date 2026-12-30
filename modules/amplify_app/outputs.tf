output "app_id" {
  value = aws_amplify_app.this.id
}

output "default_domain" {
  description = "Dominio de Amplify (<rama>.<id>.amplifyapp.com) para probar sin el dominio propio"
  value       = "${aws_amplify_branch.this.branch_name}.${aws_amplify_app.this.default_domain}"
}

output "certificate_verification_dns_record" {
  description = "CNAME para validar el certificado (crearlo en el DNS)"
  value       = aws_amplify_domain_association.this.certificate_verification_dns_record
}

output "sub_domain_dns_records" {
  description = "CNAME del dominio (y del comodín, si tiene) hacia Amplify (crearlos en el DNS)"
  value       = [for s in aws_amplify_domain_association.this.sub_domain : s.dns_record]
}
