# =============================================================================
# modules/gcp/registry — GCP DR 사이트 컨테이너 이미지 저장소와 CI push 권한
# - 만드는 것: Artifact Registry(Docker) 레포 1개, ci-push SA 1개, IAM 바인딩 2개
# - 흐름: bespin-CORE/app GitHub Actions → (WIF 토큰 교환) → ci-push SA 가장 → 이미지 push
# - 키 파일(JSON) 없이 WIF 로만 인증 → SA 키를 만들지 않음
# =============================================================================

# -----------------------------------------------------------------------------
# Artifact Registry Docker 레포지토리
# -----------------------------------------------------------------------------
resource "google_artifact_registry_repository" "this" {
  project       = var.gcp_project_id
  location      = var.gcp_region
  repository_id = module.naming.names.gcp_ar_repo
  description   = "VetCore GCP DR container images (pushed by bespin-CORE/app CI)"
  format        = "DOCKER"

  # 태그 불변: 같은 태그(예: 커밋 SHA)로 다른 이미지를 덮어쓰지 못하게 막음
  # → 배포된 태그가 가리키는 이미지가 바뀌지 않아 롤백·감사 추적이 보장됨
  docker_config {
    immutable_tags = true
  }

  # false = 정리 정책을 실제로 적용 (true 면 삭제 대상만 로그로 남기고 지우지 않음)
  cleanup_policy_dry_run = false

  # [정리 정책 1] DELETE: 태그 유무와 관계없이(ANY) 모든 버전을 삭제 후보로 지정
  # - 단독으로는 전부 지우지만, Artifact Registry 는 KEEP 이 DELETE 보다 우선하므로
  #   아래 KEEP 정책에 걸린 최신 N개는 남고 나머지만 삭제됨
  cleanup_policies {
    id     = "delete-old-versions"
    action = "DELETE"
    condition {
      tag_state = "ANY"
    }
  }

  # [정리 정책 2] KEEP: 패키지(이미지)별 최신 keep_image_count 개 버전은 항상 보존
  # - most_recent_versions 는 KEEP 동작에서만 쓸 수 있음 (provider 문서)
  cleanup_policies {
    id     = "keep-recent-versions"
    action = "KEEP"
    most_recent_versions {
      keep_count = var.keep_image_count
    }
  }

  labels = local.labels

  # 삭제 보호 (소유자 승인 사항)
  # - GCP Artifact Registry 는 S3 force_destroy=false 같은 "비어 있지 않으면 삭제 거부" 옵션이 없어
  #   destroy 시 저장된 이미지까지 즉시 함께 삭제됨 → DR 전환 시 띄울 이미지가 사라지는 사고 방지
  # - 정말 지워야 할 때는 README "레포지토리 삭제 절차" 를 따름
  lifecycle {
    prevent_destroy = true
  }
}

# -----------------------------------------------------------------------------
# ci-push 서비스 계정 (bespin-CORE/app CI 전용)
# -----------------------------------------------------------------------------
# - 프로젝트 수준 역할은 주지 않고, 아래에서 이 레포 1개에만 writer 를 부여 (최소 권한)
# - account_id 는 naming 모듈 값(<project>-<env>-ci-push, 30자 이하)
resource "google_service_account" "ci_push" {
  project      = var.gcp_project_id
  account_id   = module.naming.names.gcp_sa_ci_push
  display_name = "VetCore CI image push (bespin-CORE/app)"
  description  = "GitHub Actions in bespin-CORE/app impersonate this SA via WIF to push images to Artifact Registry"
}

# ci-push SA → 이 레포지토리에만 이미지 push 권한 (roles/artifactregistry.writer)
# - 레포 단위 바인딩이라 같은 프로젝트의 다른 레포·리소스에는 영향 없음
# - _member(비권한적) 사용: 콘솔·다른 루트가 붙인 바인딩을 지우지 않음
resource "google_artifact_registry_repository_iam_member" "ci_push_writer" {
  project    = var.gcp_project_id
  location   = google_artifact_registry_repository.this.location
  repository = google_artifact_registry_repository.this.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.ci_push.email}"
}

# GitHub Actions(WIF) → ci-push SA 가장 권한
# - principalSet 조건 attribute.repository = <github_org>/<app_repo_name>:
#   bootstrap/gcp Pool 은 조직 단위로만 막으므로, 레포 단위 제한은 여기서 걸어 다른 레포 토큰의 가장을 차단
#   (bootstrap/gcp main.tf ci_plan_wif 와 같은 패턴)
resource "google_service_account_iam_member" "ci_push_wif" {
  service_account_id = google_service_account.ci_push.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${var.wif_pool_name}/attribute.repository/${var.github_org}/${var.app_repo_name}"
}
