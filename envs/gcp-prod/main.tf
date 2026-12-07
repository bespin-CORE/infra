# =============================================================================
# envs/gcp-prod — GCP Pilot Light DR 본 서비스 루트 (bootstrap/gcp 다음, 두 번째 GCP 루트)
# - 이 PR 범위: 루트 골격만 (naming 모듈 + provider + backend + 2-Phase 변수)
#   → 아직 GCP 리소스를 만들지 않음 (plan 결과 0 to add)
# - 각 파트 모듈(modules/gcp/*)은 담당자가 후속 PR 에서 아래 [모듈 연결 위치] 에 붙임
# =============================================================================

# [네이밍 모듈] 리소스 이름(module.naming.names.*)·라벨의 단일 소스
# - cloud = "gcp", dr_role = "standby" 는 이 루트에서 고정값으로 전달
#   (common_variables.tf 기본값은 AWS 기준 aws/primary 이므로, 1단 공통 tfvars 값과 관계없이
#    GCP 루트의 라벨·이름이 항상 gcp/standby 가 되도록 코드에서 못박음)
# - var.cloud·var.dr_role 을 조건식으로 참조하는 이유: 결과는 항상 "gcp"·"standby" 이지만,
#   common_variables.tf 는 해시 동일 유지 파일이라 tflint-ignore 주석을 달 수 없으므로
#   변수를 참조해 tflint terraform_unused_declarations 경고(→ CI 실패)를 피하기 위함 (bootstrap/gcp 와 동일)
# - tier·part: 루트 기본값(cmn·network)만 provider default_labels 에 쓰임.
#   모듈별 실제 값은 모듈 호출 시 따로 넘김 (아래 매핑표)
module "naming" {
  source = "../../modules/naming"

  project       = var.project
  cloud         = var.cloud == "gcp" ? var.cloud : "gcp"
  env           = var.env
  dr_role       = var.dr_role == "standby" ? var.dr_role : "standby"
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

# =============================================================================
# [모듈 연결 위치] 후속 PR 에서 아래 순서로 module 블록을 추가
#
#   모듈                    tier   part      담당·비고
#   ----------------------  -----  --------  ------------------------------------------------
#   modules/gcp/registry    cmn    cicd      PR 2 (이 PR 머지 후). wif_pool_name = bootstrap/gcp 출력
#   modules/gcp/vpc         cmn    network   VPC·서브넷·PSA·Cloud NAT·방화벽
#   modules/gcp/vpn         cmn    network   HA VPN ↔ AWS (vpc 출력 사용)
#   modules/gcp/iam         cmn    k8s       GKE 노드·ESO·Grafana SA
#   modules/gcp/gke         app    k8s       GKE 클러스터 (vpc·iam 출력 사용)
#   modules/gcp/db          db     data      Cloud SQL·DMS·덤프 버킷·Secret Manager
#   modules/gcp/traffic     web    network   외부 LB·공지 버킷·인증서·Uptime/알림
#
# - 호출 형식 예시 (공통 변수 11개는 그대로 넘기고 tier·part 만 모듈 값으로 고정):
#
#   module "registry" {
#     source = "../../modules/gcp/registry"
#
#     project       = var.project
#     env           = var.env
#     cloud         = module.naming.default_labels["cloud"]
#     dr_role       = module.naming.default_labels["dr_role"]
#     team          = var.team
#     owner         = var.owner
#     cost_center   = var.cost_center
#     managed_by    = var.managed_by
#     lifecycle_tag = var.lifecycle_tag
#     tier          = "cmn"
#     part          = "cicd"
#     # ... 모듈 전용 입력
#   }
#
# - 클러스터가 있어야 하는 리소스(GKE NEG 연결 등)는 var.enable_cluster_resources 로 감쌈
#   (PHASE=1: false, PHASE=2: true — Makefile 이 -var 로 넘김)
# =============================================================================
