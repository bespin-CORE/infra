# =============================================================================
# modules/gcp/db/monitoring.tf — DMS 연속 복제 지연 알림 (Cloud Monitoring)
# - 이 모듈의 복제 구조: RDS(원본) → DMS 이전 작업 → Cloud SQL(google_sql_database_instance.standby, 복제본)
#   · Terraform 에 Cloud SQL 읽기 복제본(master_instance_name)은 없음. DMS 가 시작할 때 standby 를 복제본으로 강등
# - 지표: cloudsql.googleapis.com/database/replication/replica_lag (초, resource.type = cloudsql_database)
#   · Cloud SQL 이 복제본(외부 원본·DMS 대상 포함)일 때만 값이 나옴 → 승격 뒤에는 값이 없어 울리지 않음
#   · DMS 를 끈 상태(enable_dms = false)에서는 복제가 없으므로 정책을 만들지 않음
# - 기준: 60초 평균 지연 > replication_lag_threshold_sec(기본 60초) 가 300초 지속 → Critical
#   (RPO 에 직접 영향: 이 시간만큼의 데이터가 GCP 에 아직 없음)
# =============================================================================

locals {
  replication_lag_alert_enabled = var.enable_dms && length(var.critical_notification_channels) > 0
}

resource "google_monitoring_alert_policy" "replication_lag" {
  count = local.replication_lag_alert_enabled ? 1 : 0

  project      = google_sql_database_instance.standby.project
  display_name = "[Critical] Cloud SQL DMS replication lag (${google_sql_database_instance.standby.name})"
  combiner     = "OR"
  severity     = "CRITICAL"

  conditions {
    display_name = "replica_lag > ${var.replication_lag_threshold_sec}s for 300s"

    condition_threshold {
      # database_id 형식 = "<프로젝트 ID>:<인스턴스 이름>"
      filter          = "metric.type=\"cloudsql.googleapis.com/database/replication/replica_lag\" AND resource.type=\"cloudsql_database\" AND resource.label.database_id=\"${google_sql_database_instance.standby.project}:${google_sql_database_instance.standby.name}\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.replication_lag_threshold_sec
      duration        = "300s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = var.critical_notification_channels

  documentation {
    mime_type = "text/markdown"
    content   = "Cloud SQL ${google_sql_database_instance.standby.name} 의 DMS 복제 지연이 ${var.replication_lag_threshold_sec}초를 5분 넘게 초과했습니다. DMS 이전 작업 상태, HA VPN 터널, RDS binlog 보존을 확인하세요."
  }

  # Monitoring 리소스는 provider default_labels 가 안 붙음 → 공통 라벨을 직접 넣음
  user_labels = merge(module.naming.default_labels, local.labels)
}
