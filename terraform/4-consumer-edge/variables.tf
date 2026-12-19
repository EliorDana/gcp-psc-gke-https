variable "state_bucket" {
  description = "Terraform state bucket created by stage 0."
  type        = string
}

variable "psc_subnet_cidr" {
  description = "VPC A subnet the PSC NEG allocates its consumer endpoint IP from."
  type        = string
  default     = "10.100.0.0/24"
}

variable "rate_limit" {
  description = "Per-client-IP request budget enforced by Cloud Armor."
  type = object({
    count        = number
    interval_sec = number
  })
  default = {
    count        = 100
    interval_sec = 60
  }
}

variable "edge_certificate_mode" {
  description = <<-EOT
    "managed": Google-managed, publicly trusted certificate for the sslip.io name (default).
    "self-signed": fallback if managed issuance for the shared sslip.io domain stalls;
    TLS still terminates at the edge, but clients need -k / the cert to trust it.
  EOT
  type        = string
  default     = "managed"
  validation {
    condition     = contains(["managed", "self-signed"], var.edge_certificate_mode)
    error_message = "edge_certificate_mode must be 'managed' or 'self-signed'."
  }
}
