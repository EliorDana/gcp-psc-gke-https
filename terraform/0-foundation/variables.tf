variable "billing_account" {
  description = "Billing account ID linked to both projects (format XXXXXX-XXXXXX-XXXXXX)."
  type        = string
}

variable "prefix" {
  description = "Short unique prefix for project IDs and global names, e.g. 'psc-demo-7k2'. Project IDs must be globally unique."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{3,17}[a-z0-9]$", var.prefix))
    error_message = "Prefix must be 5-19 chars, lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "parent" {
  description = "Optional parent folder/organization ('folders/123' or 'organizations/123'). Null creates projects with no organization."
  type        = string
  default     = null
}

variable "region" {
  description = "Region for all regional resources (PSC requires producer and consumer NEG in the same region)."
  type        = string
  default     = "europe-west1"
}

variable "zone" {
  description = "Zone for the (zonal) GKE cluster and its node pool."
  type        = string
  default     = "europe-west1-b"
}

variable "labels" {
  description = "Labels applied to the projects."
  type        = map(string)
  default = {
    environment = "demo"
    managed-by  = "terraform"
  }
}
