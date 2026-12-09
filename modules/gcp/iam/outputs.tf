output "gke_node_sa_email" {
  description = "GKE 노드 SA 이메일 (module.gke node_service_account_email)"
  value       = google_service_account.gke_node.email
}

output "eso_sa_email" {
  description = "ESO SA 이메일 (gitops platform/gcp/eso values 의 iam.gke.io/gcp-service-account 와 같아야 함)"
  value       = google_service_account.eso.email
}
