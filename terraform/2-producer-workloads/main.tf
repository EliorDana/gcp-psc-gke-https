# Stage 2 - producer workloads (inside GKE)
#
#   cert-manager            issues/renews in-cluster certs from the internal CA
#   internal-ca-issuer      ClusterIssuer backed by the Terraform CA (pki.tf)
#   F5 NGINX Ingress        the "Nginx Ingress" box; exposed as a standalone NEG
#   flask-app               the "Some App" box; serves TLS itself
#
# Why F5 NGINX Ingress and not kubernetes/ingress-nginx: the community
# ingress-nginx project was retired in March 2026 (no more security fixes).

data "terraform_remote_state" "foundation" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "0-foundation"
  }
}

data "terraform_remote_state" "infra" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "1-producer-infra"
  }
}

locals {
  foundation = data.terraform_remote_state.foundation.outputs
  infra      = data.terraform_remote_state.infra.outputs
  charts_dir = "${path.module}/../../k8s/charts"
  namespaces = {
    # Pod Security Admission: the app runs under "restricted"; NGINX needs
    # NET_BIND_SERVICE for :443, which "baseline" allows.
    app           = "restricted"
    nginx-ingress = "baseline"
  }
}

resource "kubernetes_namespace_v1" "ns" {
  for_each = local.namespaces
  metadata {
    name = each.key
    labels = {
      "pod-security.kubernetes.io/enforce" = each.value
      "pod-security.kubernetes.io/warn"    = "restricted"
    }
  }
}

################################################################################
# cert-manager + internal CA issuer
################################################################################

resource "helm_release" "cert_manager" {
  name             = "cert-manager"
  repository       = "oci://quay.io/jetstack/charts"
  chart            = "cert-manager"
  version          = var.chart_versions.cert_manager
  namespace        = "cert-manager"
  create_namespace = true
  values = [yamlencode({
    crds = { enabled = true }
  })]
}

resource "kubernetes_secret_v1" "internal_ca" {
  metadata {
    name      = "internal-ca"
    namespace = "cert-manager"
  }
  type = "kubernetes.io/tls"
  data = {
    "tls.crt" = tls_self_signed_cert.ca.cert_pem
    "tls.key" = tls_private_key.ca.private_key_pem
  }
  depends_on = [helm_release.cert_manager]
}

# A local chart (not kubernetes_manifest) because the ClusterIssuer CRD only
# exists after cert-manager is installed; kubernetes_manifest needs the CRD at plan time.
resource "helm_release" "internal_ca_issuer" {
  name      = "internal-ca-issuer"
  chart     = "${local.charts_dir}/internal-ca-issuer"
  namespace = "cert-manager"
  values = [yamlencode({
    name       = "internal-ca"
    secretName = kubernetes_secret_v1.internal_ca.metadata[0].name
  })]
}

################################################################################
# F5 NGINX Ingress Controller
################################################################################

resource "helm_release" "nginx_ingress" {
  name       = "nginx-ingress"
  repository = "oci://ghcr.io/nginx/charts"
  chart      = "nginx-ingress"
  version    = var.chart_versions.nginx_ingress
  namespace  = kubernetes_namespace_v1.ns["nginx-ingress"].metadata[0].name
  values = [yamlencode({
    controller = {
      replicaCount = 2
      ingressClass = {
        name                = "nginx"
        create              = true
        setAsDefaultIngress = false
      }
      # Cert for the default server (TLS without a matching SNI, health checks).
      defaultTLS = {
        cert = base64encode(tls_locally_signed_cert.leaf["nginx-default"].cert_pem)
        key  = base64encode(tls_private_key.leaf["nginx-default"].private_key_pem)
      }
      # Adds GET /nginx-health -> 200 on the default server, used by the internal LB health check.
      healthStatus        = true
      enableSnippets      = false # snippets allow arbitrary NGINX config injection
      reportIngressStatus = { enable = false }
      telemetryReporting  = { enable = false }
      resources = {
        requests = { cpu = "100m", memory = "128Mi" }
        limits   = { memory = "256Mi" }
      }
      podDisruptionBudget = {
        enabled      = true
        minAvailable = 1
      }
      affinity = {
        podAntiAffinity = {
          preferredDuringSchedulingIgnoredDuringExecution = [{
            weight = 100
            podAffinityTerm = {
              topologyKey = "kubernetes.io/hostname"
              labelSelector = {
                matchLabels = {
                  "app.kubernetes.io/name"     = "nginx-ingress"
                  "app.kubernetes.io/instance" = "nginx-ingress"
                }
              }
            }
          }]
        }
      }
      service = {
        # ClusterIP: GKE must not create its own load balancer. Our Terraform-
        # managed internal ALB reaches the pods directly through a standalone NEG.
        type      = "ClusterIP"
        httpPort  = { enable = false } # HTTPS only
        httpsPort = { enable = true, port = 443, targetPort = 443 }
        annotations = {
          # Standalone (zonal) NEG with a fixed name: endpoints = NGINX pod IPs:443.
          "cloud.google.com/neg" = jsonencode({
            exposed_ports = { "443" = { name = var.ingress_neg_name } }
          })
        }
      }
    }
  })]
  depends_on = [helm_release.cert_manager]
}

################################################################################
# Flask app
################################################################################

resource "helm_release" "app" {
  name      = "flask-app"
  chart     = "${local.charts_dir}/flask-app"
  namespace = kubernetes_namespace_v1.ns["app"].metadata[0].name
  values = [yamlencode({
    image = {
      repository = "${local.infra.registry_url}/flask-app"
      tag        = var.app_image_tag
    }
    host             = local.foundation.edge_fqdn
    clusterIssuer    = "internal-ca"
    ingressClassName = "nginx"
    ingressNamespace = kubernetes_namespace_v1.ns["nginx-ingress"].metadata[0].name
  })]
  depends_on = [helm_release.internal_ca_issuer, helm_release.nginx_ingress]
}
