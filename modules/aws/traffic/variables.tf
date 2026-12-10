variable "bucket_suffix" {
  description = "전역 고유 S3 버킷 접미사"
  type        = string
  default     = "kdt5aws2"
}

variable "log_retention_days" {
  description = "서울 통합 로그 버킷 Prefix별 보관 일수"
  type        = map(number)
  default = {
    cloudtrail = 365
    alb        = 180
    vpc-flow   = 180
    cloudfront = 180
  }
}

variable "waf_log_retention_days" {
  description = "us-east-1 CloudFront WAF 로그 버킷 보관 일수"
  type        = number
  default     = 180
}

variable "notice_noncurrent_retention_days" {
  description = "us-east-1 503 정적 공지 페이지 버킷 이전 버전 보관 일수"
  type        = number
  default     = 30
}

variable "abort_incomplete_multipart_days" {
  description = "미완료 멀티파트 업로드 자동 정리 일수"
  type        = number
  default     = 7
}

variable "enable_waf_bucket" {
  description = "us-east-1 CloudFront WAF 전용 S3 버킷 생성 여부"
  type        = bool
  default     = true
}

variable "enable_notice_bucket" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 생성 여부"
  type        = bool
  default     = true
}

# -----------------------------------------------------------------------------
# Route 53 헬스체크 · DR failover 레코드 (dns.tf)
# -----------------------------------------------------------------------------

variable "domain_name" {
  description = "Route 53 호스팅 영역 도메인 (edge 와 같은 값)"
  type        = string
  default     = "bespin-core.cloud"
}

variable "zone_id" {
  description = "Route 53 공개 호스팅 영역 ID (edge 출력 zone_id). 헬스체크만 만들 때는 null 가능"
  type        = string
  default     = null
}

variable "health_check_prefix" {
  description = "헬스체크 대상 이름 접두사 (edge cf_san_prefixes 의 health-aws, 단순 Alias 로 AWS 경로만 가리킴)"
  type        = string
  default     = "health-aws"
}

variable "health_check_path" {
  description = "헬스체크 경로 (nginx → WAS actuator dr 그룹)"
  type        = string
  default     = "/dr-health"
}

variable "create_alarm_health_check" {
  description = "알람용 헬스체크 생성 (레코드 미부착, ⑤ CloudWatch 알람 대상). failover 레코드와 따로 켤 수 있음"
  type        = bool
  default     = false
}

variable "alarm_health_check_enabled" {
  description = "알람용 헬스체크를 켜 둘지. false면 disabled(검사 중지, 리소스·ID는 유지 → ⑤ 알람 차원 HealthCheckId 그대로). 밤 teardown 때 false"
  type        = bool
  default     = true
}

variable "enable_failover_dns" {
  description = "apex failover(Primary CloudFront / Secondary GCP LB)·www → apex·dr 레코드와 전환용 헬스체크 생성. true 로 켜기 전 edge create_apex_www_alias = false 를 먼저 apply"
  type        = bool
  default     = false
}

variable "cloudfront_domain_name" {
  description = "failover Primary Alias 대상 (edge 출력 cloudfront_domain_name)"
  type        = string
  default     = null
}

variable "cloudfront_hosted_zone_id" {
  description = "failover Primary Alias 대상 영역 ID (edge 출력 cloudfront_hosted_zone_id)"
  type        = string
  default     = null
}

variable "gcp_lb_ip" {
  description = "GCP 외부 HTTPS LB 고정 IP (gcp-prod 출력 traffic_lb_ip_address). failover Secondary·dr. 레코드 대상"
  type        = string
  default     = null

  validation {
    # cidrnetmask 는 IPv4 전용 (cidrhost 는 IPv6 도 통과시킴). A 레코드 값이라 IPv4 만 허용
    condition     = var.gcp_lb_ip == null || can(cidrnetmask("${var.gcp_lb_ip}/32"))
    error_message = "gcp_lb_ip 는 IPv4 주소여야 합니다."
  }
}

variable "secondary_ttl" {
  description = "Secondary·dr. A 레코드 TTL(초). 전환·복귀 반영 시간에 영향"
  type        = number
  default     = 60
}

variable "gcp_cert_dns_auth_records" {
  description = "GCP Certificate Manager DNS 인증 CNAME (gcp-prod 출력 traffic_cert_dns_auth_records 그대로). 키 = 도메인"
  type = map(object({
    name = string
    type = string
    data = string
  }))
  default = {}
}

variable "dr_failover_active" {
  description = "true 면 전환용 헬스체크를 반전해 apex 를 GCP(Secondary)로 보냄. tfvars 에 넣지 말고 apply 때 -var 로만, dr_failover_confirm 과 함께"
  type        = bool
  default     = false
}

variable "dr_failover_confirm" {
  description = "전환 확인 문구. dr_failover_active = true 일 때 \"SWITCH-TO-GCP\" 여야 plan 통과"
  type        = string
  default     = ""
}

variable "alarm_sns_topic_arn" {
  description = "알람용 헬스체크 HealthCheckStatus 알람(us-east-1)을 보낼 SNS 주제 ARN (us-east-1). null 이면 알람만 만들고 알림은 보내지 않음"
  type        = string
  default     = null
}
