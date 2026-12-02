# ---------------------------------------------------------------------------
# 네트워크 (envs/aws-prod에서는 module.vpc 출력으로 전달)
# ---------------------------------------------------------------------------
variable "vpc_id" {
  description = "RDS 보안 그룹을 만들 VPC ID"
  type        = string
}

variable "db_subnet_ids" {
  description = "sec 서브넷 ID 목록 (2a, 2c)"
  type        = list(string)

  validation {
    condition     = length(var.db_subnet_ids) >= 2
    error_message = "Multi-AZ를 위해 서로 다른 AZ의 서브넷이 2개 이상 필요합니다."
  }
}

# ---------------------------------------------------------------------------
# 보안 그룹·3306 허용 출발지 (docs/db_rule.md 2장)
# ---------------------------------------------------------------------------
variable "create_security_group" {
  description = "true면 이 모듈이 RDS 보안 그룹을 만든다. false면 security_group_id의 기존 SG를 쓴다."
  type        = bool
  default     = true
}

variable "security_group_id" {
  description = "create_security_group = false일 때 사용할 기존 RDS 보안 그룹 ID"
  type        = string
  default     = null

  validation {
    condition     = var.create_security_group || var.security_group_id != null
    error_message = "create_security_group = false이면 security_group_id를 지정해야 합니다."
  }
}

variable "security_group_description" {
  description = "RDS 보안 그룹 설명. 기존 SG를 import할 때는 실제 설명과 같아야 함 (다르면 SG가 교체됨)"
  type        = string
  default     = "RDS MySQL 3306"
}

variable "allowed_security_group_ids" {
  description = "3306을 허용할 출발지 SG. 키는 규칙 이름으로 고정 (예: { mgmt = \"sg-..\", eks = \"sg-..\" }). EKS SG는 클러스터 생성 후 추가"
  type        = map(string)
  default     = {}
}

variable "allowed_cidr_blocks" {
  description = "3306을 허용할 출발지 CIDR. 키는 규칙 이름 (예: { replication = \"10.x.x.x/24\" })"
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# 인스턴스
# ---------------------------------------------------------------------------
variable "engine_version" {
  description = "MySQL 엔진 버전 (자동 마이너 업그레이드 끔)"
  type        = string
  default     = "8.4.13"
}

variable "instance_class" {
  description = "RDS 인스턴스 클래스 (2026-11-26 db.m6i.large 확정, 부하 테스트로 검증 예정)"
  type        = string
  default     = "db.m6i.large"
}

variable "multi_az" {
  description = "Multi-AZ DB 인스턴스 (대기 1대)"
  type        = bool
  default     = true
}

variable "allocated_storage" {
  description = "초기 스토리지 (GiB)"
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "스토리지 자동 확장 상한 (GiB)"
  type        = number
  default     = 100
}

variable "kms_key_id" {
  description = "스토리지 암호화 KMS 키 ARN. null이면 AWS 관리형 키 alias/aws/rds"
  type        = string
  default     = null
}

variable "db_name" {
  description = "최초 생성 DB 이름"
  type        = string
  default     = "vetcore"
}

variable "master_username" {
  description = "마스터 사용자 이름"
  type        = string
  default     = "admin"
}

variable "manage_master_user_password" {
  description = "마스터 암호를 Secrets Manager가 관리 (팀 규칙: true만 사용). 현재 RDS는 임시로 사용자 관리라 import 시점에만 false로 맞출 수 있음"
  type        = bool
  default     = true
}

variable "ca_cert_identifier" {
  description = "RDS CA 인증서"
  type        = string
  default     = "rds-ca-rsa2048-g1"
}

variable "option_group_name" {
  description = "옵션 그룹 (기본 그룹 사용)"
  type        = string
  default     = "default:mysql-8-4"
}

# ---------------------------------------------------------------------------
# 파라미터 그룹
# ---------------------------------------------------------------------------
variable "parameter_group_description" {
  description = "파라미터 그룹 설명. 바꾸면 파라미터 그룹이 교체되므로 기존 값 유지"
  type        = string
  default     = "VetCore RDS MySQL 8.4 - binlog for GCP DMS"
}

variable "long_query_time" {
  description = "슬로 쿼리 기준 (초)"
  type        = string
  default     = "1"
}

variable "extra_parameters" {
  description = "추가 DB 파라미터 (이름 = 값). apply_method는 immediate"
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# 백업·유지보수 (docs/db_rule.md 7장)
# ---------------------------------------------------------------------------
variable "backup_retention_period" {
  description = "자동 백업·PITR 보존 일수"
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_period >= 1
    error_message = "자동 백업을 끄면 binlog가 남지 않습니다. 1 이상이어야 합니다."
  }
}

variable "backup_window" {
  description = "백업 시간대 (UTC). 17:09-17:39 = KST 02:09"
  type        = string
  default     = "17:09-17:39"
}

variable "maintenance_window" {
  description = "유지보수 시간대 (UTC). mon:18:00 = KST 화 03:00"
  type        = string
  default     = "mon:18:00-mon:18:30"
}

variable "apply_immediately" {
  description = "true면 변경을 즉시 적용 (Multi-AZ 클래스 변경 시 1~2분 끊김). 기본은 유지보수 시간대 적용"
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------
# 로그·모니터링
# ---------------------------------------------------------------------------
variable "error_log_retention_days" {
  description = "에러 로그 CloudWatch 보존 일수 (팀 기준 확정 전 임시값)"
  type        = number
  default     = 14
}

variable "slowquery_log_retention_days" {
  description = "슬로 쿼리 CloudWatch 로그 보존 일수 (팀 기준 확정 전 임시값)"
  type        = number
  default     = 14
}

variable "database_insights_mode" {
  description = "Database Insights 모드 (standard | advanced)"
  type        = string
  default     = "standard"
}

variable "performance_insights_enabled" {
  description = "Performance Insights 사용 여부"
  type        = bool
  default     = false
}

variable "monitoring_interval" {
  description = "Enhanced Monitoring 주기 (초, 0이면 끔)"
  type        = number
  default     = 0
}

# ---------------------------------------------------------------------------
# 시크릿 항목 (값은 콘솔 입력, Terraform은 항목만 생성)
# ---------------------------------------------------------------------------
variable "secret_names" {
  description = "Secrets Manager 항목 이름 목록. db/repl = DMS 복제 + 전환 후 최종 덤프 공용 계정 (db/dump 따로 두지 않음)"
  type        = list(string)
  default     = ["vetcore/prod/db/app", "vetcore/prod/db/exporter", "vetcore/prod/db/repl"]
}

variable "secret_recovery_window_days" {
  description = "시크릿 삭제 대기 일수"
  type        = number
  default     = 7
}

# ---------------------------------------------------------------------------
# 알람 (임계값은 부하 테스트 후 조정)
# ---------------------------------------------------------------------------
variable "enable_alarms" {
  description = "RDS CloudWatch 알람 생성 여부"
  type        = bool
  default     = true
}

variable "alarm_sns_topic_arn" {
  description = "알람을 보낼 SNS 주제 ARN (module.traffic 출력). null이면 알람만 만들고 알림은 보내지 않음"
  type        = string
  default     = null
}

variable "alarm_cpu_percent" {
  description = "CPU 사용률 경보 기준 (%)"
  type        = number
  default     = 80
}

variable "alarm_freeable_memory_bytes" {
  description = "가용 메모리 경보 기준 (바이트, 기본 512MiB)"
  type        = number
  default     = 536870912
}

variable "alarm_free_storage_bytes" {
  description = "남은 스토리지 경보 기준 (바이트, 기본 1GiB). 자동 확장 시작점(할당량의 10%)보다 낮게 두어 확장 실패·상한 도달 때만 울림"
  type        = number
  default     = 1073741824
}
