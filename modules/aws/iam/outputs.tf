# =============================================================================
# modules/aws/iam/outputs.tf — IAM 역할 ARN·이름 출력 (eks, pod-identity 모듈과 gitops 로 전달)
# =============================================================================

# 역할 ARN은 정책 연결이 끝난 뒤 넘깁니다.
# (클러스터·노드 그룹이 권한 없는 역할로 먼저 만들어져 실패하는 것 방지)

output "eks_cluster_role_arn" {
  value      = aws_iam_role.eks_cluster.arn
  depends_on = [aws_iam_role_policy_attachment.eks_cluster]
}

output "eks_node_role_arn" {
  value      = aws_iam_role.eks_node.arn
  depends_on = [aws_iam_role_policy_attachment.eks_node]
}

output "karpenter_node_role_arn" {
  value      = aws_iam_role.karpenter_node.arn
  depends_on = [aws_iam_role_policy_attachment.karpenter_node]
}

output "karpenter_node_role_name" {
  description = "gitops EC2NodeClass.spec.role 에 넣을 값"
  value       = aws_iam_role.karpenter_node.name
}
