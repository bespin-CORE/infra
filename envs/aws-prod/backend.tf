# =============================================================================
# envs/aws-prod — 원격 state 저장소 (S3 backend)
# - Partial backend: bucket 은 코드에 적지 않고 init 시 주입
#     terraform init -backend-config="bucket=<state 버킷>"
#   왜: public 레포에 계정과 연결된 버킷 이름을 남기지 않고, CI 는 레포 변수(vars.AWS_STATE_BUCKET)로 주입
# - key: 루트마다 다른 경로를 써서 bootstrap/aws 등 다른 루트의 state 와 섞이지 않게 함
# - encrypt 미지정: state 는 버킷 기본 SSE-KMS 로 암호화 (state 에는 리소스 속성이 평문으로 담길 수 있음)
# - use_lockfile: DynamoDB 없이 S3 자체 잠금 파일(.tflock)로 동시 apply 방지 (Terraform 1.11+)
# - 검증 전용: terraform init -backend=false 로 state 접속 없이 validate 가능 (make validate)
# =============================================================================
# [encrypt 를 일부러 쓰지 않는 이유 — SSE-KMS 유지]
# - kms_key_id 없이 encrypt = true 를 넣으면 Terraform 이 업로드 때 AES256(SSE-S3) 헤더를 강제해
#   버킷 기본 암호화(SSE-KMS, bootstrap/aws 가 만든 KMS 키)를 덮어씀
# - encrypt 를 생략하면 S3 버킷 기본 암호화가 자동 적용돼 state·.tflock 모두 우리 KMS 키로 암호화됨
terraform {
  backend "s3" {
    key          = "envs/aws-prod/terraform.tfstate"
    region       = "ap-northeast-2"
    use_lockfile = true
  }
}
