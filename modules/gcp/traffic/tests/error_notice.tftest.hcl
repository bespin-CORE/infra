# 앱 5xx → 공지 페이지 (URL map default_custom_error_response_policy) — Phase 1 에서 생기지 않는지 확인
# 실제 GCP 호출 없이 mock provider 로 plan 만 확인. 프로젝트 ID 는 가짜 값
# 실행: terraform -chdir=modules/gcp/traffic init -backend=false && terraform -chdir=modules/gcp/traffic test
# Phase 2(enable_app_backend = true)는 mock 으로 plan 불가 (NEG 데이터 소스 self_link 를 mock·override 로 못 채움
# → 백엔드 서비스 backend.group 이 비어 검증 실패, uptime_alerting.tftest.hcl 주석과 같은 원인)
# → Phase 2 의 정책 내용은 PR CI 의 envs/gcp-prod read-only plan(url_map 1 change)으로 확인
mock_provider "google" {}

variables {
  gcp_project_id = "example-project"
  san_prefixes   = ["www", "dr"]
}

# Phase 1: 백엔드 서비스가 없으므로 정책도 없음 (공지 버킷만, 기존 동작 그대로)
run "error_notice_phase1_off" {
  command = plan
  variables {
    enable_app_backend = false
  }
  assert {
    condition     = length(google_compute_url_map.https.default_custom_error_response_policy) == 0
    error_message = "Phase 1(enable_app_backend = false)에는 5xx 공지 정책이 없어야 합니다."
  }
}
