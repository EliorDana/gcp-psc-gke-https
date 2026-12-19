output "url" {
  description = "Public URL of the app."
  value       = "https://${local.edge_fqdn}/"
}

output "edge_ip" {
  description = "Public IP of the global external Application LB."
  value       = local.edge_ip
}

output "cloud_armor_policy" {
  description = "Cloud Armor security policy name."
  value       = module.cloud_armor.name
}

output "psc_neg_id" {
  description = "PSC NEG (consumer side of the PSC connection)."
  value       = module.xlb.psc_neg_ids["psc-app"]
}
