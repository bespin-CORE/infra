# =============================================================================
# modules/gcp/traffic/armor.tf — Cloud Armor 보안 정책 (Standard 티어)
#
#   평소:      사용자 → Route 53 보조 → GCP 외부 LB → 공지 버킷 (정적, 정책 없음)
#   DR 전환 후: 사용자 → Route 53 보조 → GCP 외부 LB [Cloud Armor] → GKE 앱 백엔드
#
#   왜: AWS 쪽은 CloudFront WAF(modules/aws/edge/waf.tf)가 L7 을 막는데,
#       DR 경로는 CloudFront 를 거치지 않아서 GKE 로 넘긴 뒤 L7 방어가 비게 됨 → 같은 역할의 규칙을 GCP 에 둠
#   L3/L4 DDoS 는 전역 외부 Application LB 기본 방어가 티어와 상관없이 자동 적용 (여기서 설정할 것 없음)
#
#   armor_mode = "preview" (기본): 규칙에 걸려도 차단하지 않고 LB 로그에만 남김 (AWS waf_mode = count 와 같은 역할)
#   armor_mode = "enforce"       : 로그로 오탐을 확인한 뒤 403 차단
#
#   연결: google_compute_backend_service.app 의 security_policy (enable_armor = true 면 이 정책, false 면 cloud_armor_policy_self_link)
#         공지 버킷(backend bucket)은 정적 파일만 응답해서 붙이지 않음
#   로그: backend_service.app 의 log_config(전체 요청 기록) 로 preview 결과가 Cloud Logging 에 남음 (jsonPayload.previewSecurityPolicy)
#
#   비용 (Standard): 정책 1개 월 약 $5 + 규칙 1개 월 약 $1 + 요청 100만 건당 $0.75
#                    (https://cloud.google.com/armor/pricing)
# =============================================================================

locals {
  armor_preview = var.armor_mode == "preview"

  # AWS WAF 관리형 규칙 그룹과 짝을 맞춤 (CRS 4.22, sensitivity 1 = 오탐이 가장 적은 단계, 기본값은 4)
  #   AWS SQLiRuleSet          → sqli
  #   AWS CommonRuleSet        → xss, lfi, rce
  #   AWS KnownBadInputs       → cve-canary (Log4Shell 등)
  #   AWS IpReputationList     → 대응 없음 (Standard 티어에는 위협 인텔리전스가 없음, Enterprise 기능)
  # 규칙 이름: https://docs.cloud.google.com/armor/docs/waf-rules
  armor_waf_rules = {
    sqli = { priority = 1000, expression = "evaluatePreconfiguredWaf('sqli-v422-stable', {'sensitivity': 1})" }
    xss  = { priority = 1100, expression = "evaluatePreconfiguredWaf('xss-v422-stable', {'sensitivity': 1})" }
    lfi  = { priority = 1200, expression = "evaluatePreconfiguredWaf('lfi-v422-stable', {'sensitivity': 1})" }
    rce  = { priority = 1300, expression = "evaluatePreconfiguredWaf('rce-v422-stable', {'sensitivity': 1})" }
    cve  = { priority = 1400, expression = "evaluatePreconfiguredWaf('cve-canary', {'sensitivity': 1})" }
  }
}

resource "google_compute_security_policy" "armor" {
  count = var.enable_armor ? 1 : 0

  project     = var.gcp_project_id
  name        = local.n.gcp_armor_policy
  description = "Owner: ${var.owner}. DR app backend L7 WAF - ${var.armor_mode}"
  type        = "CLOUD_ARMOR"

  # IP 당 요청 수 제한(rate limit)은 AWS WAF 와 같이 부하테스트 후 한도를 정해 추가 예정 (priority 900 비워 둠)
  #   넣을 때 k6 부하 발생기 IP 는 예외 규칙(더 낮은 priority 의 allow)으로 먼저 빼야 함

  dynamic "rule" {
    for_each = local.armor_waf_rules
    content {
      action      = "deny(403)"
      priority    = rule.value.priority
      preview     = local.armor_preview
      description = "Preconfigured WAF ${rule.key}"

      match {
        expr {
          expression = rule.value.expression
        }
      }
    }
  }

  # 기본 규칙 (필수, 가장 낮은 우선순위): 규칙에 걸리지 않은 요청은 통과
  rule {
    action      = "allow"
    priority    = 2147483647
    description = "Default allow"

    match {
      versioned_expr = "SRC_IPS_V1"
      config {
        src_ip_ranges = ["*"]
      }
    }
  }
}

