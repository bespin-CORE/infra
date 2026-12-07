# =============================================================================
# bootstrap/gcp — GCP 프로젝트 토대 리소스 (0단계, 프로젝트당 최초 1회 사람이 수동 apply)
# - 만드는 것: ① 이후 모든 GCP 루트가 쓰는 필수 API 14개 활성화
#              ② Terraform 원격 state GCS 버킷(+버전 관리·퍼블릭 차단·균일 접근·수명주기)
#              ③ GitHub Actions Workload Identity Federation(WIF) Pool·Provider
#              ④ 읽기 전용 CI plan 서비스 계정(+프로젝트 Viewer·state 버킷 읽기 전용)
# - 왜 별도 루트인가: envs/gcp-prod 의 backend "gcs" 가 이 버킷을 전제로 하므로 먼저 있어야 하고,
#   본 서비스 루트와 수명주기를 분리해 실수로 state 버킷이 삭제되는 것을 막기 위함
# - 왜 CMEK(KMS)를 쓰지 않는가: bootstrap/aws(SSE-S3)와 같은 이유로, 부트캠프 범위에서 키 관리
#   비용·복잡도를 줄이고 GCS 기본 암호화(Google 관리형 키, 무료)로 충분하다고 판단
# - 이후 재적용은 API 추가·허용 레포 변경 같은 드문 경우에만 함
# =============================================================================

# [네이밍 모듈] 리소스 이름(module.naming.names.*)·라벨의 단일 소스
# - cloud = "gcp", dr_role = "standby" 는 이 루트에서 고정값으로 전달
#   (common_variables.tf 기본값은 AWS 기준 aws/primary 이므로, 1단 공통 tfvars 값과 관계없이
#    GCP 루트의 라벨·이름이 항상 gcp/standby 가 되도록 코드에서 못박음)
# - var.cloud·var.dr_role 을 조건식으로 참조하는 이유: 결과는 항상 "gcp"·"standby" 이지만,
#   common_variables.tf 는 해시 동일 유지 파일이라 tflint-ignore 주석을 달 수 없으므로
#   변수를 참조해 tflint terraform_unused_declarations 경고(→ CI 실패)를 피하기 위함
# - tier: naming 모듈 입력으로만 전달. 실제 라벨은 리소스마다 module.naming.tier_tags["<tier>"] 로 고름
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

locals {
  # state 버킷 이름: 기본은 naming 모듈 이름(팀 접미사 kdt5aws2 포함), 전역 이름 충돌 시에만 접미사를 덧붙임
  state_bucket_name = var.state_bucket_suffix != "" ? "${module.naming.names.tfstate_gcs}-${var.state_bucket_suffix}" : module.naming.names.tfstate_gcs
}

# -----------------------------------------------------------------------------
# ① 필수 API 활성화
# -----------------------------------------------------------------------------

# 이 루트와 envs/gcp-prod 가 쓰는 Google API 를 프로젝트에 한 번에 켬
# - 왜 bootstrap 에서 켜는가: API 활성화는 프로젝트 단위 토대 작업이고, 본 서비스 루트에서 켜면
#   리소스 생성 직후 "API not enabled" 전파 지연으로 plan/apply 가 불안정해지기 때문
# - disable_on_destroy = false: 이 리소스를 코드에서 지우거나 destroy 해도 API 를 끄지 않음
#   → 다른 루트가 쓰는 API 가 꺼져 서비스 장애가 나는 사고를 방지
resource "google_project_service" "apis" {
  for_each = toset([
    # 컨테이너 이미지 저장소 (Artifact Registry)
    "artifactregistry.googleapis.com",
    # LB 용 관리형 인증서 (Certificate Manager)
    "certificatemanager.googleapis.com",
    # 프로젝트 IAM 정책 조회·변경, 서비스 사용 조회에 필요 (IAM 바인딩 리소스의 전제)
    "cloudresourcemanager.googleapis.com",
    # VPC·서브넷·방화벽·LB (Compute Engine)
    "compute.googleapis.com",
    # GKE 클러스터
    "container.googleapis.com",
    # AWS RDS → Cloud SQL DR 복제 (Database Migration Service)
    "datamigration.googleapis.com",
    # 서비스 계정·WIF Pool 관리
    "iam.googleapis.com",
    # WIF 토큰 → SA 단기 액세스 토큰 발급 (generateAccessToken)
    "iamcredentials.googleapis.com",
    # 관리용 접근 IAP 터널
    "iap.googleapis.com",
    # Cloud Monitoring (지표·알림)
    "monitoring.googleapis.com",
    # Secret Manager
    "secretmanager.googleapis.com",
    # Cloud SQL 비공개 IP 용 VPC 피어링 (Private Service Access)
    "servicenetworking.googleapis.com",
    # Cloud SQL Admin
    "sqladmin.googleapis.com",
    # Security Token Service: GitHub OIDC 토큰을 federated 토큰으로 교환 (WIF 필수)
    "sts.googleapis.com",
  ])

  project            = var.gcp_project_id
  service            = each.value
  disable_on_destroy = false
}

# -----------------------------------------------------------------------------
# ② state GCS 버킷과 보호 설정
# -----------------------------------------------------------------------------

# 모든 GCP 루트의 state·2단 tfvars 를 보관하는 버킷
# - location = var.gcp_region: 단일 리전(서울) 버킷 → 멀티 리전보다 저렴, DR 대상 리전과 일치
# - uniform_bucket_level_access: 객체별 ACL 을 끄고 IAM 으로만 권한 관리 (권한 경로 단일화)
# - public_access_prevention = "enforced": allUsers·allAuthenticatedUsers 바인딩 자체를 거부
#   → 실수로 state(민감 값 포함)가 공개되는 것을 원천 차단 (AWS 퍼블릭 액세스 4종 차단에 대응)
# - force_destroy = false + prevent_destroy: 객체가 남아 있으면 삭제 불가, Terraform destroy 도 차단
# - TLS 강제 정책이 없는 이유: GCS API 는 HTTPS 전용이라 AWS 처럼 SecureTransport 거부 정책이 필요 없음
resource "google_storage_bucket" "tfstate" {
  name                        = local.state_bucket_name
  location                    = var.gcp_region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  # 버전 관리: state 가 잘못 덮어써지거나 깨졌을 때 이전 버전으로 되돌리기 위함
  versioning {
    enabled = true
  }

  # 수명주기 1: 이전(ARCHIVED, noncurrent) 버전과 잠금 파일 잔여 버전을 보관 기간 후 삭제
  # - 현재(LIVE) 버전은 조건에 걸리지 않으므로 절대 삭제되지 않음 (bootstrap/aws noncurrent_version_expiration 대응)
  lifecycle_rule {
    condition {
      with_state                 = "ARCHIVED"
      days_since_noncurrent_time = var.tfstate_noncurrent_retention_days
    }
    action {
      type = "Delete"
    }
  }

  # 수명주기 2: 끝나지 않은 멀티파트 업로드 정리 (bootstrap/aws abort_incomplete_multipart_upload 대응)
  lifecycle_rule {
    condition {
      age = var.abort_incomplete_multipart_days
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }

  lifecycle {
    prevent_destroy = true
  }

  # 리소스별 라벨: tier = cmn, lifecycle = var.lifecycle_tag (provider default_labels 9개와 합쳐 11개)
  labels = module.naming.tier_tags["cmn"]

  # storage API 는 기본 활성화지만, 버킷 생성 전에 API 활성화 단계를 끝내 순서를 명확히 함
  depends_on = [google_project_service.apis]
}

# -----------------------------------------------------------------------------
# ③ GitHub Actions Workload Identity Federation
# -----------------------------------------------------------------------------

# GitHub Actions OIDC 토큰을 받아 주는 WIF Pool (프로젝트당 1개를 공유)
# - 왜: SA 키(JSON)를 GitHub 시크릿에 두지 않기 위함 (public 레포 보안 원칙, bootstrap/aws OIDC 공급자 대응)
# - 주의: Pool·Provider 는 삭제 후 30일간 같은 ID 를 재사용할 수 없음 → 이름 변경은 신중히
resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = module.naming.names.gcp_wif_pool
  display_name              = "GitHub Actions"
  description               = "GitHub Actions OIDC federation pool (managed by bootstrap/gcp)"

  depends_on = [google_project_service.apis]
}

# GitHub OIDC 발급자를 신뢰하는 Provider
# - attribute_mapping: 토큰 클레임을 GCP 속성으로 매핑
#     google.subject       = assertion.sub (예: repo:bespin-CORE/infra:pull_request)
#     attribute.repository = 레포 전체 이름 → SA 바인딩의 principalSet 조건에 사용
#     attribute.ref·actor  = 감사 로그 추적용
#     attribute.repository_owner_id = 조직 불변 숫자 ID (아래 조건에 사용)
# - attribute_condition 을 "조직"(불변 ID) 단위로 둔 것은 의도된 설계:
#     bespin-CORE/app 레포의 ci-push SA 도 이 Pool·Provider 를 함께 써야 하므로 레포 단위로 막지 않음.
#     레포 단위 제한은 각 SA 의 roles/iam.workloadIdentityUser 바인딩(principalSet .../attribute.repository/<org>/<repo>)
#     에서 따로 걸므로, 다른 레포 토큰은 Pool 에 들어와도 해당 SA 를 가장할 수 없음.
#     (조건이 비어 있으면 GitHub 의 모든 레포 토큰이 Pool 에 들어오므로 조직 조건은 반드시 유지)
resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = module.naming.names.gcp_wif_github
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
    "attribute.actor"      = "assertion.actor"
    # 조직 숫자 ID(불변). attribute_condition 과 감사 로그에서 조직 식별에 사용
    "attribute.repository_owner_id" = "assertion.repository_owner_id"
  }

  # 조직 "이름"(repository_owner)이 아닌 불변 "숫자 ID"(repository_owner_id)로 조건을 검:
  # 조직 이름이 바뀌거나, 옛 이름을 제3자가 새로 등록(재사용)해도 그 토큰은 ID 가 달라 Pool 에 못 들어옴
  attribute_condition = "assertion.repository_owner_id == '${var.github_org_id}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

# -----------------------------------------------------------------------------
# ④ 읽기 전용 CI plan 서비스 계정
# -----------------------------------------------------------------------------

# plan.yml·drift.yml 이 WIF 로 가장하는 서비스 계정 (키 발급 없음)
resource "google_service_account" "ci_plan" {
  account_id   = module.naming.names.gcp_sa_ci_plan
  display_name = "CI read-only terraform plan"
  description  = "GitHub Actions plan/drift (read-only, managed by bootstrap/gcp)"

  depends_on = [google_project_service.apis]
}

# 프로젝트 전체 읽기 권한(roles/viewer): plan 이 기존 리소스 상태를 조회하는 데 필요
# - 쓰기 권한이 없으므로 PR 코드가 apply 를 시도해도 실패 (apply 는 항상 사람이 수동)
resource "google_project_iam_member" "ci_plan_viewer" {
  project = var.gcp_project_id
  role    = "roles/viewer"
  member  = "serviceAccount:${google_service_account.ci_plan.email}"
}

# IAM 정책 읽기 전용 (roles/iam.securityReviewer)
# - 왜 필요한가: .github/workflows/plan.yml·drift.yml 이 bootstrap/gcp 를 plan 할 때
#   google_storage_bucket_iam_member.ci_plan_state_read 등을 refresh 하려면 storage.buckets.getIamPolicy·
#   iam.serviceAccounts.getIamPolicy 가 필요한데, roles/viewer 에는 이 권한이 없어 plan 이 403 으로 실패함
# - getIamPolicy 등 *.get/list 권한만 있는 역할이라 쓰기(setIamPolicy) 권한은 늘지 않음
resource "google_project_iam_member" "ci_plan_security_reviewer" {
  project = var.gcp_project_id
  role    = "roles/iam.securityReviewer"
  member  = "serviceAccount:${google_service_account.ci_plan.email}"
}

# state 버킷 객체 읽기 전용 (roles/storage.objectViewer)
# - 왜 따로 필요한가: roles/viewer 에는 storage.objects.get 이 없어 state·tfvars 객체를 읽을 수 없음
#   → plan.yml·drift.yml 이 2단 tfvars(gs://<bucket>/tfvars/...)를 받고 state 를 읽으려면 이 바인딩이 필수
# - 쓰기(objectCreator·objectAdmin) 권한 없음: CI plan 은 -lock=false 로 실행하므로
#   사람이 apply 중 잡은 잠금 파일을 CI 가 덮어쓰거나 지우는 일을 원천 차단 (state 도 수정 불가)
# - 프로젝트가 아닌 버킷 단위 바인딩: 다른 버킷 객체까지 읽을 수 없게 최소 권한 유지
resource "google_storage_bucket_iam_member" "ci_plan_state_read" {
  bucket = google_storage_bucket.tfstate.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.ci_plan.email}"
}

# WIF → SA 가장 허용: 지정한 조직/레포(github_org/infra_repo_name)의 워크플로 토큰만 이 SA 를 쓸 수 있음
# - Provider 는 조직 단위로 열려 있으므로, 레포 단위 제한은 여기서 principalSet 으로 건다
#   (다른 레포·포크는 attribute.repository 가 달라 가장 불가)
resource "google_service_account_iam_member" "ci_plan_wif" {
  service_account_id = google_service_account.ci_plan.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_org}/${var.infra_repo_name}"
}
