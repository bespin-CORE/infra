# ---------------------------------------------------------------------------
# 네트워크 (envs/aws-prod에서는 module.vpc 출력으로 전달)
# ---------------------------------------------------------------------------
variable "vpc_id" {
  description = "Valkey 보안 그룹을 만들 VPC ID"
  type        = string
}

variable "cache_subnet_ids" {
  description = "sec 서브넷 ID 목록 (2a, 2c)"
  type        = list(string)

  validation {
    condition     = length(var.cache_subnet_ids) >= 2
    error_message = "Multi-AZ를 위해 서로 다른 AZ의 서브넷이 2개 이상 필요합니다."
  }
}

# ---------------------------------------------------------------------------
# 보안 그룹·6379 허용 출발지 (EKS 노드만, docs/역할분담.md ④)
# ---------------------------------------------------------------------------
variable "security_group_description" {
  description = "Valkey 보안 그룹 설명. 바꾸면 SG가 교체됨"
  type        = string
  default     = "ElastiCache Valkey 6379"
}

variable "allowed_security_group_ids" {
  description = "6379를 허용할 출발지 SG. 키는 규칙 이름으로 고정 (예: { eks = module.eks.<클러스터 SG> })"
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# 복제 그룹
# ---------------------------------------------------------------------------
variable "engine_version" {
  description = "Valkey 엔진 버전 (docs/agent_infra_v2.md: valkey 8.0)"
  type        = string
  default     = "8.0"
}

variable "parameter_group_family" {
  description = "파라미터 그룹 패밀리. engine_version 메이저와 맞춤"
  type        = string
  default     = "valkey8"
}

variable "node_type" {
  description = "노드 타입 (세션·소규모 캐시 기준 임시값, 부하 테스트로 검증 예정)"
  type        = string
  default     = "cache.t4g.small"
}

variable "num_cache_clusters" {
  description = "노드 수 (기본 1개 + 복제본). 자동 장애 조치·Multi-AZ에는 2 이상 필요"
  type        = number
  default     = 2

  validation {
    condition     = var.num_cache_clusters >= 2
    error_message = "복제본 1개 이상(노드 2개 이상)이 필요합니다 (자동 장애 조치·Multi-AZ)."
  }
}

variable "port" {
  description = "Valkey 포트"
  type        = number
  default     = 6379
}

variable "kms_key_id" {
  description = "저장 데이터 암호화 KMS 키 ARN. null이면 AWS 관리형 키"
  type        = string
  default     = null
}

variable "auth_token_version" {
  description = "AUTH 토큰 버전. 올리면 새 토큰을 만들어 Valkey와 시크릿에 함께 반영 (교체)"
  type        = number
  default     = 1
}

variable "auth_token_update_strategy" {
  description = "토큰 교체 방식. ROTATE = 이전 토큰도 계속 허용 (교체 중 끊김 없음), SET = 새 토큰만 허용"
  type        = string
  default     = "ROTATE"

  validation {
    condition     = contains(["ROTATE", "SET"], var.auth_token_update_strategy)
    error_message = "auth_token_update_strategy는 ROTATE 또는 SET만 허용합니다."
  }
}

variable "notify_keyspace_events" {
  description = "키스페이스 알림. Spring Session 인덱스 저장소가 세션 만료·삭제 이벤트를 받으려면 Egx 필요 (ElastiCache는 CONFIG 명령을 막으므로 파라미터 그룹에서 설정)"
  type        = string
  default     = "Egx"
}

variable "extra_parameters" {
  description = "추가 파라미터 (이름 = 값)"
  type        = map(string)
  default     = {}
}

# ---------------------------------------------------------------------------
# 백업·유지보수
# ---------------------------------------------------------------------------
variable "snapshot_retention_limit" {
  description = "자동 스냅샷 보존 일수 (0 = 끔). 세션·캐시는 잃어도 재로그인·재조회로 복구되므로 기본 끔"
  type        = number
  default     = 0
}

variable "snapshot_window" {
  description = "스냅샷 시간대 (UTC). snapshot_retention_limit > 0일 때만 사용. 19:00 = KST 04:00"
  type        = string
  default     = "19:00-20:00"
}

variable "maintenance_window" {
  description = "유지보수 시간대 (UTC). RDS(mon:18:00)와 겹치지 않게 mon:20:00 = KST 화 05:00"
  type        = string
  default     = "mon:20:00-mon:21:00"
}

variable "auto_minor_version_upgrade" {
  description = "마이너 버전 자동 업그레이드 (유지보수 시간대에 적용)"
  type        = bool
  default     = true
}

variable "apply_immediately" {
  description = "true면 변경을 즉시 적용. 기본은 유지보수 시간대 적용"
  type        = bool
  default     = false
}

# ---------------------------------------------------------------------------
# 로그
# ---------------------------------------------------------------------------
variable "slowlog_retention_days" {
  description = "슬로 로그 CloudWatch 보존 일수 (팀 기준 확정 전 임시값)"
  type        = number
  default     = 14
}

# ---------------------------------------------------------------------------
# 시크릿 (Terraform이 토큰을 만들어 write-only로 넣음, state에 값 없음)
# ---------------------------------------------------------------------------
variable "secret_recovery_window_days" {
  description = "시크릿 삭제 대기 일수"
  type        = number
  default     = 7
}

# ---------------------------------------------------------------------------
# 알람 (임계값은 부하 테스트 후 조정)
# ---------------------------------------------------------------------------
variable "enable_alarms" {
  description = "Valkey CloudWatch 알람 생성 여부"
  type        = bool
  default     = true
}

variable "alarm_sns_topic_arn" {
  description = "알람을 보낼 SNS 주제 ARN. null이면 알람만 만들고 알림은 보내지 않음"
  type        = string
  default     = null
}

variable "alarm_memory_percent" {
  description = "메모리 사용률 경보 기준 (%)"
  type        = number
  default     = 80
}
