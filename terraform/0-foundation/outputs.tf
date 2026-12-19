output "consumer_project_id" {
  description = "Project A (consumer / edge)."
  value       = module.project_consumer.project_id
}

output "consumer_project_number" {
  description = "Project A number."
  value       = module.project_consumer.number
}

output "producer_project_id" {
  description = "Project B (producer / app)."
  value       = module.project_producer.project_id
}

output "producer_project_number" {
  description = "Project B number."
  value       = module.project_producer.number
}

output "state_bucket" {
  description = "GCS bucket holding Terraform state for every stage."
  value       = module.state_bucket.name
}

output "region" {
  description = "Region used by every stage."
  value       = var.region
}

output "zone" {
  description = "Zone used by the GKE cluster."
  value       = var.zone
}

output "edge_address" {
  description = "Reserved public IP of the external load balancer."
  value       = module.edge_address.global_addresses["edge-xlb"].address
}

output "edge_address_id" {
  description = "Self link of the reserved public IP."
  value       = module.edge_address.global_addresses["edge-xlb"].self_link
}

output "edge_fqdn" {
  description = "Public hostname (sslip.io) served by the external load balancer."
  value       = local.edge_fqdn
}
