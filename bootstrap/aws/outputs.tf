# =============================================================================
# bootstrap/aws — 출력값
# - 이 값들은 다른 루트·CI 설정에 옮겨 적는 용도 (apply 후 `terraform output` 으로 확인)
# - public 레포 규칙: 출력값(버킷 이름·ARN)을 PR·이슈·커밋에 붙여 넣지 않음
# =============================================================================

# envs/aws-prod 등 다른 루트의 `-backend-config="bucket=..."` 와
# GitHub 레포 변수 AWS_STATE_BUCKET 에 넣을 값
output "state_bucket_name" {
  description = "Terraform 원격 state S3 버킷 이름"
  value       = aws_s3_bucket.tfstate.bucket
}

# state 버킷 암호화 KMS 키. 다른 역할에 state 접근 권한을 줄 때 kms:Decrypt 대상
output "state_kms_key_arn" {
  description = "state 버킷을 암호화하는 KMS 키 ARN"
  value       = aws_kms_key.tfstate.arn
}

# 계정에 하나뿐인 GitHub OIDC 공급자. 이후 이미지 push 역할 등도 이 공급자를 신뢰 대상으로 씀
output "github_oidc_provider_arn" {
  description = "GitHub Actions OIDC 공급자 ARN"
  value       = aws_iam_openid_connect_provider.github.arn
}

# GitHub 레포 변수 AWS_CI_PLAN_ROLE_ARN 에 넣을 값 (plan.yml·drift.yml 이 맡는 역할)
output "ci_plan_role_arn" {
  description = "읽기 전용 CI plan IAM 역할 ARN"
  value       = aws_iam_role.ci_plan.arn
}
