# =============================================================================
# modules/gcp/registry — 모듈 전용 입력 변수
# - 공통 라벨 변수 11개는 common_variables.tf (bootstrap/gcp 와 해시 동일 유지 파일)
# - 실제 프로젝트 ID·WIF Pool 이름은 public 레포에 적지 않고 루트 2단 tfvars 로만 전달
# =============================================================================

# 레포지토리·SA 를 만들 GCP 프로젝트 ID (필수). 루트 envs/gcp-prod 의 var.gcp_project_id 를 그대로 받음
variable "gcp_project_id" {
  description = "Artifact Registry·ci-push SA 를 만들 GCP 프로젝트 ID"
  type        = string
}

# 레포지토리 위치(리전). 이미지 URL 접두사(<region>-docker.pkg.dev)도 이 값으로 정해지므로
# GKE 클러스터와 같은 리전이어야 이미지 pull 이 리전 내 트래픽으로 처리됨
variable "gcp_region" {
  description = "Artifact Registry 레포지토리 위치 (GKE 와 같은 리전)"
  type        = string
  default     = "asia-northeast3"
}

# bootstrap/gcp 출력 wif_pool_name 값 (형식: projects/<GCP_PROJECT_NUMBER>/locations/global/workloadIdentityPools/<pool_id>)
# - ci-push SA 가장 권한(principalSet) 의 앞부분으로 쓰임 → 프로젝트 "번호" 가 들어가므로 커밋 금지
variable "wif_pool_name" {
  description = "GitHub Actions Workload Identity Pool 전체 리소스 이름 (bootstrap/gcp 출력 wif_pool_name)"
  type        = string

  validation {
    condition     = can(regex("^projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9-]+$", var.wif_pool_name))
    error_message = "wif_pool_name 은 projects/<번호>/locations/global/workloadIdentityPools/<pool_id> 형식이어야 합니다."
  }
}

# ci-push SA 를 가장할 수 있는 GitHub 조직 이름 (attribute.repository = <org>/<repo>)
variable "github_org" {
  description = "ci-push SA 가장을 허용할 GitHub 조직 이름"
  type        = string
  default     = "bespin-CORE"
}

# 이미지를 빌드·push 하는 애플리케이션 레포 이름. 이 레포의 워크플로만 ci-push SA 를 가장 가능
variable "app_repo_name" {
  description = "ci-push SA 가장을 허용할 앱 레포 이름 (<github_org>/<app_repo_name>)"
  type        = string
  default     = "app"
}

# cleanup_policies KEEP 정책이 패키지(이미지)별로 남길 최신 버전 수
# - 20 = 하루 수 회 배포 기준 1~2주 롤백 여유. 줄이면 다음 정리 주기에 오래된 이미지가 삭제됨
variable "keep_image_count" {
  description = "이미지(패키지)별로 보존할 최신 버전 수 (나머지는 cleanup 정책이 삭제)"
  type        = number
  default     = 20

  validation {
    condition     = var.keep_image_count >= 1
    error_message = "keep_image_count 는 1 이상이어야 합니다 (0 이면 모든 이미지가 삭제 대상)."
  }
}
