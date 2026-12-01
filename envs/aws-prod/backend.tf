# =============================================================================
# envs/aws-prod — 원격 state 저장소 (S3 backend)
# - Partial backend: bucket 은 코드에 적지 않고 init 시 주입
#     terraform init -backend-config="bucket=<state 버킷>"
#   왜: public 레포에 계정과 연결된 버킷 이름을 남기지 않고, CI 는 레포 변수(vars.AWS_STATE_BUCKET)로 주입
# - key: 루트마다 다른 경로를 써서 bootstrap/aws 등 다른 루트의 state 와 섞이지 않게 함
# - encrypt = true: CMK 없이 S3 기본 암호화(SSE-S3, AES256, 무료)로 state 암호화
# - use_lockfile: DynamoDB 없이 S3 자체 잠금 파일(.tflock)로 동시 apply 방지 (Terraform 1.11+)
# - 검증 전용: terraform init -backend=false 로 state 접속 없이 validate 가능 (make validate)
# =============================================================================
terraform {
  backend "s3" {
    key          = "envs/aws-prod/terraform.tfstate"
    region       = "ap-northeast-2"
    encrypt      = true
    use_lockfile = true
  }
}
