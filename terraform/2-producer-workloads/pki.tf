# Internal PKI for the private hops of the "HTTPS all the way" requirement.
#
#   hop 1  user  -> external LB : Google-managed public cert (stage 4)
#   hop 2  ext LB -> internal LB : leaf "ilb" below          (stage 3)
#   hop 3  int LB -> NGINX       : leaf "nginx-default" below + cert-manager cert
#   hop 4  NGINX  -> Flask       : cert-manager cert issued by this CA
#
# Google's load balancers encrypt to backends but do not validate backend
# certificates by default, so a private CA is sufficient for the internal hops.
# Trade-off: private keys live in Terraform state (bucket is private, versioned).
# Production alternative: Certificate Authority Service + Certificate Manager.

resource "tls_private_key" "ca" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem       = tls_private_key.ca.private_key_pem
  is_ca_certificate     = true
  validity_period_hours = 24 * 365
  subject {
    common_name  = "psc-demo internal root CA"
    organization = "psc-demo"
  }
  allowed_uses = ["cert_signing", "crl_signing", "digital_signature"]
}

locals {
  leaf_certs = {
    # Served by the internal Application LB (hop 2).
    ilb = {
      common_name = "app-ilb.internal"
      dns_names   = ["app-ilb.internal", local.foundation.edge_fqdn]
    }
    # NGINX default server: answers TLS when no SNI matches, including the
    # load balancer's HTTPS health checks to /nginx-health (hop 3).
    nginx-default = {
      common_name = "nginx-ingress.internal"
      dns_names   = ["nginx-ingress.internal"]
    }
  }
}

resource "tls_private_key" "leaf" {
  for_each    = local.leaf_certs
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "leaf" {
  for_each        = local.leaf_certs
  private_key_pem = tls_private_key.leaf[each.key].private_key_pem
  dns_names       = each.value.dns_names
  subject {
    common_name  = each.value.common_name
    organization = "psc-demo"
  }
}

resource "tls_locally_signed_cert" "leaf" {
  for_each              = local.leaf_certs
  cert_request_pem      = tls_cert_request.leaf[each.key].cert_request_pem
  ca_private_key_pem    = tls_private_key.ca.private_key_pem
  ca_cert_pem           = tls_self_signed_cert.ca.cert_pem
  validity_period_hours = 24 * 90
  # Re-issued by the next apply once less than 30 days remain.
  early_renewal_hours = 24 * 30
  allowed_uses        = ["digital_signature", "key_encipherment", "server_auth"]
}
