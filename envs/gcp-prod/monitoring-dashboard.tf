# =============================================================================
# envs/gcp-prod/monitoring-dashboard.tf — VetCore GCP DR 운영 대시보드 (Cloud Monitoring 사용자 대시보드 1개)
# - 목적: DR 대기(Pilot Light)·전환 상황을 한 화면에서 확인 (HA VPN·DMS 복제·Cloud SQL·GKE·외부 HTTPS LB)
# - 형식: Dashboard v1 JSON, mosaicLayout(columns = 12). 섹션마다 text(markdown) 헤더 1줄 + 차트 2열(폭 6)
#   · 타일 좌표(xPos·yPos)는 local.dashboard_sections 순서로 자동 계산 → 타일을 추가·삭제해도 겹치지 않음
# - Phase 1·2 공통: 이 리소스는 항상 생성 (새 필수 tfvars 없음)
#   · Phase 1(enable_cluster_resources = false): GKE 모듈이 없음 → GKE 차트는 namespace 필터만 걸려 "No data"
#   · Phase 2(true): module.gke[0].cluster_name 으로 클러스터 필터가 추가됨
#   · 데이터가 없는 차트(DMS 꺼짐·터널 없음·LB 트래픽 없음)도 오류 없이 빈 차트로 보임
# - 하드코딩 금지: 프로젝트 ID·인스턴스 이름은 var.gcp_project_id·module 출력에서만 가져옴
# - 알림 정책은 여기 없음 (modules/gcp/{vpn,db,traffic}/monitoring.tf). 대시보드 임계선은 시각 참고용
# - 콘솔 링크: outputs.tf 의 monitoring_dashboard_console_url
# =============================================================================

locals {
  # Cloud SQL 리소스 필터: database_id = "<프로젝트 ID>:<인스턴스 이름>" (cloudsql_database 리소스 라벨 형식)
  dash_sql_filter = "resource.type=\"cloudsql_database\" AND resource.label.database_id=\"${var.gcp_project_id}:${module.db.instance_name}\""

  # GKE 클러스터 필터: Phase 2 에만 클러스터 이름이 있음 → Phase 1 은 빈 문자열 (one() 은 count 0 이면 null)
  dash_gke_cluster_name   = one(module.gke[*].cluster_name)
  dash_gke_cluster_filter = local.dash_gke_cluster_name == null ? "" : " AND resource.label.cluster_name=\"${local.dash_gke_cluster_name}\""

  # vetcore-prod 네임스페이스 컨테이너만 (앱 워크로드)
  dash_gke_ns_filter = "resource.type=\"k8s_container\" AND resource.label.namespace_name=\"vetcore-prod\"${local.dash_gke_cluster_filter}"

  # HA VPN 은 배포 리전 게이트웨이만 (터널 지표 리소스 = vpn_gateway)
  dash_vpn_filter = "resource.type=\"vpn_gateway\" AND resource.label.region=\"${var.gcp_region}\""

  # 이중화 저하 임계선 = 설정된 터널 수 (2 또는 4). modules/gcp/vpn/monitoring.tf Warning 정책과 같은 기준
  # - 터널 미생성(vpn_aws_tunnels = [])이면 HA VPN 최소 구성인 2 로 표시
  dash_vpn_expected_tunnels = length(var.vpn_aws_tunnels) > 0 ? length(var.vpn_aws_tunnels) : 2

  # 차트 1개 = dataSet 목록. 공통 형태를 함수 대신 객체로 만들어 아래 sections 에서 재사용
  # - ts(): timeSeriesFilter 1개 (aligner·reducer·groupBy 지정)
  dashboard_sections = [
    {
      title = "## 1. DR 핵심 상태 — HA VPN & DB 복제\nAWS ↔ GCP 경로(HA VPN)와 RDS → Cloud SQL DMS 복제가 살아 있는지 먼저 확인합니다."
      charts = [
        {
          title = "HA VPN 터널 연결 수 (임계선: < 1 전체 끊김, < ${local.dash_vpn_expected_tunnels} 이중화 저하)"
          datasets = [{
            filter = "metric.type=\"vpn.googleapis.com/tunnel_established\" AND ${local.dash_vpn_filter}"
            align  = "ALIGN_MEAN", reduce = "REDUCE_SUM", group_by = [], plot = "LINE", legend = "연결된 터널 수"
          }]
          thresholds = [
            { value = 1, label = "전체 끊김 (< 1)" },
            { value = local.dash_vpn_expected_tunnels, label = "이중화 저하 (< ${local.dash_vpn_expected_tunnels})" },
          ]
        },
        {
          title = "HA VPN 송수신 트래픽 (bytes/s)"
          datasets = [
            {
              filter = "metric.type=\"vpn.googleapis.com/network/received_bytes_count\" AND ${local.dash_vpn_filter}"
              align  = "ALIGN_RATE", reduce = "REDUCE_SUM", group_by = [], plot = "LINE", legend = "수신 (AWS → GCP)"
            },
            {
              filter = "metric.type=\"vpn.googleapis.com/network/sent_bytes_count\" AND ${local.dash_vpn_filter}"
              align  = "ALIGN_RATE", reduce = "REDUCE_SUM", group_by = [], plot = "LINE", legend = "송신 (GCP → AWS)"
            },
          ]
          thresholds = []
        },
        {
          title = "Cloud SQL DMS 복제 지연 (초, 임계선 60s = 알림 기준)"
          datasets = [{
            # 복제 지연 = replica_lag (modules/gcp/db/monitoring.tf 알림과 같은 지표)
            filter = "metric.type=\"cloudsql.googleapis.com/database/replication/replica_lag\" AND ${local.dash_sql_filter}"
            align  = "ALIGN_MAX", reduce = "REDUCE_MAX", group_by = [], plot = "LINE", legend = "replica_lag"
          }]
          thresholds = [{ value = 60, label = "복제 지연 60s" }]
        },
        {
          # mysql/connections 는 공개 지표가 아님 → MySQL 현재 연결 수 gauge 는 database/network/connections
          title = "Cloud SQL 연결 수"
          datasets = [{
            filter = "metric.type=\"cloudsql.googleapis.com/database/network/connections\" AND ${local.dash_sql_filter}"
            align  = "ALIGN_MEAN", reduce = "REDUCE_SUM", group_by = [], plot = "LINE", legend = "연결 수"
          }]
          thresholds = []
        },
      ]
    },
    {
      title = "## 2. Cloud SQL Standby 리소스\n대기 중 사양(tier)이 작으므로 DR 전환 직후 CPU·메모리·디스크 여유를 확인합니다."
      charts = [for m in [
        { metric = "cpu/utilization", title = "Cloud SQL CPU 사용률" },
        { metric = "memory/utilization", title = "Cloud SQL 메모리 사용률" },
        { metric = "disk/utilization", title = "Cloud SQL 디스크 사용률" },
        ] : {
        title = m.title
        datasets = [{
          filter = "metric.type=\"cloudsql.googleapis.com/database/${m.metric}\" AND ${local.dash_sql_filter}"
          align  = "ALIGN_MEAN", reduce = "REDUCE_MAX", group_by = [], plot = "LINE", legend = m.title
        }]
        thresholds = [{ value = 0.8, label = "80%" }]
      }]
    },
    {
      title = "## 3. GKE 클러스터 · 앱 워크로드 (vetcore-prod)\nPhase 1(GKE 없음)·Pilot Light 대기(파드 0개)에는 데이터가 없는 것이 정상입니다."
      charts = [
        {
          title = "GKE vetcore-prod 컨테이너별 CPU 사용량 (cores)"
          datasets = [{
            filter = "metric.type=\"kubernetes.io/container/cpu/core_usage_time\" AND ${local.dash_gke_ns_filter}"
            align  = "ALIGN_RATE", reduce = "REDUCE_SUM", group_by = ["resource.label.container_name"], plot = "STACKED_AREA", legend = ""
          }]
          thresholds = []
        },
        {
          title = "GKE vetcore-prod 컨테이너별 메모리 사용량"
          datasets = [{
            filter = "metric.type=\"kubernetes.io/container/memory/used_bytes\" AND ${local.dash_gke_ns_filter}"
            align  = "ALIGN_MEAN", reduce = "REDUCE_SUM", group_by = ["resource.label.container_name"], plot = "STACKED_AREA", legend = ""
          }]
          thresholds = []
        },
        {
          # 메모리 지표는 memory_type(evictable·non-evictable) 별 시계열 → 둘을 평균하면 실제보다 낮게 보임
          # → 회수 불가 메모리(non-evictable)만 골라 노드 압박을 그대로 표시
          title = "GKE 노드 CPU / 메모리(non-evictable) Allocatable 사용률 (노드 평균)"
          datasets = [
            {
              filter = "metric.type=\"kubernetes.io/node/cpu/allocatable_utilization\" AND resource.type=\"k8s_node\"${local.dash_gke_cluster_filter}"
              align  = "ALIGN_MEAN", reduce = "REDUCE_MEAN", group_by = [], plot = "LINE", legend = "CPU allocatable 사용률"
            },
            {
              filter = "metric.type=\"kubernetes.io/node/memory/allocatable_utilization\" AND resource.type=\"k8s_node\" AND metric.label.memory_type=\"non-evictable\"${local.dash_gke_cluster_filter}"
              align  = "ALIGN_MEAN", reduce = "REDUCE_MEAN", group_by = [], plot = "LINE", legend = "메모리(non-evictable) allocatable 사용률"
            },
          ]
          thresholds = [{ value = 0.8, label = "80%" }]
        },
      ]
    },
    {
      title = "## 4. GCP External HTTPS LB 트래픽 · 오류율\nDR 전환 뒤 dr.<domain> 요청이 들어오는지, 5xx 비율·백엔드 지연이 정상인지 확인합니다."
      charts = [
        {
          title = "HTTPS LB 요청 수 (응답 코드 클래스별, req/s)"
          datasets = [{
            filter = "metric.type=\"loadbalancing.googleapis.com/https/request_count\" AND resource.type=\"https_lb_rule\""
            align  = "ALIGN_RATE", reduce = "REDUCE_SUM", group_by = ["metric.label.response_code_class"], plot = "STACKED_BAR", legend = ""
          }]
          thresholds = []
        },
        {
          title = "HTTPS LB 백엔드 지연 시간 P95 (ms)"
          datasets = [{
            filter = "metric.type=\"loadbalancing.googleapis.com/https/backend_latencies\" AND resource.type=\"https_lb_rule\""
            align  = "ALIGN_PERCENTILE_95", reduce = "REDUCE_MAX", group_by = [], plot = "LINE", legend = "P95"
          }]
          thresholds = []
        },
      ]
    },
  ]

  # 레이아웃 상수: 헤더 높이 2, 차트 폭 6(한 줄 2개) · 높이 4
  dash_header_h = 2
  dash_chart_w  = 6
  dash_chart_h  = 4

  # 섹션별 높이 = 헤더 + ceil(차트 수 / 2) 줄
  dash_section_heights = [for s in local.dashboard_sections : local.dash_header_h + ceil(length(s.charts) / 2) * local.dash_chart_h]
  # 섹션 시작 y = 앞 섹션 높이 합 (sum([]) 은 오류라 0 을 앞에 붙임)
  dash_section_y = [for i in range(length(local.dashboard_sections)) : sum(concat([0], slice(local.dash_section_heights, 0, i)))]

  dashboard_tiles = flatten([
    for i, s in local.dashboard_sections : concat(
      [{
        xPos   = 0, yPos = local.dash_section_y[i], width = 12, height = local.dash_header_h
        widget = { title = "", text = { content = s.title, format = "MARKDOWN" } }
      }],
      [for j, c in s.charts : {
        xPos   = (j % 2) * local.dash_chart_w
        yPos   = local.dash_section_y[i] + local.dash_header_h + floor(j / 2) * local.dash_chart_h
        width  = local.dash_chart_w
        height = local.dash_chart_h
        widget = {
          title = c.title
          xyChart = merge(
            {
              dataSets = [for d in c.datasets : merge(
                {
                  plotType   = d.plot
                  targetAxis = "Y1"
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = d.filter
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = d.align
                        crossSeriesReducer = d.reduce
                        groupByFields      = d.group_by
                      }
                    }
                  }
                },
                d.legend == "" ? {} : { legendTemplate = d.legend },
              )]
              yAxis = { scale = "LINEAR" }
            },
            # XyChart 임계선은 value·label·targetAxis 만 허용 (color·direction 을 넣으면 API 400)
            # → color·direction 은 Scorecard 전용. 임계선 색은 콘솔이 자동으로 정함
            length(c.thresholds) == 0 ? {} : {
              thresholds = [for t in c.thresholds : merge(t, { targetAxis = "Y1" })]
            },
          )
        }
      }],
    )
  ])
}

# VetCore GCP DR 대시보드 — 프로젝트 1개당 1개 (삭제해도 지표·알림에는 영향 없음)
resource "google_monitoring_dashboard" "vetcore_dr" {
  project = var.gcp_project_id

  dashboard_json = jsonencode({
    displayName = "VetCore GCP DR (${module.naming.prefix})"
    labels      = { vetcore = "" } # 콘솔 대시보드 목록 필터용 (값 없는 라벨)
    mosaicLayout = {
      columns = 12
      tiles   = local.dashboard_tiles
    }
  })

  # GCP 가 JSON 을 정규화(기본값 추가·키 순서)해 돌려주면 매 plan 마다 diff 가 생길 수 있음
  # → 콘솔에서 수정한 변경은 코드로 되돌리지 말고 이 파일에 반영할 것 (ignore_changes 로 숨기지 않음)
}
