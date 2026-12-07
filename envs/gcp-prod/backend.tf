# =============================================================================
# envs/gcp-prod — 원격 state 설정 (partial backend)
# - 무엇: 이 루트의 state 를 bootstrap/gcp 가 만든 GCS state 버킷에 저장
# - bucket 을 비워 둔 이유: 버킷 이름은 프로젝트·이름 충돌 여부(state_bucket_suffix)에 따라 달라지므로
#   코드에 적지 않고 `terraform init -backend-config="bucket=<STATE_BUCKET>"` 으로 주입
#   (make plan-gcp 는 Makefile 의 GCP_STATE_BUCKET 값을 자동으로 넘김)
# - 잠금: GCS backend 는 별도 설정 없이 객체 기반 네이티브 잠금(<prefix>/default.tflock)을 사용
# - 선행 조건: bootstrap/gcp 가 먼저 apply 되어 버킷이 있어야 init 가능
#   (bootstrap 과 달리 이 루트는 로컬 state → 이관 같은 닭-달걀 절차가 필요 없음)
# =============================================================================
terraform {
  backend "gcs" {
    # 버킷 안 state 경로(접두사). 루트별로 prefix 를 달리해 state 가 섞이지 않게 함
    # → 실제 객체: gs://<STATE_BUCKET>/envs/gcp-prod/default.tfstate
    prefix = "envs/gcp-prod"
  }
}
