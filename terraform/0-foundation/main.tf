# Stage 0 - foundation
#
# Creates the two projects from the diagram, the Terraform state bucket, and
# reserves the public edge IP (its sslip.io hostname is needed by the
# producer's Ingress before the consumer stage runs).

locals {
  # https://sslip.io resolves "<a>-<b>-<c>-<d>.sslip.io" to a.b.c.d, which gives
  # us a real public DNS name (and therefore a Google-managed certificate)
  # without owning a domain.
  edge_fqdn = "${replace(module.edge_address.global_addresses["edge-xlb"].address, ".", "-")}.sslip.io"
}

# Project A - consumer: Cloud Armor + global external Application LB.
module "project_consumer" {
  source           = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/project?ref=v61.0.0"
  billing_account  = var.billing_account
  parent           = var.parent
  prefix           = var.prefix
  name             = "consumer"
  descriptive_name = "Project A - consumer edge"
  labels           = merge(var.labels, { role = "consumer" })
  # CIS: strip the Editor role from the default compute service account.
  default_service_account = "deprivilege"
  services = [
    "cloudresourcemanager.googleapis.com",
    "compute.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
  ]
}

# Project B - producer: internal Application LB, PSC service attachment, GKE.
module "project_producer" {
  source                  = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/project?ref=v61.0.0"
  billing_account         = var.billing_account
  parent                  = var.parent
  prefix                  = var.prefix
  name                    = "producer"
  descriptive_name        = "Project B - producer app"
  labels                  = merge(var.labels, { role = "producer" })
  default_service_account = "deprivilege"
  services = [
    "artifactregistry.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "compute.googleapis.com",
    "container.googleapis.com",
    "iam.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "storage.googleapis.com",
  ]
}

# Remote state for all stages. Versioned so a bad apply can be rolled back,
# uniform access + public access prevention so it can never be made public.
module "state_bucket" {
  source                      = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/gcs?ref=v61.0.0"
  project_id                  = module.project_producer.project_id
  prefix                      = var.prefix
  name                        = "tfstate"
  location                    = var.region
  versioning                  = true
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  labels                      = var.labels
}

# Public anycast IP of the external load balancer (Project A).
module "edge_address" {
  source     = "git::https://github.com/GoogleCloudPlatform/cloud-foundation-fabric.git//modules/net-address?ref=v61.0.0"
  project_id = module.project_consumer.project_id
  global_addresses = {
    "edge-xlb" = {
      description = "Public IP of the global external Application Load Balancer."
    }
  }
}
