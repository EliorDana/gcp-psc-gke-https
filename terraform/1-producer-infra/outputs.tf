output "project_id" {
  description = "Producer project ID."
  value       = local.project_id
}

output "region" {
  description = "Region."
  value       = local.region
}

output "network_self_link" {
  description = "VPC B self link."
  value       = module.vpc.self_link
}

output "nodes_subnet_self_link" {
  description = "GKE nodes subnet (also hosts the internal LB forwarding rule)."
  value       = module.vpc.subnet_self_links["${local.region}/gke-nodes"]
}

output "psc_nat_subnet_self_link" {
  description = "PSC NAT subnet used by the service attachment."
  value       = module.vpc.subnets_psc["${local.region}/psc-nat"].self_link
}

output "proxy_only_cidr" {
  description = "Proxy-only subnet range."
  value       = var.cidrs.proxy_only
}

output "cluster_name" {
  description = "GKE cluster name."
  value       = module.gke.name
}

output "cluster_location" {
  description = "GKE cluster location."
  value       = module.gke.location
}

output "cluster_dns_endpoint" {
  description = "GKE control plane DNS endpoint (IAM-authorized)."
  value       = module.gke.dns_endpoint
}

output "node_zones" {
  description = "Zones where nodes (and therefore NEGs) exist."
  value       = [local.zone]
}

output "registry_url" {
  description = "Artifact Registry Docker repository URL."
  value       = module.registry.url
}
