variable "state_bucket" {
  description = "Terraform state bucket created by stage 0."
  type        = string
}

variable "app_image_tag" {
  description = "Tag of the Flask image pushed to Artifact Registry (see `make image`)."
  type        = string
  default     = "1.0.0"
}

variable "ingress_neg_name" {
  description = "Name of the standalone NEG GKE creates for the NGINX service. Stage 3 looks it up by this name."
  type        = string
  default     = "nginx-ingress-443"
}

variable "chart_versions" {
  description = "Pinned Helm chart versions."
  type = object({
    cert_manager  = string
    nginx_ingress = string
  })
  default = {
    cert_manager  = "v1.22.0"
    nginx_ingress = "2.9.2" # F5 NGINX Ingress Controller 5.8.2
  }
}
