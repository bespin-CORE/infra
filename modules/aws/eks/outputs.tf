# =============================================================================
# modules/aws/eks/outputs.tf — 클러스터 정보·Karpenter 큐 출력 (pod-identity 모듈과 루트로 전달)
# =============================================================================

output "cluster_name" {
  description = "Pod Identity 연결이 eks-pod-identity-agent 애드온 뒤에 만들어지도록 애드온 생성 후 전달"
  value       = aws_eks_cluster.this.name
  depends_on  = [aws_eks_addon.pod_identity_agent]
}

output "cluster_arn" {
  value = aws_eks_cluster.this.arn
}

output "cluster_endpoint" {
  value = aws_eks_cluster.this.endpoint
}

output "cluster_certificate_authority_data" {
  value = aws_eks_cluster.this.certificate_authority[0].data
}

output "cluster_security_group_id" {
  description = "EKS가 만든 클러스터 SG (노드·파드에 붙음. db/cache SG 인바운드 허용 대상)"
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "system_node_group_id" {
  value = aws_eks_node_group.system.id
}

output "karpenter_interruption_queue_arn" {
  value = aws_sqs_queue.karpenter.arn
}

output "karpenter_interruption_queue_name" {
  description = "Karpenter Helm settings.interruptionQueue 에 넣을 값"
  value       = aws_sqs_queue.karpenter.name
}

output "application_log_group_name" {
  description = "앱 로그 그룹 (gitops Fluent Bit values 의 logGroupName)"
  value       = aws_cloudwatch_log_group.application.name
}

output "application_log_group_arn" {
  description = "pod-identity 모듈 fluent_bit 정책 대상"
  value       = aws_cloudwatch_log_group.application.arn
}

output "ebs_csi_role_arn" {
  description = "aws-ebs-csi-driver 애드온 Pod Identity 역할"
  value       = aws_iam_role.ebs_csi.arn
}
