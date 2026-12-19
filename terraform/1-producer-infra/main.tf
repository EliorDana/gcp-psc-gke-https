# Stage 1 - producer infrastructure (Project B / VPC B)
#
# VPC B with the three subnet types the design needs, Cloud NAT for egress
# from private nodes, least-privilege firewall, a dedicated node service
# account, an Artifact Registry repo, and a private GKE Standard cluster.

data "terraform_remote_state" "foundation" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket
    prefix = "0-foundation"
  }
}

locals {
  foundation = data.terraform_remote_state.foundation.outputs
  project_id = local.foundation.producer_project_id
  region     = local.foundation.region
  zone       = local.foundation.zone
  # Network tag on GKE nodes; firewall rules target it.
  node_tag = "gke-app-nodes"
}

################################################################################
# Network
################################################################################

module "vpc" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-vpc?ref=v61.0.0"
  project_id = local.project_id
  name       = "vpc-b"

  # Regular subnet: nodes (primary) + pods/services (secondary, VPC-native).
  # Private Google Access lets private nodes reach Google APIs (Artifact Registry, logging).
  subnets = [{
    name                  = "gke-nodes"
    region                = local.region
    ip_cidr_range         = var.cidrs.nodes
    enable_private_access = true
    secondary_ip_ranges = {
      pods     = { ip_cidr_range = var.cidrs.pods }
      services = { ip_cidr_range = var.cidrs.services }
    }
  }]

  # Proxy-only subnet: source IPs of the Envoy proxies that implement the
  # regional internal Application Load Balancer. Required for INTERNAL_MANAGED LBs.
  subnets_proxy_only = [{
    name          = "ilb-proxy-only"
    region        = local.region
    ip_cidr_range = var.cidrs.proxy_only
    active        = true
  }]

  # PSC NAT subnet: consumer traffic arriving through the service attachment is
  # source-NATed into this range, so consumer and producer IPs may overlap.
  subnets_psc = [{
    name          = "psc-nat"
    region        = local.region
    ip_cidr_range = var.cidrs.psc_nat
  }]
}

# Private nodes have no public IPs: Cloud NAT gives them outbound access
# (pulling public images such as NGINX and cert-manager).
module "nat" {
  source         = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-cloudnat?ref=v61.0.0"
  project_id     = local.project_id
  region         = local.region
  name           = "nat-b"
  router_network = module.vpc.name
  logging_filter = "ERRORS_ONLY"
}

# Least privilege: the convenience default rules (ssh/http/https from anywhere
# tagged) are disabled; only the two flows the design needs are allowed.
module "firewall" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-vpc-firewall?ref=v61.0.0"
  project_id = local.project_id
  network    = module.vpc.name
  default_rules_config = {
    disabled = true
  }
  ingress_rules = {
    allow-ilb-proxies-to-ingress = {
      description   = "Internal ALB Envoy proxies (proxy-only subnet) -> NGINX pods on 443."
      source_ranges = [var.cidrs.proxy_only]
      targets       = [local.node_tag]
      rules         = [{ protocol = "tcp", ports = ["443"] }]
    }
    allow-health-checks-to-ingress = {
      description   = "Google health checkers -> NGINX pods on 443."
      source_ranges = ["35.191.0.0/16", "130.211.0.0/22"]
      targets       = [local.node_tag]
      rules         = [{ protocol = "tcp", ports = ["443"] }]
    }
  }
}

################################################################################
# Identity and registry
################################################################################

# Dedicated node identity instead of the default compute SA (which has Editor).
# roles/container.defaultNodeServiceAccount = logging, monitoring, metadata writer.
module "gke_nodes_sa" {
  source       = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/iam-service-account?ref=v61.0.0"
  project_id   = local.project_id
  name         = "gke-nodes"
  display_name = "GKE node pool service account"
  iam_project_roles = {
    (local.project_id) = ["roles/container.defaultNodeServiceAccount"]
  }
}

# Private image registry. Nodes can only read it.
module "registry" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/artifact-registry?ref=v61.0.0"
  project_id = local.project_id
  location   = local.region
  name       = "apps"
  format     = { docker = { standard = {} } }
  iam = {
    "roles/artifactregistry.reader" = [module.gke_nodes_sa.iam_email]
  }
}

################################################################################
# GKE
################################################################################

module "gke" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/gke-cluster-standard?ref=v61.0.0"
  project_id = local.project_id
  name       = "gke-app"
  # Zonal to keep cost low (free-tier covers one zonal control plane).
  # Production: use the region for a regional (multi-zone) control plane.
  location = local.zone

  vpc_config = {
    network    = module.vpc.self_link
    subnetwork = module.vpc.subnet_self_links["${local.region}/gke-nodes"]
    secondary_range_names = {
      pods     = "pods"
      services = "services"
    }
  }

  # Private nodes (no public IPs). The control plane is reachable only through
  # its DNS endpoint, which is authorized by IAM; the IP endpoints are disabled
  # (ip_access = null), so there is no public IP to scan or allowlist.
  access_config = {
    dns_access = {
      allow_external_traffic = true
    }
    private_nodes = true
  }

  release_channel     = "REGULAR"
  deletion_protection = var.deletion_protection

  enable_features = {
    dataplane_v2      = true # eBPF networking + NetworkPolicy enforcement
    workload_identity = true # pods get IAM identities without node keys
    shielded_nodes    = true
    # Fabric defaults these to true; set deliberately:
    # Service.spec.externalIPs can hijack traffic (CVE-2020-8554), we don't use it.
    service_external_ips = false
    # FQDN network policies are not used here.
    fqdn_network_policy = false
  }

  node_config = {
    service_account = module.gke_nodes_sa.email
  }
}

module "nodepool" {
  source       = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/gke-nodepool?ref=v61.0.0"
  project_id   = local.project_id
  cluster_name = module.gke.name
  cluster_id   = module.gke.id
  location     = local.zone
  name         = "app-pool"
  tags         = [local.node_tag]

  service_account = {
    email        = module.gke_nodes_sa.email
    oauth_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  node_config = {
    machine_type = var.node_machine_type
    image_type   = "COS_CONTAINERD"
    boot_disk = {
      size_gb = 50
      type    = "pd-balanced"
    }
    gvnic                         = true
    workload_metadata_config_mode = "GKE_METADATA"
    shielded_instance_config = {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }
  }

  node_count = {
    initial = var.node_count.min
  }

  nodepool_config = {
    autoscaling = {
      min_node_count = var.node_count.min
      max_node_count = var.node_count.max
    }
    management = {
      auto_repair  = true
      auto_upgrade = true
    }
  }
}
