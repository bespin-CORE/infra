# Cloud SQL MySQL 8.4 DR 대기 인스턴스 + GCP DMS 연속 복제 (docs/DB 규칙.md 1·2·3·7·8장)
# - 평소: DMS 복제본(read-only). 장애 시 DMS promote 로 승격
# - 비밀번호(root, 앱 계정, 시크릿 값)는 Terraform 에 넣지 않음. gcloud --prompt-for-password·콘솔로 사람이 넣음
#   예외: DMS 원본 프로필 비밀번호. 사람이 Secret Manager 에 넣은 값을 읽어 씀 → write-only 필드가 없어 state 에 평문 (README 참고)

# ---------------------------------------------------------------------------
# Cloud SQL: 비어 있는 인스턴스를 만들고, DMS 가 시작할 때 복제본으로 강등함
# ---------------------------------------------------------------------------
resource "google_sql_database_instance" "standby" {
  name                = local.names.instance
  region              = var.region
  database_version    = "MYSQL_8_4"
  deletion_protection = var.deletion_protection

  settings {
    # 8.4 기본값은 Enterprise Plus 라 명시 (DB 규칙 1장)
    edition           = "ENTERPRISE"
    tier              = var.cloudsql_tier
    availability_type = "ZONAL"
    disk_type         = "PD_SSD"
    disk_size         = var.cloudsql_disk_size_gb
    disk_autoresize   = true

    # 콘솔·API 삭제도 막음 (DB 규칙 7장)
    deletion_protection_enabled = var.deletion_protection

    # provider default_labels 가 user_labels 에는 안 붙으므로 공통 9개를 직접 넣음
    user_labels = merge(module.naming.default_labels, local.labels)

    # 사설 IP만. Cloud SQL 은 Google 관리 VPC 의 PSA 대역에 생김 (DB 규칙 2장)
    # psa_connection_id 를 참조해 PSA 연결 → Cloud SQL 생성 순서를 만듦 (대역 이름은 naming 값)
    ip_configuration {
      ipv4_enabled       = false
      private_network    = var.network_id
      allocated_ip_range = var.psa_connection_id != "" ? local.names.psa : null
    }

    # 백업 블록은 backup_enabled = true 일 때만 넣음 (승격 직후 apply, DB 규칙 7장, 전환 순서 5번)
    # - DMS 가 복제 중 대상의 백업·PITR 설정을 기본값으로 바꿈. 블록을 고정해 두면 다른 팀원의 apply 가 복제 중인 인스턴스를 되돌림
    # - backup_configuration 은 provider 에서 Optional + Computed → 블록이 없으면 실제 값과 달라도 차이로 보지 않음
    # - ignore_changes 는 변수로 켜고 끌 수 없어 승격 후 백업을 켤 수 없게 되므로 쓰지 않음
    # - 한 번 켠 뒤 false 로 바꿔도 꺼지지 않음 (승격 후에만 true 로 바꾸므로 문제없음)
    dynamic "backup_configuration" {
      for_each = var.backup_enabled ? [1] : []
      content {
        enabled                        = true
        binary_log_enabled             = true
        transaction_log_retention_days = var.backup_retention_days

        backup_retention_settings {
          retained_backups = var.backup_retention_days
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [
      # 자동 확장으로 늘어난 크기를 되돌리지 않음
      settings[0].disk_size,
      # DMS 강등·승격이 바꾸는 복제 관련 값. 다른 팀원이 envs/gcp-prod 를 apply 해도 건드리지 않게 함
      # TODO: 팀 프로젝트 첫 DMS 실행에서 강등 후·승격 후 plan 으로 목록 확정 (README "확인 필요")
      master_instance_name,
      replica_configuration,
      instance_type,
      # DMS 가 시작하면 대상에 붙이는 라벨. 지우면 복제 중인 인스턴스를 patch 함 (2026-12-08 CDC 중 plan 에서 확인)
      settings[0].user_labels["goog-dms-instance"],
    ]
  }
}

# ---------------------------------------------------------------------------
# Secret Manager: 앱 DB 계정 항목만 만듦. 값(버전)은 사람이 등록 (DB 규칙 2장 시크릿)
# ---------------------------------------------------------------------------
resource "google_secret_manager_secret" "db_app" {
  secret_id = local.names.secret_app
  labels    = local.labels

  replication {
    auto {}
  }
}

# RDS 복제 계정(vetcore_repl) 비밀번호 항목. 값(버전)은 DMS 를 켜기 전에 사람이 등록
# - TF_VAR_ 로 넘기면 DMS 가 켜진 동안 모든 plan(CI·다른 팀원)에 비밀번호가 필요해짐 → 여기서 읽어 누가 plan 해도 같은 값
# - GCP 에 두므로 서울 리전 장애 중에도 읽힘
resource "google_secret_manager_secret" "dms_source" {
  secret_id = local.names.secret_repl
  labels    = local.labels

  replication {
    auto {}
  }
}

# CI plan SA(bootstrap/gcp, roles/viewer 라 시크릿 값을 못 읽음)에 이 항목 하나만 읽기 허용
resource "google_secret_manager_secret_iam_member" "dms_source_ci_plan" {
  secret_id = google_secret_manager_secret.dms_source.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${local.n.gcp_sa_ci_plan}@${google_secret_manager_secret.dms_source.project}.iam.gserviceaccount.com"
}

data "google_secret_manager_secret_version" "dms_source" {
  count = var.enable_dms ? 1 : 0

  secret = google_secret_manager_secret.dms_source.id
}

# ---------------------------------------------------------------------------
# DMS: RDS(VPN 경유) → Cloud SQL 연속 복제 (전체 적재 + CDC)
# ---------------------------------------------------------------------------
resource "google_database_migration_service_connection_profile" "rds_source" {
  count = var.enable_dms ? 1 : 0

  location              = var.region
  connection_profile_id = local.names.dms_src
  display_name          = local.names.dms_src
  labels                = local.labels

  # 연결 옵션(정적 IP 등)은 프로필에 넣지 않음. 넣으면 code 13 내부 오류 (PoC 11/23). 연결 방식은 작업에서 지정
  mysql {
    host     = var.rds_source_host
    port     = var.rds_source_port
    username = var.dms_source_username
    password = data.google_secret_manager_secret_version.dms_source[0].secret_data
  }
}

resource "google_database_migration_service_connection_profile" "cloudsql_dest" {
  count = var.enable_dms ? 1 : 0

  location              = var.region
  connection_profile_id = local.names.dms_dst
  display_name          = local.names.dms_dst
  labels                = local.labels

  # 위에서 만든 기존 인스턴스를 대상으로 씀 (비어 있어야 함)
  mysql {
    cloud_sql_id = google_sql_database_instance.standby.name
  }
}

resource "google_database_migration_service_migration_job" "this" {
  count = var.enable_dms ? 1 : 0

  location         = var.region
  migration_job_id = local.names.dms_job
  display_name     = local.names.dms_job
  labels           = local.labels

  type          = "CONTINUOUS"
  dump_type     = "LOGICAL"
  source        = google_database_migration_service_connection_profile.rds_source[0].name
  destination   = google_database_migration_service_connection_profile.cloudsql_dest[0].name
  desired_state = var.migration_job_desired_state

  # Cloud SQL(PSA 대역) → VPN → RDS 사설 IP
  vpc_peering_connectivity {
    vpc = var.network_id
  }
}
