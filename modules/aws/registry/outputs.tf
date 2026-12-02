# =============================================================================
# modules/aws/registry — 출력값
# - 앱 레포 CI(이미지 push)와 gitops(이미지 주소)에 넘길 값
# =============================================================================

# 레포 URL: <계정>.dkr.ecr.<리전>.amazonaws.com/vetcore/web 형식. gitops values 의 image.repository 값
output "repository_urls" {
  description = "ECR 레포 URL 맵 (web·was)"
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "repository_arns" {
  description = "ECR 레포 ARN 맵 (web·was)"
  value       = { for k, r in aws_ecr_repository.this : k => r.arn }
}

output "repository_names" {
  description = "ECR 레포 이름 맵 (web·was)"
  value       = { for k, r in aws_ecr_repository.this : k => r.name }
}

# 앱 레포 GitHub 변수(예: AWS_CI_PUSH_ROLE_ARN)에 넣어 aws-actions/configure-aws-credentials 의 role-to-assume 로 사용
output "ci_push_role_arn" {
  description = "GitHub Actions ECR push 역할 ARN"
  value       = aws_iam_role.ci_push.arn
}

output "ci_push_role_name" {
  description = "GitHub Actions ECR push 역할 이름"
  value       = aws_iam_role.ci_push.name
}
