# GCP Cloud Monitoring 알림 — 채널 변수 빈 목록·값 있음 조합에서 알림 정책·Uptime Check 개수와 기준값 확인
# 실제 GCP 호출 없이 mock provider 로 plan 만 확인. 프로젝트 ID·채널 번호는 모두 가짜 값
mock_provider "google" {}


variables {
  gcp_project_id = "example-project"
  wif_pool_name  = "projects/000000000000/locations/global/workloadIdentityPools/example-pool"

  # VPN 2단계(터널 4개)·DMS 켬 상태를 가정해야 알림 대상이 생김
  vpn_aws_tunnels = [
    { outside_ip = "198.51.100.1", vgw_inside_ip = "169.254.10.1", cgw_inside_ip = "169.254.10.2" },
    { outside_ip = "198.51.100.2", vgw_inside_ip = "169.254.11.1", cgw_inside_ip = "169.254.11.2" },
    { outside_ip = "198.51.100.3", vgw_inside_ip = "169.254.12.1", cgw_inside_ip = "169.254.12.2" },
    { outside_ip = "198.51.100.4", vgw_inside_ip = "169.254.13.1", cgw_inside_ip = "169.254.13.2" },
  ]
  vpn_shared_secrets = ["example-psk-0000", "example-psk-1111", "example-psk-2222", "example-psk-3333"]
  db_enable_dms      = true
  db_rds_source_host = "rds.example.internal"
}

# 기본값([]): 알림 정책 0개, Uptime Check 도 없음 (CI 버킷 tfvars 에 값이 없어도 통과)
run "alerts_empty_defaults" {
  command = plan
  assert {
    condition = (
      length(module.vpn.alert_policies) == 0 &&
      length(module.db.alert_policies) == 0 &&
      length(module.traffic.alert_policies) == 0 &&
      module.traffic.uptime_check_id == null
    )
    error_message = "채널 변수가 비어 있으면 알림 정책·Uptime Check 를 만들지 않아야 합니다."
  }
}

# 채널 지정: VPN 2개·DB 1개 정책, 기준값·채널 확인
# - Uptime Check 는 Phase 2(GKE·NEG) 가 필요해 mock 으로 루트 plan 이 어려움 → modules/gcp/traffic/tests 에서 확인
run "alerts_channels_set" {
  command = plan
  variables {
    alerts_critical_notification_channels = ["projects/example-project/notificationChannels/111"]
    alerts_warning_notification_channels  = ["projects/example-project/notificationChannels/222"]
  }


  assert {
    condition = (
      length(module.vpn.alert_policies) == 2 &&
      length(module.db.alert_policies) == 1 &&
      length(module.traffic.alert_policies) == 0
    )
    error_message = "채널을 넣으면 VPN 2·DB 1 정책이 있고, Phase 1 이라 Uptime 정책은 없어야 합니다."
  }
  assert {
    condition = (
      module.vpn.alert_policies["all_tunnels_down"].threshold == 1 &&
      module.vpn.alert_policies["all_tunnels_down"].duration == "120s" &&
      module.vpn.alert_policies["redundancy_degraded"].threshold == 4 &&
      module.vpn.alert_policies["redundancy_degraded"].duration == "300s" &&
      module.db.alert_policies["replication_lag"].threshold == 60 &&
      module.db.alert_policies["replication_lag"].duration == "300s"
    )
    error_message = "알림 기준값(VPN 1/120s·4/300s, DMS 60s/300s)이 다릅니다."
  }
  assert {
    condition = (
      toset(module.vpn.alert_policies["all_tunnels_down"].channels) == toset(["projects/example-project/notificationChannels/111"]) &&
      toset(module.vpn.alert_policies["redundancy_degraded"].channels) == toset(["projects/example-project/notificationChannels/222"]) &&
      toset(module.db.alert_policies["replication_lag"].channels) == toset(["projects/example-project/notificationChannels/111"])
    )
    error_message = "Critical 정책은 critical 채널, Warning 정책은 warning 채널로 가야 합니다."
  }
}

# Phase 1(앱 백엔드 없음)이면 Uptime Check 를 켜도 만들지 않음 (dr.<domain> 경로가 없음)
run "uptime_needs_app_backend" {
  command = plan
  variables {
    enable_cluster_resources              = false
    traffic_enable_uptime_check           = true
    alerts_critical_notification_channels = ["projects/example-project/notificationChannels/111"]
  }
  assert {
    condition     = module.traffic.uptime_check_id == null && length(module.traffic.alert_policies) == 0
    error_message = "enable_app_backend = false 면 Uptime Check·알림 정책을 만들지 않아야 합니다."
  }
}

# 터널이 없는 1단계·DMS 꺼짐이면 채널이 있어도 정책을 만들지 않음 (감시 대상 없음)
run "alerts_no_targets" {
  command = plan
  variables {
    vpn_aws_tunnels                       = []
    vpn_shared_secrets                    = []
    db_enable_dms                         = false
    alerts_critical_notification_channels = ["projects/example-project/notificationChannels/111"]
    alerts_warning_notification_channels  = ["projects/example-project/notificationChannels/222"]
  }
  assert {
    condition     = length(module.vpn.alert_policies) == 0 && length(module.db.alert_policies) == 0
    error_message = "터널·DMS 가 없으면 VPN·DB 알림 정책을 만들지 않아야 합니다."
  }
}

# 형식이 틀린 채널 ID 는 validation 에서 막힘
run "alerts_bad_channel_blocked" {
  command = plan
  variables {
    alerts_critical_notification_channels = ["notificationChannels/111"]
  }
  expect_failures = [var.alerts_critical_notification_channels]
}
