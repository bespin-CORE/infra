# =============================================================================
# bootstrap/gcp — 원격 state 설정 (partial backend)
# - 무엇: 이 루트 자신의 state 를 (이 루트가 만드는) GCS 버킷에 저장
# - bucket 을 비워 둔 이유: 버킷 이름은 프로젝트·이름 충돌 여부(state_bucket_suffix)에 따라 달라지므로
#   코드에 적지 않고 `terraform init -backend-config="bucket=<STATE_BUCKET>"` 으로 주입
# - 잠금: GCS backend 는 별도 설정 없이 객체 기반 네이티브 잠금(<prefix>/default.tflock)을 사용
# - 암호화: GCS 는 저장 데이터를 Google 관리형 키로 기본 암호화(무료) → CMEK(KMS) 미사용
#
# [닭-달걀 문제: 프로젝트당 최초 1회만 사람이 수동 진행]
#   1) 버킷이 아직 없으므로 아래 backend 블록을 임시로 주석 처리
#   2) 로컬 state 로 terraform apply → API 활성화·state 버킷·WIF·CI plan SA 생성
#   3) 주석을 원복하고 `terraform init -migrate-state -backend-config="bucket=<STATE_BUCKET>"` 로 이관
#   4) `terraform state list` 로 리소스 확인 후 로컬 terraform.tfstate* 파일 삭제 (커밋 금지)
#
# [default VPC 정리 안내]
# - compute.googleapis.com 을 처음 켜면 GCP 가 "default" VPC 와 0.0.0.0/0 허용 방화벽 규칙
#   (default-allow-ssh·rdp·icmp·internal)을 자동 생성할 수 있음
# - 이 루트는 해당 VPC 를 관리하지 않으므로 apply 직후 사람이 콘솔/gcloud 로 삭제 (README.md 3절 참고)
#   → 리뷰 체크 "0.0.0.0/0 은 LB 80·443 외에 없음" 규칙 위반 상태가 남지 않게 하기 위함
# =============================================================================
terraform {
  backend "gcs" {
    # 버킷 안 state 경로(접두사). 루트별로 prefix 를 달리해 state 가 섞이지 않게 함
    # → 실제 객체: gs://<STATE_BUCKET>/bootstrap/gcp/default.tfstate
    prefix = "bootstrap/gcp"
  }
}
