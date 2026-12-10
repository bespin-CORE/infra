# dr.<domain> Uptime Check·알림 정책 — 토글·Phase·채널 조합 확인
# 실제 GCP 호출 없이 mock provider 로 plan 만 확인. 프로젝트 ID·채널 번호는 가짜 값
# 실행: terraform -chdir=modules/gcp/traffic init -backend=false && terraform -chdir=modules/gcp/traffic test
mock_provider "google" {}

# enable_app_backend = true 인 run 은 Uptime Check·알림 정책만 target 으로 plan
# - NEG 데이터 소스 self_link 가 computed 가 아니라 mock 이 값을 못 채움 → 백엔드 서비스 plan 이 막힘
# - Uptime 리소스는 백엔드 서비스에 의존하지 않아 target 으로 분리해도 결과가 같음

variables {
  gcp_project_id     = "example-project"
  san_prefixes       = ["www", "dr"]
  enable_app_backend = true
}

# 기본값: enable_uptime_check = false → Pilot Light 대기 중 503 으로 계속 울리지 않게 아무것도 안 만듦
run "uptime_default_off" {
  command = plan
  plan_options {
    target = [google_monitoring_uptime_check_config.app, google_monitoring_alert_policy.uptime_app]
  }
  variables {
    alert_notification_channels = ["projects/example-project/notificationChannels/111"]
  }
  assert {
    condition     = length(google_monitoring_uptime_check_config.app) == 0 && length(google_monitoring_alert_policy.uptime_app) == 0
    error_message = "enable_uptime_check 기본값(false)이면 Uptime Check·알림 정책이 없어야 합니다."
  }
}

# 켜고 채널 없음: Uptime Check 만 생성 (콘솔에서 결과 확인용), 알림 정책 없음
run "uptime_on_no_channels" {
  command = plan
  plan_options {
    target = [google_monitoring_uptime_check_config.app, google_monitoring_alert_policy.uptime_app]
  }
  variables {
    enable_uptime_check = true
  }
  assert {
    condition     = length(google_monitoring_uptime_check_config.app) == 1 && length(google_monitoring_alert_policy.uptime_app) == 0
    error_message = "채널이 없으면 Uptime Check 만 만들고 알림 정책은 없어야 합니다."
  }
  assert {
    condition     = google_monitoring_uptime_check_config.app[0].monitored_resource[0].labels.host == "dr.bespin-core.cloud" && google_monitoring_uptime_check_config.app[0].http_check[0].path == "/healthz"
    error_message = "기본 점검 대상은 https://dr.<domain_name>/healthz 여야 합니다."
  }
}

# 켜고 채널 있음: 알림 정책 check_passed < 1 / 180s, 채널 연결
run "uptime_on_with_channels" {
  command = plan
  plan_options {
    target = [google_monitoring_uptime_check_config.app, google_monitoring_alert_policy.uptime_app]
  }
  variables {
    enable_uptime_check         = true
    alert_notification_channels = ["projects/example-project/notificationChannels/111"]
  }
  assert {
    condition = (
      length(google_monitoring_alert_policy.uptime_app) == 1 &&
      google_monitoring_alert_policy.uptime_app[0].conditions[0].condition_threshold[0].threshold_value == 1 &&
      google_monitoring_alert_policy.uptime_app[0].conditions[0].condition_threshold[0].comparison == "COMPARISON_LT" &&
      google_monitoring_alert_policy.uptime_app[0].conditions[0].condition_threshold[0].duration == "180s" &&
      toset(google_monitoring_alert_policy.uptime_app[0].notification_channels) == toset(["projects/example-project/notificationChannels/111"])
    )
    error_message = "Uptime 알림 정책 기준값(< 1, 180s) 또는 채널이 다릅니다."
  }
}

# Phase 1(enable_app_backend = false)이면 켜도 만들지 않음 (dr.<domain> 경로가 없음)
run "uptime_needs_app_backend" {
  command = plan
  plan_options {
    target = [google_monitoring_uptime_check_config.app, google_monitoring_alert_policy.uptime_app]
  }
  variables {
    enable_app_backend          = false
    enable_uptime_check         = true
    alert_notification_channels = ["projects/example-project/notificationChannels/111"]
  }
  assert {
    condition     = length(google_monitoring_uptime_check_config.app) == 0
    error_message = "enable_app_backend = false 면 Uptime Check 를 만들지 않아야 합니다."
  }
}
