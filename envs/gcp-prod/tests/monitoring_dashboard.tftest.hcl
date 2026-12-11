# VetCore GCP DR 대시보드 — Phase 1·2 모두 plan 되는지, dashboard_json 구조(12열 격자·겹침 없음) 확인
# 실제 GCP 호출 없이 mock provider 로 plan 만 확인. 프로젝트 ID 는 가짜 값
mock_provider "google" {}

variables {
  gcp_project_id = "example-project"
  wif_pool_name  = "projects/000000000000/locations/global/workloadIdentityPools/example-pool"
}

# Phase 1: GKE 없음 → 대시보드는 생성되고 GKE 필터에 클러스터 조건이 없어야 함
run "dashboard_phase1" {
  command = plan
  variables {
    enable_cluster_resources = false
  }

  assert {
    condition     = jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).displayName == "VetCore GCP DR (${module.naming.prefix})"
    error_message = "대시보드 displayName 이 다릅니다."
  }
  assert {
    condition     = jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.columns == 12
    error_message = "mosaicLayout.columns 는 12 여야 합니다."
  }
  # 타일 수 = 섹션 헤더 4 + 차트 12
  assert {
    condition     = length(jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles) == 16
    error_message = "타일 수(헤더 4 + 차트 12)가 다릅니다."
  }
  # 모든 타일이 12열 안에 있고 좌표·크기가 양수
  assert {
    condition = alltrue([
      for t in jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles :
      t.xPos >= 0 && t.yPos >= 0 && t.width > 0 && t.height > 0 && t.xPos + t.width <= 12
    ])
    error_message = "타일이 12열 격자를 벗어납니다 (xPos + width <= 12)."
  }
  # 어떤 두 타일도 겹치지 않음 (사각형 교차 검사)
  assert {
    condition = alltrue(flatten([
      for i, a in jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles : [
        for j, b in jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles :
        i >= j || a.xPos + a.width <= b.xPos || b.xPos + b.width <= a.xPos || a.yPos + a.height <= b.yPos || b.yPos + b.height <= a.yPos
      ]
    ]))
    error_message = "겹치는 타일이 있습니다."
  }
  assert {
    condition     = strcontains(google_monitoring_dashboard.vetcore_dr.dashboard_json, "database/network/connections") && strcontains(google_monitoring_dashboard.vetcore_dr.dashboard_json, "non-evictable")
    error_message = "Cloud SQL 연결 수는 database/network/connections, 노드 메모리는 non-evictable 만 써야 합니다."
  }
  # XyChart 임계선에 color·direction 이 있으면 실제 apply 에서 400 (value·label·targetAxis 만 허용)
  assert {
    condition = alltrue(flatten([
      for t in jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles : [
        for th in try(t.widget.xyChart.thresholds, []) :
        length(setsubtract(keys(th), ["value", "label", "targetAxis"])) == 0
      ]
    ]))
    error_message = "XyChart threshold 에는 value·label·targetAxis 만 넣어야 합니다 (color·direction 금지)."
  }
  assert {
    condition     = !strcontains(google_monitoring_dashboard.vetcore_dr.dashboard_json, "cluster_name")
    error_message = "Phase 1 에는 GKE 클러스터 필터가 없어야 합니다."
  }
  assert {
    condition     = strcontains(google_monitoring_dashboard.vetcore_dr.dashboard_json, "example-project:${module.db.instance_name}")
    error_message = "Cloud SQL 필터는 var.gcp_project_id 와 module.db.instance_name 으로 만들어야 합니다."
  }
}

# VPN 4터널 구성이면 이중화 저하 임계선이 4 (VPN Warning 알림 정책과 같은 기준)
run "dashboard_vpn_threshold_four_tunnels" {
  command = plan
  variables {
    vpn_aws_tunnels = [
      { outside_ip = "198.51.100.1", vgw_inside_ip = "169.254.10.1", cgw_inside_ip = "169.254.10.2" },
      { outside_ip = "198.51.100.2", vgw_inside_ip = "169.254.11.1", cgw_inside_ip = "169.254.11.2" },
      { outside_ip = "198.51.100.3", vgw_inside_ip = "169.254.12.1", cgw_inside_ip = "169.254.12.2" },
      { outside_ip = "198.51.100.4", vgw_inside_ip = "169.254.13.1", cgw_inside_ip = "169.254.13.2" },
    ]
    vpn_shared_secrets = ["example-psk-0000", "example-psk-1111", "example-psk-2222", "example-psk-3333"]
  }

  assert {
    condition = contains([
      for th in jsondecode(google_monitoring_dashboard.vetcore_dr.dashboard_json).mosaicLayout.tiles[1].widget.xyChart.thresholds : th.value
    ], 4)
    error_message = "4터널 구성이면 VPN 이중화 저하 임계선은 4 여야 합니다."
  }
}

# Phase 2: GKE 있음 → 클러스터 이름 필터가 붙어야 함
# - gke·traffic 모듈은 mock 으로 plan 하기 어려움(master_auth 빈 목록·NEG 조회) → 모듈 출력만 가짜 값으로 대체
run "dashboard_phase2" {
  command = plan
  variables {
    enable_cluster_resources = true
  }

  override_module {
    target = module.gke
    outputs = {
      cluster_name           = "example-gke"
      workload_identity_pool = "example-project.svc.id.goog"
    }
  }
  override_module {
    target  = module.traffic
    outputs = {}
  }

  assert {
    condition     = strcontains(google_monitoring_dashboard.vetcore_dr.dashboard_json, "resource.label.cluster_name=\\\"example-gke\\\"")
    error_message = "Phase 2 에는 GKE 클러스터 이름 필터가 있어야 합니다."
  }
}
