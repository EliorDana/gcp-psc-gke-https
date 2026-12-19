# Stage 3 - publish the app (Project B)
#
# Regional internal Application Load Balancer (HTTPS) in front of the NGINX
# pods, and a Private Service Connect service attachment that publishes it to
# Project A. This is a separate stage because its backends (the standalone NEG)
# only exist after stage 2 deployed NGINX and the GKE NEG controller created them.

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

data "terraform_remote_state" "workloads" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "2-producer-workloads"
  }
}

locals {
  foundation = data.terraform_remote_state.foundation.outputs
  infra      = data.terraform_remote_state.infra.outputs
  workloads  = data.terraform_remote_state.workloads.outputs
  project_id = local.infra.project_id
  region     = local.infra.region
}

# One zonal NEG per zone that runs nodes, all with the same name.
data "google_compute_network_endpoint_group" "ingress" {
  for_each = toset(local.infra.node_zones)
  project  = local.project_id
  zone     = each.key
  name     = local.workloads.ingress_neg_name
}

module "ilb" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-lb-app-int?ref=v61.0.0"
  project_id = local.project_id
  region     = local.region
  name       = "app-ilb"
  protocol   = "HTTPS"
  ports      = ["443"]

  # Required: a global external ALB consumer reaches the producer through
  # PSC from Google's global edge, so the forwarding rule must accept clients
  # from any region. Must be set before the service attachment is created.
  global_access = true

  vpc_config = {
    network    = local.infra.network_self_link
    subnetwork = local.infra.nodes_subnet_self_link
  }

  # Hop 2 (external LB -> internal LB) is TLS: the internal LB presents this cert.
  ssl_certificates = {
    create_configs = {
      default = {
        certificate = local.workloads.ilb_certificate_pem
        private_key = local.workloads.ilb_private_key_pem
      }
    }
  }
  https_proxy_config = {
    ssl_policy_config = {
      profile         = "MODERN"
      min_tls_version = "TLS_1_2"
    }
  }

  backend_service_configs = {
    default = {
      # Hop 3 (internal LB -> NGINX) is TLS too.
      protocol = "HTTPS"
      backends = [
        for neg in data.google_compute_network_endpoint_group.ingress : {
          group          = neg.id
          balancing_mode = "RATE" # NEGs don't support UTILIZATION
          max_rate       = { per_endpoint = 100 }
        }
      ]
      log_config = {
        enable      = true
        sample_rate = 1
      }
    }
  }

  # HTTPS health check against NGINX's /nginx-health on the pod port.
  health_check_configs = {
    default = {
      is_regional    = true
      enable_logging = true
      https = {
        port               = 443
        port_specification = "USE_FIXED_PORT"
        request_path       = "/nginx-health"
      }
    }
  }

  # PSC producer side. ACCEPT_MANUAL (automatic_connection = false) + an
  # explicit accept list: only Project A can connect, nobody else.
  service_attachment = {
    nat_subnets          = [local.infra.psc_nat_subnet_self_link]
    automatic_connection = false
    consumer_accept_lists = {
      (local.foundation.consumer_project_id) = tostring(var.consumer_connection_limit)
    }
    description = "Publishes the internal ALB of Project B to Project A."
  }
}
