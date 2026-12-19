variable "state_bucket" {
  description = "Terraform state bucket created by stage 0."
  type        = string
}

variable "cidrs" {
  description = "IP ranges of VPC B."
  type = object({
    nodes      = string # GKE node IPs, also hosts the internal LB forwarding rule
    pods       = string # secondary range: pod IPs (VPC-native cluster)
    services   = string # secondary range: ClusterIP services
    proxy_only = string # Envoy proxies of the regional internal Application LB
    psc_nat    = string # PSC source-NAT range for consumer connections
  })
  default = {
    nodes      = "10.10.0.0/24"
    pods       = "10.20.0.0/16"
    services   = "10.30.0.0/20"
    proxy_only = "10.10.2.0/23"
    psc_nat    = "10.10.4.0/24"
  }
}

variable "node_machine_type" {
  description = "Machine type of the GKE nodes."
  type        = string
  default     = "e2-standard-2"
}

variable "node_count" {
  description = "Min/max nodes of the autoscaled node pool."
  type = object({
    min = number
    max = number
  })
  default = {
    min = 2
    max = 3
  }
}

variable "deletion_protection" {
  description = "GKE deletion protection. Keep false for this demo so it can be torn down; set true in production."
  type        = bool
  default     = false
}
