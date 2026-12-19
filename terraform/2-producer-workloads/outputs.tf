output "ingress_neg_name" {
  description = "Name of the standalone NEG fronting the NGINX pods."
  value       = var.ingress_neg_name
}

output "ilb_certificate_pem" {
  description = "Certificate served by the internal Application LB."
  value       = tls_locally_signed_cert.leaf["ilb"].cert_pem
}

output "ilb_private_key_pem" {
  description = "Private key of the internal Application LB certificate."
  value       = tls_private_key.leaf["ilb"].private_key_pem
  sensitive   = true
}

output "internal_ca_pem" {
  description = "Internal root CA certificate (use with curl --cacert for internal tests)."
  value       = tls_self_signed_cert.ca.cert_pem
}
