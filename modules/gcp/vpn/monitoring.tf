# =============================================================================
# modules/gcp/vpn/monitoring.tf — HA VPN 터널 다운 알림 (Cloud Monitoring 알림 정책 2개)
# - 지표: vpn.googleapis.com/tunnel_established (터널별 1 = 연결, 0 = 끊김, resource.type = vpn_gateway)
# - 범위: 이 모듈이 만든 터널만 (metric.label.tunnel_name 이 local.n.gcp_vpn_tunnel_base 로 시작 + 같은 리전)
# - 터널별 값을 60초 평균으로 정렬한 뒤 모두 더함(REDUCE_SUM) = 현재 연결된 터널 수
#   · Critical: 합계 < 1 이 120초 지속 → 모든 터널 끊김 (AWS ↔ GCP 경로 없음, DMS 복제 중단)
#   · Warning : 합계 < 터널 수 가 300초 지속 → 일부 터널 끊김 (이중화 저하, 아직 통신은 됨)
#     2터널 구성이면 < 2, 4터널 구성이면 < 4 (터널 1개만 끊겨도 알림)
# - 1단계(aws_tunnels = [])는 터널이 없어 만들지 않음. 채널 목록이 비어 있어도 만들지 않음
# =============================================================================

locals {
  # 이 모듈 터널만 고르는 필터 (다른 VPN 이 같은 프로젝트에 생겨도 섞이지 않게)
  vpn_tunnel_filter = join(" AND ", [
    "metric.type=\"vpn.googleapis.com/tunnel_established\"",
    "resource.type=\"vpn_gateway\"",
    "resource.label.region=\"${var.gcp_region}\"",
    "metric.label.tunnel_name=starts_with(\"${local.n.gcp_vpn_tunnel_base}-\")",
  ])

  vpn_critical_alert_enabled = local.tunnels_enabled && length(var.critical_notification_channels) > 0
  vpn_warning_alert_enabled  = local.tunnels_enabled && length(var.warning_notification_channels) > 0
}

# Policy A (Critical): 모든 터널 끊김
resource "google_monitoring_alert_policy" "vpn_all_tunnels_down" {
  count = local.vpn_critical_alert_enabled ? 1 : 0

  display_name = "[Critical] GCP HA VPN all tunnels down (${local.n.gcp_havpn})"
  combiner     = "OR"
  severity     = "CRITICAL"

  conditions {
    display_name = "sum(tunnel_established) < 1 for 120s"

    condition_threshold {
      filter          = local.vpn_tunnel_filter
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      duration        = "120s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_MEAN"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = var.critical_notification_channels

  documentation {
    mime_type = "text/markdown"
    content   = "HA VPN(${local.n.gcp_havpn}) 의 AWS 터널이 모두 2분 이상 끊겼습니다. AWS ↔ GCP 사설 경로와 DMS 복제가 멈춘 상태입니다. Cloud Router BGP 세션과 AWS Site-to-Site VPN 상태를 확인하세요."
  }

  # Monitoring 리소스는 provider default_labels 가 안 붙음 → 공통 라벨을 직접 넣음
  user_labels = merge(module.naming.default_labels, local.labels)
}

# Policy B (Warning): 일부 터널 끊김 (이중화 저하)
resource "google_monitoring_alert_policy" "vpn_redundancy_degraded" {
  count = local.vpn_warning_alert_enabled ? 1 : 0

  display_name = "[Warning] GCP HA VPN redundancy degraded (${local.n.gcp_havpn})"
  combiner     = "OR"
  severity     = "WARNING"

  conditions {
    display_name = "sum(tunnel_established) < ${length(local.tunnels)} for 300s"

    condition_threshold {
      filter          = local.vpn_tunnel_filter
      comparison      = "COMPARISON_LT"
      threshold_value = length(local.tunnels)
      duration        = "300s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_MEAN"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = var.warning_notification_channels

  documentation {
    mime_type = "text/markdown"
    content   = "HA VPN(${local.n.gcp_havpn}) 의 AWS 터널 ${length(local.tunnels)}개 중 일부가 5분 이상 끊겼습니다. 통신은 남은 터널로 유지되지만 이중화가 깨진 상태입니다."
  }

  user_labels = merge(module.naming.default_labels, local.labels)
}
