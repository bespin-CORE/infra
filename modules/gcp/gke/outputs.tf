# modules/aws/eks/outputs.tf 와 같은 이름 규칙 (cluster_* / *_node_pool_*)

output "cluster_name" {
  description = "GKE 클러스터 이름 (gcloud container clusters get-credentials)"
  value       = google_container_cluster.this.name
}

output "cluster_id" {
  value = google_container_cluster.this.id
}

output "cluster_location" {
  description = "클러스터 존 (get-credentials --zone)"
  value       = google_container_cluster.this.location
}

output "cluster_endpoint" {
  description = "컨트롤 플레인 엔드포인트 (enable_private_endpoint=true 면 내부 IP, 관리 VM 에서만 접근)"
  value       = google_container_cluster.this.endpoint
  sensitive   = true
}

output "cluster_ca_certificate" {
  value     = google_container_cluster.this.master_auth[0].cluster_ca_certificate
  sensitive = true
}

output "workload_identity_pool" {
  # 클러스터 속성에서 읽어 iam 모듈의 WI 바인딩이 클러스터 생성 뒤에 만들어지게 함
  # (풀 <project>.svc.id.goog 는 WI 를 켠 첫 클러스터가 생겨야 존재 → 먼저 바인딩하면 실패)
  description = "iam 모듈 Workload Identity 바인딩용 (serviceAccount:<pool>[<ns>/<ksa>])"
  value       = google_container_cluster.this.workload_identity_config[0].workload_pool
}

output "system_node_pool_name" {
  value = google_container_node_pool.system.name
}

output "app_node_pool_name" {
  value = google_container_node_pool.app.name
}
