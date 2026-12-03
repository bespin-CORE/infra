# =============================================================================
# modules/aws/edge/waf.tf — CloudFront WAF (us-east-1, scope = CLOUDFRONT)
#
#   사용자 → CloudFront [WAF] → VPC origin → 내부 ALB → web 파드
#
#   waf_mode = "count" (기본): 모든 규칙이 차단하지 않고 집계·로그만 남김 (오탐 확인 기간)
#   waf_mode = "block"       : 로그로 오탐을 확인한 뒤 차단 전환
#
#   로그: traffic 모듈의 aws-waf-logs-* 버킷 (us-east-1, 버킷 정책은 traffic 에 있음)
#   요청 샘플(sampled requests)은 끔: 샘플에는 redacted_fields 가 적용되지 않아 authorization·cookie 가 그대로 보임
#   → 오탐 확인은 CloudWatch 지표(건수) + S3 로그(가림 적용)로 함
#   연결: CloudFront 배포의 web_acl_id (cloudfront.tf). 배포가 없으면 Web ACL 만 만들어 둠
# =============================================================================

locals {
  waf_count = var.waf_mode == "count"

  # AWS 관리형 규칙 그룹 (priority 순서대로 평가). WCU 합계 약 1,125 (기본 한도 1,500 안)
  waf_managed_rule_groups = {
    ip_reputation    = { priority = 10, name = "AWSManagedRulesAmazonIpReputationList" } # 25 WCU: 알려진 악성 IP·봇
    common           = { priority = 30, name = "AWSManagedRulesCommonRuleSet" }          # 700 WCU: OWASP 일반 (XSS, LFI, 본문 크기 등)
    known_bad_inputs = { priority = 40, name = "AWSManagedRulesKnownBadInputsRuleSet" }  # 200 WCU: Log4Shell 등 알려진 공격 패턴
    sqli             = { priority = 50, name = "AWSManagedRulesSQLiRuleSet" }            # 200 WCU: SQL 인젝션
  }
}

resource "aws_wafv2_web_acl" "cf" {
  count    = var.enable_waf ? 1 : 0
  provider = aws.us_east_1

  name        = local.names["waf_web_acl"]
  description = "VetCore CloudFront WAF - ${var.waf_mode}" # 괄호 불가 (AWS 설명 패턴)
  scope       = "CLOUDFRONT"

  # 규칙에 걸리지 않은 요청은 통과
  default_action {
    allow {}
  }

  # IP 당 요청 수 제한 (waf_rate_limit 회 / 5분). 관리형 규칙보다 먼저 평가
  rule {
    name     = "rate-limit-per-ip"
    priority = 20

    action {
      dynamic "count" {
        for_each = local.waf_count ? [1] : []
        content {}
      }
      dynamic "block" {
        for_each = local.waf_count ? [] : [1]
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.waf_rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.names["waf_web_acl"]}-rate-limit"
      sampled_requests_enabled   = false
    }
  }

  dynamic "rule" {
    for_each = local.waf_managed_rule_groups
    content {
      name     = rule.value.name
      priority = rule.value.priority

      # 규칙 그룹은 action 대신 override_action: count = 그룹 전체를 집계만, none = 그룹 자체 동작(차단) 사용
      override_action {
        dynamic "count" {
          for_each = local.waf_count ? [1] : []
          content {}
        }
        dynamic "none" {
          for_each = local.waf_count ? [] : [1]
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.value.name
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.names["waf_web_acl"]}-${replace(rule.key, "_", "-")}"
        sampled_requests_enabled   = false
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = local.names["waf_web_acl"]
    sampled_requests_enabled   = false
  }

  tags = merge(local.tags, { Name = local.names["waf_web_acl"] })
}

# -----------------------------------------------------------------------------
# WAF 로그 → S3 (traffic 모듈 aws-waf-logs-* 버킷, us-east-1)
#   규칙에 걸린 요청(BLOCK·COUNT)만 남김: count 모드에서 오탐 확인에 필요한 것만 저장해 로그량을 줄임
#   민감 헤더(authorization·cookie)는 로그에서 가림
# -----------------------------------------------------------------------------
resource "aws_wafv2_web_acl_logging_configuration" "cf" {
  # count 는 plan 때 정해지는 bool 만 사용 (버킷 ARN 은 같은 plan 에서 버킷을 만들면 unknown 이라 count 에 못 씀)
  count    = var.enable_waf && var.waf_logging_enabled ? 1 : 0
  provider = aws.us_east_1

  resource_arn            = aws_wafv2_web_acl.cf[0].arn
  log_destination_configs = [var.waf_log_bucket_arn]

  lifecycle {
    precondition {
      condition     = var.waf_log_bucket_arn != null
      error_message = "waf_logging_enabled = true 인데 waf_log_bucket_arn 이 없습니다 (traffic 모듈 enable_waf_bucket 확인)."
    }
  }

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  redacted_fields {
    single_header {
      name = "cookie"
    }
  }

  logging_filter {
    default_behavior = "DROP"

    filter {
      behavior    = "KEEP"
      requirement = "MEETS_ANY"

      condition {
        action_condition {
          action = "BLOCK"
        }
      }

      condition {
        action_condition {
          action = "COUNT"
        }
      }

      condition {
        action_condition {
          action = "EXCLUDED_AS_COUNT"
        }
      }
    }
  }
}
