terraform {
  # Fabric v61.0.0 requires Terraform >= 1.12.2 and google provider 8.x.
  required_version = ">= 1.12.2"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 8.12.0, < 9.0.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = ">= 8.12.0, < 9.0.0"
    }
  }
  # Stage 0 starts with local state (the bucket doesn't exist yet).
  # After the first apply, `make foundation-migrate-state` writes backend.tf
  # and moves this state into the GCS bucket created below.
}

provider "google" {}
provider "google-beta" {}
