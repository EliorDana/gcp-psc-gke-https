terraform {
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
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
  }
  # Partial config: bucket and prefix are passed by the Makefile at init time.
  backend "gcs" {}
}

provider "google" {}
provider "google-beta" {}
