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
  armor_preview      = var.armor_mode == "preview"
  armor_rate_preview = var.armor_rate_limit_mode == "preview"

  # 요청 수 제한. IP = IP 하나 기준, ALL = 모든 요청 합계 기준 (전체 용량 보호)
  #   priority 는 WAF 규칙(1000~1400)보다 뒤(1500~)여야 함: throttle 의 conform_action 은 allow 라서, 한도 안의 요청은
  #   거기서 정책 평가가 끝남 → 앞에 두면 enforce 때 WAF 규칙이 건너뛰어짐 (preview 에서는 평가가 이어져 드러나지 않음)
  #   expr 가 null 이면 모든 요청(SRC_IPS_V1 *), 아니면 그 식에 맞는 요청만 셈
  #   total 은 정적 경로(/resources/·/webjars/)를 뺌: 한도는 앱(WAS) 용량 기준이고 k6 측정 RPS 가 동적 요청이라 같은 기준으로 맞춤
  #   (GCP 는 CDN 이 없어 정적 요청도 WEB 까지 오지만, 정적은 nginx 가 바로 응답하는 작은 부하. 정적 비율은 preview 로그로 확인)
  #   기본은 로그인(1500) + 전체 ALL(1600). armor_per_ip_limit_enabled = true 면 전체 대신 IP별(1610)을 만듦.
  #   conform_action = allow 에서 평가가 끝나므로 전체·IP별은 하나만 선택해야 동적 요청에도 선택한 한도가 적용됨.
  armor_rate_rules = {
    login = {
      priority = 1500, key = "IP", limit = var.armor_login_rate_limit, interval = var.armor_login_rate_limit_interval_sec,
      expr     = "request.path == '/login' && request.method == 'POST'"
    }
    per-ip = { priority = 1610, key = "IP", limit = var.armor_rate_limit_per_ip, interval = var.armor_rate_limit_interval_sec, expr = null }
    total = {
      priority = 1600, key = "ALL", limit = var.armor_rate_limit_total, interval = var.armor_rate_limit_interval_sec,
      expr     = "!(request.path.startsWith('/resources/') || request.path.startsWith('/webjars/'))"
    }
  }

  # AWS WAF 관리형 규칙 그룹과 짝을 맞춤 (CRS 4.22, sensitivity 1 = 오탐이 가장 적은 단계, 기본값은 4)
  #   AWS SQLiRuleSet          → sqli
  #   AWS CommonRuleSet        → xss, lfi, rce
  #   AWS KnownBadInputs       → cve-canary (Log4Shell 등)
  #   AWS IpReputationList     → 대응 없음 (Standard 티어에는 위협 인텔리전스가 없음, Enterprise 기능)
  # 규칙 이름: https://docs.cloud.google.com/armor/docs/waf-rules
  armor_waf_rules = {
    # sqli 오탐 1건(12/11 k6 POST /reservations, libinjection 942100): 폼마다 붙는 무작위 CSRF 토큰(_csrf)이 원인으로 추정
    #   그 규칙에서 _csrf 값만 검사에서 뺌 (다른 필드·규칙은 그대로). query param 제외는 POST 본문 파라미터에도 적용됨
    #   추정이 틀리면 enforce 때 403 이 다시 나므로, enforce 전에 preview 로그에서 942100 재발 여부를 확인
    sqli = {
      priority   = 1000
      expression = "evaluatePreconfiguredWaf('sqli-v422-stable', {'sensitivity': 1})"
      exclusion  = { rule_set = "sqli-v422-stable", rule_ids = ["owasp-crs-v042200-id942100-sqli"], query_param = "_csrf" }
    }
    xss = { priority = 1100, expression = "evaluatePreconfiguredWaf('xss-v422-stable', {'sensitivity': 1})", exclusion = null }
    lfi = { priority = 1200, expression = "evaluatePreconfiguredWaf('lfi-v422-stable', {'sensitivity': 1})", exclusion = null }
    rce = { priority = 1300, expression = "evaluatePreconfiguredWaf('rce-v422-stable', {'sensitivity': 1})", exclusion = null }
    cve = { priority = 1400, expression = "evaluatePreconfiguredWaf('cve-canary', {'sensitivity': 1})", exclusion = null }
  }
}

resource "google_compute_security_policy" "armor" {
  count = var.enable_armor ? 1 : 0

  project     = var.gcp_project_id
  name        = local.n.gcp_armor_policy
  description = "Owner: ${var.owner}. DR app backend L7 WAF - ${var.armor_mode}"
  type        = "CLOUD_ARMOR"

  # 부하 테스트(k6) 출발지 허용 (priority 800, 요청 수 제한·WAF 규칙보다 먼저 → 이 IP 는 어떤 규칙에도 안 걸림)
  #   armor_exempt_cidrs 가 비어 있으면(기본) 규칙을 만들지 않음. IP 는 공개 레포에 커밋하지 않고 -var·tfvars 로만 넘김
  #   429 동작을 k6 로 확인할 때는 빈 목록으로 apply 해서 예외를 잠시 뺌
  dynamic "rule" {
    for_each = nonsensitive(length(var.armor_exempt_cidrs) > 0) ? [1] : []
    content {
      action      = "allow"
      priority    = 800
      description = "Allow load test source"

      match {
        versioned_expr = "SRC_IPS_V1"
        config {
          src_ip_ranges = var.armor_exempt_cidrs
        }
      }
    }
  }

  # 요청 수 제한 (throttle, priority 1500·1600·1610). armor_rate_limit_mode 로 WAF 규칙(armor_mode)과 따로 preview·enforce
  #   enforce 면 초과 요청에 429 → URL map 오류 응답 정책이 대기 페이지(busy.html)로 바꿔 보여 줌 (main.tf)
  #   한도는 부하 테스트로 확정: IP 별 = 사용자 한 명의 정상 사용량, 전체(ALL) = GCP 가 버티는 한도보다 조금 아래
  #   AWS WAF 요청 수 제한(modules/aws/edge/waf.tf)과 같은 기본값 (IP당). 전체는 GCP k6 실측(12/11) 500 RPS
  dynamic "rule" {
    for_each = {
      for k, v in local.armor_rate_rules : k => v
      if k == "login" || (var.armor_per_ip_limit_enabled ? k == "per-ip" : k == "total")
    }
    content {
      action      = "throttle"
      priority    = rule.value.priority
      preview     = local.armor_rate_preview
      description = "Rate limit ${rule.key}"

      match {
        versioned_expr = rule.value.expr == null ? "SRC_IPS_V1" : null
        dynamic "config" {
          for_each = rule.value.expr == null ? [1] : []
          content {
            src_ip_ranges = ["*"]
          }
        }
        dynamic "expr" {
          for_each = rule.value.expr == null ? [] : [1]
          content {
            expression = rule.value.expr
          }
        }
      }

      rate_limit_options {
        conform_action = "allow"
        exceed_action  = "deny(429)"
        enforce_on_key = rule.value.key

        rate_limit_threshold {
          count        = rule.value.limit
          interval_sec = rule.value.interval
        }
      }
    }
  }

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

      dynamic "preconfigured_waf_config" {
        for_each = rule.value.exclusion == null ? [] : [rule.value.exclusion]
        content {
          exclusion {
            target_rule_set = preconfigured_waf_config.value.rule_set
            target_rule_ids = preconfigured_waf_config.value.rule_ids
            request_query_param {
              operator = "EQUALS"
              value    = preconfigured_waf_config.value.query_param
            }
          }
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

