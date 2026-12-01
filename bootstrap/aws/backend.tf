# =============================================================================
# bootstrap/aws — 원격 state 설정 (partial backend)
# - 무엇: 이 루트 자신의 state 를 (이 루트가 만드는) S3 버킷에 저장
# - bucket 을 비워 둔 이유: 버킷 이름은 계정·이름 충돌 여부(state_bucket_suffix)에 따라 달라지므로
#   코드에 적지 않고 `terraform init -backend-config="bucket=<state 버킷>"` 으로 주입
# - use_lockfile = true: S3 네이티브 잠금(.tflock 파일) 사용 → DynamoDB 잠금 테이블 불필요
#
# [닭-달걀 문제: 계정당 최초 1회만 사람이 수동 진행]
#   1) 버킷이 아직 없으므로 아래 backend 블록을 임시로 주석 처리
#   2) 로컬 state 로 terraform apply → state 버킷·KMS 키·OIDC·CI 역할 생성
#   3) 주석을 원복하고 `terraform init -migrate-state -backend-config="bucket=<state 버킷>"` 로 이관
#   4) 로컬 terraform.tfstate* 파일 삭제 (커밋 금지, .gitignore 로 차단됨)
# =============================================================================
# [encrypt 를 일부러 쓰지 않는 이유 — SSE-KMS 유지]
# - kms_key_id 없이 encrypt = true 를 넣으면 Terraform 이 업로드 때 AES256(SSE-S3) 헤더를 강제해
#   버킷 기본 암호화(SSE-KMS, bootstrap/aws 가 만든 KMS 키)를 덮어씀
# - encrypt 를 생략하면 S3 버킷 기본 암호화가 자동 적용돼 state·.tflock 모두 우리 KMS 키로 암호화됨
terraform {
  backend "s3" {
    # 버킷 안 state 경로. 루트별로 key 를 달리해 state 가 섞이지 않게 함
    key = "bootstrap/aws/terraform.tfstate"
    # state 버킷이 있는 리전 (서울)
    region = "ap-northeast-2"
    # S3 네이티브 잠금: 동시에 두 명이 apply 해 state 가 깨지는 것 방지
    use_lockfile = true
  }
}
