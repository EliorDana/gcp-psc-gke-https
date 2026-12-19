variable "state_bucket" {
  description = "Terraform state bucket created by stage 0."
  type        = string
}

variable "consumer_connection_limit" {
  description = "Max PSC endpoints/NEGs the consumer project may connect to the service attachment."
  type        = number
  default     = 10
}
