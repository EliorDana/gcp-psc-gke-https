# Stage 4 - consumer edge (Project A / VPC A)
#
# external user -> Cloud Armor -> global external Application LB (HTTPS)
#               -> PSC NEG -> service attachment in Project B

data "terraform_remote_state" "foundation" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "0-foundation"
  }
}

data "terraform_remote_state" "publish" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "3-producer-publish"
  }
}

locals {
  foundation = data.terraform_remote_state.foundation.outputs
  publish    = data.terraform_remote_state.publish.outputs
  project_id = local.foundation.consumer_project_id
  region     = local.foundation.region
  edge_ip    = local.foundation.edge_address
  edge_fqdn  = local.foundation.edge_fqdn
  # Preconfigured WAF rule sets (OWASP ModSecurity CRS 3.3), blocked with 403.
  waf_rules = {
    sqli             = 1000
    xss              = 1001
    lfi              = 1002
    rfi              = 1003
    rce              = 1004
    scannerdetection = 1005
    protocolattack   = 1006
    sessionfixation  = 1007
  }
}

################################################################################
# VPC A
################################################################################

# The PSC NEG takes its consumer-side endpoint IP from this subnet. It must be
# in the same region as the service attachment. VPC A is never peered with VPC B.
module "vpc" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-vpc?ref=v61.0.0"
  project_id = local.project_id
  name       = "vpc-a"
  subnets = [{
    name          = "psc-backends"
    region        = local.region
    ip_cidr_range = var.psc_subnet_cidr
  }]
}

################################################################################
# Cloud Armor
################################################################################

module "cloud_armor" {
  source    = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-cloud-armor?ref=v61.0.0"
  parent_id = { project_id = local.project_id }
  name      = "edge-waf"
  # Default allow; the rules below deny what is malicious or abusive.
  default_rule_config = {
    action = "allow"
  }
  advanced_options_config = {
    json_parsing = "STANDARD" # inspect JSON bodies field by field
    log_level    = "VERBOSE"  # log which WAF signature matched
  }
  rules = merge(
    {
      for name, priority in local.waf_rules : "owasp-${name}" => {
        priority = priority
        action   = "deny(403)"
        match = {
          expression = "evaluatePreconfiguredWaf('${name}-v33-stable', {'sensitivity': 1})"
        }
      }
    },
    {
      per-ip-rate-limit = {
        priority = 2000
        action   = "throttle"
        match = {
          src_ip_ranges = ["*"]
        }
        rate_limit_options = {
          exceed_action  = "deny(429)"
          enforce_on_key = "IP"
          rate_limit_threshold = {
            count        = var.rate_limit.count
            interval_sec = var.rate_limit.interval_sec
          }
        }
      }
    }
  )
}

################################################################################
# Global external Application Load Balancer
################################################################################

# Fallback edge certificate, only created when edge_certificate_mode = "self-signed".
resource "tls_private_key" "edge" {
  count       = var.edge_certificate_mode == "self-signed" ? 1 : 0
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "edge" {
  count                 = var.edge_certificate_mode == "self-signed" ? 1 : 0
  private_key_pem       = tls_private_key.edge[0].private_key_pem
  dns_names             = [local.edge_fqdn]
  validity_period_hours = 24 * 90
  subject {
    common_name = local.edge_fqdn
  }
  allowed_uses = ["digital_signature", "key_encipherment", "server_auth"]
}

module "xlb" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-lb-app-ext?ref=v61.0.0"
  project_id = local.project_id
  name       = "edge-xlb"
  # Global external ALB (EXTERNAL_MANAGED, Envoy-based). The classic ALB
  # cannot use PSC NEGs that target published services.
  use_classic_version = false
  protocol            = "HTTPS"

  forwarding_rules_config = {
    "" = {
      address = local.edge_ip
    }
  }

  # Hop 1: Google-managed, publicly trusted, auto-renewed certificate
  # (or the self-signed fallback, see var.edge_certificate_mode).
  ssl_certificates = (
    var.edge_certificate_mode == "managed"
    ? {
      create_configs = {}
      managed_configs = {
        default = { domains = [local.edge_fqdn] }
      }
    }
    : {
      create_configs = {
        default = {
          certificate = tls_self_signed_cert.edge[0].cert_pem
          private_key = tls_private_key.edge[0].private_key_pem
        }
      }
      managed_configs = {}
    }
  )
  https_proxy_config = {
    ssl_policy_config = {
      profile         = "MODERN"
      min_tls_version = "TLS_1_2"
    }
  }

  backend_service_configs = {
    default = {
      backends        = [{ group = "psc-app" }]
      health_checks   = []      # PSC NEG backends don't support health checks
      protocol        = "HTTPS" # hop 2 is TLS to the internal LB
      port_name       = ""
      security_policy = module.cloud_armor.id
      log_config = {
        enable      = true
        sample_rate = 1
      }
    }
  }
  health_check_configs = {}

  neg_configs = {
    psc-app = {
      psc = {
        region         = local.region
        target_service = local.publish.service_attachment_id
        network        = module.vpc.self_link
        subnetwork     = module.vpc.subnet_self_links["${local.region}/psc-backends"]
      }
    }
  }
}

# Port 80 only redirects to HTTPS (shares the same reserved IP).
module "xlb_redirect" {
  source              = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-lb-app-ext?ref=v61.0.0"
  project_id          = local.project_id
  name                = "edge-xlb-redirect"
  use_classic_version = false
  forwarding_rules_config = {
    "" = {
      address = local.edge_ip
    }
  }
  health_check_configs = {}
  urlmap_config = {
    description = "HTTP -> HTTPS redirect for edge-xlb."
    default_url_redirect = {
      https         = true
      response_code = "MOVED_PERMANENTLY_DEFAULT"
    }
  }
}
