# =============================================================================
# modules/gcp/traffic/monitoring.tf — GCP DR 앱 Uptime Check + 실패 알림 정책 (Cloud Monitoring)
# - 점검 대상: https://<uptime_check_host><uptime_check_path> (기본 dr.<domain_name>/healthz)
#   · dr.<domain> 은 main.tf url_map 의 "dr-app" path_matcher 로 항상 GKE WEB NEG 로 감 (serve_app 과 무관)
#   · apex·www 는 평소 공지 버킷(not_found_page = index.html → 모든 경로 200)이라 앱 상태를 알 수 없어 쓰지 않음
# - 왜 기본 false 인가 (Pilot Light 대기)
#   · 대기 중에는 np-app 노드·WEB 파드가 0개라 NEG 엔드포인트가 없음 → LB 가 dr.<domain> 에 503 응답
#   · 켜 두면 평소에도 계속 실패 → 알림이 끊임없이 울림. 그래서 enable_uptime_check(기본 false) 로 따로 켬
#   · 켜는 시점: DR 전환으로 WEB 파드가 떠서 dr.<domain>/healthz 가 200 이 된 뒤 (enable_app_backend = true 필요)
# - 알림 채널이 비어 있으면(alert_notification_channels = []) 알림 정책은 만들지 않음 (Uptime Check 만 생성)
# =============================================================================

locals {
  # 점검 호스트: 비우면 dr.<domain_name> (DR 스모크 테스트 경로와 같음)
  uptime_check_host = coalesce(var.uptime_check_host, "dr.${var.domain_name}")

  # Uptime Check 는 앱 백엔드(dr-app 경로)가 있어야 의미가 있으므로 두 조건을 함께 봄
  uptime_check_enabled = var.enable_uptime_check && var.enable_app_backend
  uptime_alert_enabled = local.uptime_check_enabled && length(var.alert_notification_channels) > 0
}

resource "google_monitoring_uptime_check_config" "app" {
  count = local.uptime_check_enabled ? 1 : 0

  project      = var.gcp_project_id
  display_name = "${local.n.gcp_lb_url_map}-uptime-app"
  timeout      = "10s"
  period       = "60s"

  http_check {
    path         = var.uptime_check_path
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }

  # uptime_url: 호스트만 지정하는 공개 URL 점검 (project_id 라벨은 provider 가 채움)
  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.gcp_project_id
      host       = local.uptime_check_host
    }
  }

  # Monitoring 리소스는 provider default_labels 가 안 붙음 → 공통 라벨을 직접 넣음
  user_labels = merge(module.naming.default_labels, local.labels)
}

# check_passed(bool) 를 리전별로 FRACTION_TRUE 정렬 → 리전 간 MAX
# - MAX < 1 = 모든 점검 리전에서 실패 (한 리전만의 일시 오류로는 울리지 않음)
# - 180초 지속 시 알림 (60초 주기 3회 연속 실패)
resource "google_monitoring_alert_policy" "uptime_app" {
  count = local.uptime_alert_enabled ? 1 : 0

  project      = var.gcp_project_id
  display_name = "[Critical] GCP DR app uptime check failed (${local.uptime_check_host})"
  combiner     = "OR"
  severity     = "CRITICAL"

  conditions {
    display_name = "uptime_check/check_passed < 1 for 180s"

    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.app[0].uptime_check_id}\""
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      duration        = "180s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_FRACTION_TRUE"
        cross_series_reducer = "REDUCE_MAX"
        group_by_fields      = ["resource.label.host"]
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = var.alert_notification_channels

  documentation {
    mime_type = "text/markdown"
    content   = "GCP DR 앱(https://${local.uptime_check_host}${var.uptime_check_path}) 이 모든 점검 리전에서 3분 이상 실패했습니다. GKE WEB 파드·NEG·LB 백엔드 상태를 확인하세요."
  }

  user_labels = merge(module.naming.default_labels, local.labels)
}
