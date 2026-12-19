output "ilb_address" {
  description = "Private IP of the internal Application LB."
  value       = module.ilb.address
}

output "service_attachment_id" {
  description = "PSC service attachment (the 'published service' consumers connect to)."
  value       = module.ilb.service_attachment_id
}

output "backend_service_name" {
  description = "Internal LB backend service, for `gcloud compute backend-services get-health`."
  value       = module.ilb.backend_service_names["default"]
}
