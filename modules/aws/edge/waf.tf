# =============================================================================
# modules/aws/edge/waf.tf — CloudFront WAF (us-east-1, scope = CLOUDFRONT)
#
#   사용자 → CloudFront [WAF] → VPC origin → 내부 ALB → web 파드
#
#   waf_mode = "count" (기본): 모든 규칙이 차단하지 않고 집계·로그만 남김 (오탐 확인 기간)
#   waf_mode = "block"       : 로그로 오탐을 확인한 뒤 차단 전환
#   요청 수 제한(priority 20·21): waf_rate_limit_mode 로 따로 count·block. block 이면 429 대기 페이지 (README 참고)
#   부하 테스트 예외(priority 5): waf_exempt_cidrs 의 IP(k6 출발지)는 allow 로 끝나서 어떤 규칙에도 안 걸림
#
#   로그: traffic 모듈의 aws-waf-logs-* 버킷 (us-east-1, 버킷 정책은 traffic 에 있음)
#   요청 샘플(sampled requests)은 끔: 샘플에는 redacted_fields 가 적용되지 않아 authorization·cookie 가 그대로 보임
#   → 오탐 확인은 CloudWatch 지표(건수) + S3 로그(가림 적용)로 함
#   연결: CloudFront 배포의 web_acl_id (cloudfront.tf). 배포가 없으면 Web ACL 만 만들어 둠
# =============================================================================

locals {
  waf_count      = var.waf_mode == "count"
  waf_rate_count = var.waf_rate_limit_mode == "count"

  # 부하 테스트(k6) 출발지 예외. 목록이 비면(기본) IP 세트·규칙을 만들지 않음 (값은 sensitive 라 개수만 꺼내 씀)
  waf_exempt = var.enable_waf && nonsensitive(length(var.waf_exempt_cidrs) > 0)

  # 요청 수 제한 (rate-based). IP = IP 하나 기준, CONSTANT = 모든 요청 합계 기준 (전체 용량 보호)
  #   한도는 부하 테스트로 확정: IP 별 = 사용자 한 명의 정상 사용량, 전체 = GCP 가 버티는 한도보다 조금 아래
  # 전체 한도에서 세지 않는 경로: 대기 페이지 + 정적 파일 (앱 경로 /resources/·/webjars/ 는 12/12 실제 페이지에서 확인)
  waf_rate_total_excluded_prefixes = ["/notice/", "/resources/", "/webjars/"]

  waf_rate_rules = {
    rate-ip    = { priority = 20, name = "RateLimitPerIp", key = "IP", limit = var.waf_rate_limit_per_ip, exclude_static = false }
    rate-total = { priority = 21, name = "RateLimitTotal", key = "CONSTANT", limit = var.waf_rate_limit_total, exclude_static = true }
  }

  # AWS 관리형 규칙 그룹 (priority 순서대로 평가). WCU 합계 약 1,225 (기본 한도 1,500 안)
  waf_managed_rule_groups = {
    ip_reputation    = { priority = 10, name = "AWSManagedRulesAmazonIpReputationList" } # 25 WCU: 알려진 악성 IP·봇
    common           = { priority = 30, name = "AWSManagedRulesCommonRuleSet" }          # 700 WCU: OWASP 일반 (XSS, LFI, 본문 크기 등)
    known_bad_inputs = { priority = 40, name = "AWSManagedRulesKnownBadInputsRuleSet" }  # 200 WCU: Log4Shell 등 알려진 공격 패턴
    sqli             = { priority = 50, name = "AWSManagedRulesSQLiRuleSet" }            # 200 WCU: SQL 인젝션
    unix             = { priority = 60, name = "AWSManagedRulesUnixRuleSet" }            # 100 WCU: OS 명령 주입 (UNIXShellCommandsVariables 쿼리·본문·헤더)
  }
}

# 부하 테스트(k6) 출발지 IP 세트. IP 는 공개 레포에 커밋하지 않고 -var·tfvars 로만 넘김
resource "aws_wafv2_ip_set" "exempt" {
  count    = local.waf_exempt ? 1 : 0
  provider = aws.us_east_1

  name               = "${local.names["waf_web_acl"]}-loadtest"
  description        = "Load test source exempt from all WAF rules"
  scope              = "CLOUDFRONT"
  ip_address_version = "IPV4"
  addresses          = var.waf_exempt_cidrs
  tags               = local.tags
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

  # 429 대기 응답 본문 (WAF 한도 4KB). 작은 HTML 이 /notice/busy.html(디자인 페이지)을 불러와 같은 주소에서 바꿔 그림
  custom_response_body {
    key          = "busy"
    content      = file("${path.module}/notice/busy-waf.html")
    content_type = "TEXT_HTML"
  }

  # 부하 테스트(k6) 출발지 허용 (priority 5, 모든 규칙보다 먼저). allow 는 평가를 끝내서 요청 수 제한·관리형 규칙에 안 걸림
  #   429 동작을 k6 로 확인할 때는 waf_exempt_cidrs 를 빈 목록으로 apply 해서 예외를 잠시 뺌
  dynamic "rule" {
    for_each = local.waf_exempt ? [1] : []
    content {
      name     = "AllowLoadTestSource"
      priority = 5

      action {
        allow {}
      }

      statement {
        ip_set_reference_statement {
          arn = aws_wafv2_ip_set.exempt[0].arn
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.names["waf_web_acl"]}-loadtest"
        sampled_requests_enabled   = false
      }
    }
  }

  # 요청 수 제한 (priority 20·21, 관리형 규칙보다 먼저). waf_rate_limit_mode 로 count·block 을 따로 바꿈
  #   /notice/* 는 세지 않음: 대기 페이지를 불러오는 요청까지 막으면 화면이 안 바뀜
  dynamic "rule" {
    for_each = local.waf_rate_rules
    content {
      name     = rule.value.name
      priority = rule.value.priority

      action {
        dynamic "count" {
          for_each = local.waf_rate_count ? [1] : []
          content {}
        }
        dynamic "block" {
          for_each = local.waf_rate_count ? [] : [1]
          content {
            custom_response {
              response_code            = 429
              custom_response_body_key = "busy"
            }
          }
        }
      }

      statement {
        rate_based_statement {
          limit                 = rule.value.limit
          aggregate_key_type    = rule.value.key
          evaluation_window_sec = var.waf_rate_limit_window_sec

          # IP 별 한도: /notice/ 만 뺌 (정적 파일 요청도 세서 한 IP 의 과도한 요청을 막음)
          dynamic "scope_down_statement" {
            for_each = rule.value.exclude_static ? [] : [1]
            content {
              not_statement {
                statement {
                  byte_match_statement {
                    search_string         = "/notice/"
                    positional_constraint = "STARTS_WITH"
                    field_to_match {
                      uri_path {}
                    }
                    text_transformation {
                      priority = 0
                      type     = "NONE"
                    }
                  }
                }
              }
            }
          }

          # 전체 한도: /notice/ + 정적 경로(/resources/·/webjars/) 를 뺌. 전체 한도는 앱(WAS) 처리 용량 기준이라
          #   k6 측정 RPS(동적 요청)와 같은 기준으로 맞추기 위함. 정적 파일은 CloudFront 가 응답해 앱에 부담이 작음
          dynamic "scope_down_statement" {
            for_each = rule.value.exclude_static ? [1] : []
            content {
              not_statement {
                statement {
                  or_statement {
                    # DR 경보는 전체 트래픽 제한과 무관하게 오리진 상태를 측정해야 함.
                    statement {
                      byte_match_statement {
                        search_string         = "/dr-health"
                        positional_constraint = "EXACTLY"
                        field_to_match {
                          uri_path {}
                        }
                        text_transformation {
                          priority = 0
                          type     = "NONE"
                        }
                      }
                    }
                    dynamic "statement" {
                      for_each = local.waf_rate_total_excluded_prefixes
                      content {
                        byte_match_statement {
                          search_string         = statement.value
                          positional_constraint = "STARTS_WITH"
                          field_to_match {
                            uri_path {}
                          }
                          text_transformation {
                            priority = 0
                            type     = "NONE"
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.names["waf_web_acl"]}-${rule.key}"
        sampled_requests_enabled   = false
      }
    }
  }

  # 로그인 시도 제한 (priority 22): POST /login 을 IP 별로 센다. 비밀번호 대입 방어 (12/12 WAF 로그에 /login 반복 접속 확인)
  #   정상 사용자는 5분에 20번 로그인하지 않음. 요청 수 제한과 같은 모드(waf_rate_limit_mode)로 count·block
  rule {
    name     = "RateLimitLogin"
    priority = 22

    action {
      dynamic "count" {
        for_each = local.waf_rate_count ? [1] : []
        content {}
      }
      dynamic "block" {
        for_each = local.waf_rate_count ? [] : [1]
        content {
          custom_response {
            response_code            = 429
            custom_response_body_key = "busy"
          }
        }
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.waf_login_rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = var.waf_login_rate_limit_window_sec

        scope_down_statement {
          and_statement {
            statement {
              byte_match_statement {
                search_string         = "/login"
                positional_constraint = "EXACTLY"
                field_to_match {
                  uri_path {}
                }
                text_transformation {
                  priority = 0
                  type     = "URL_DECODE" # /%6cogin 등도 앱이 해석하는 /login 과 같은 한도로 집계
                }
              }
            }
            statement {
              byte_match_statement {
                search_string         = "POST"
                positional_constraint = "EXACTLY"
                field_to_match {
                  method {}
                }
                text_transformation {
                  priority = 0
                  type     = "NONE"
                }
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.names["waf_web_acl"]}-rate-login"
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
