terraform {
  required_version = ">= 1.12.2"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 8.12.0, < 9.0.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
  }
  backend "gcs" {}
}

provider "google" {}

# The cluster is created in stage 1, never in this root: configuring the
# kubernetes/helm providers from a resource created in the same root is a
# known anti-pattern (providers are configured before resources exist).
data "google_client_config" "current" {}

provider "kubernetes" {
  # DNS endpoint: TLS cert is publicly trusted, auth is the caller's IAM token.
  host  = "https://${local.infra.cluster_dns_endpoint}"
  token = data.google_client_config.current.access_token
}

provider "helm" {
  kubernetes = {
    host  = "https://${local.infra.cluster_dns_endpoint}"
    token = data.google_client_config.current.access_token
  }
}
