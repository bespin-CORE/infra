# =============================================================================
# modules/aws/traffic/dns.tf — Route 53 헬스체크 · DR failover 레코드 (Q39)
#
# 헬스체크 2개 (Q39, 11/25 결정)
#   1) 알람용  : health-aws.<도메인>/dr-health 를 실제로 검사 (HTTPS, 30초 × 3회). 레코드에 붙이지 않음
#                → ⑤ 가 us-east-1 CloudWatch 알람(HealthCheckStatus) → SNS → Slack 으로 연결
#   2) 전환용  : apex Primary 레코드에 붙임. 항상 disabled = true (검사하지 않고 "항상 정상"으로 간주)
#                → 자동 전환 없음. DR 확정 시 invert 만 true 로 바꿔 "항상 비정상" → Secondary(GCP LB)로 전환
#                (AWS 문서: disabled 헬스체크는 항상 healthy, 트래픽을 끊으려면 invert 를 바꿈 —
#                 AWS 가 실제로 죽어 있어도 결과가 같아 수동 전환이 확실함)
#
# failover 레코드 (enable_failover_dns = true)
#   - apex A  Primary   → CloudFront (Alias, 전환용 헬스체크)
#   - apex A  Secondary → GCP 외부 HTTPS LB 고정 IP (TTL 60)
#   - www  A  → apex Alias (전환을 그대로 따라감)
#   - dr   A  → GCP LB IP (전환 전 시험 경로, 런북 8단계)
#   - GCP Certificate Manager DNS 인증 CNAME (apex·www·dr)
#   - AAAA 는 만들지 않음: GCP LB 가 IPv4 만 쓰므로 전환 뒤 IPv6 로 AWS 에 남는 경로를 없앰
#   - edge 의 apex·www Alias 와 같은 이름이라, 켤 때는 edge 쪽을 먼저 지우고(apply -target=module.edge) 전체 apply
#     (README "DR failover 레코드 켜기")
# =============================================================================

locals {
  hc_names = {
    alarm    = "${module.naming.prefix}-pub-web-r53-hc-alarm"
    failover = module.naming.names.r53_hc_primary
  }

  health_check_fqdn = "${var.health_check_prefix}.${var.domain_name}"
}

# -----------------------------------------------------------------------------
# 전환 가드: 실수로 GCP 로 넘기는 것을 막음
# - dr_failover_active = true 만 바꾸면 plan 단계에서 실패하고, 확인 문구를 같이 넣어야 통과
# - 두 값은 tfvars 에 저장하지 않고 apply 때 -var 로만 넘김 (다음 사람의 apply 에서 다시 전환되지 않게)
# -----------------------------------------------------------------------------
resource "terraform_data" "dr_switch_guard" {
  input = var.dr_failover_active

  lifecycle {
    precondition {
      condition     = !var.dr_failover_active || var.dr_failover_confirm == "SWITCH-TO-GCP"
      error_message = "GCP 전환(dr_failover_active = true)은 지휘 승인 후 dr_failover_confirm = \"SWITCH-TO-GCP\" 를 같이 -var 로 넣어야 합니다."
    }

    precondition {
      condition     = !var.dr_failover_active || var.enable_failover_dns
      error_message = "dr_failover_active = true 는 enable_failover_dns = true (failover 레코드가 있는 상태)에서만 쓸 수 있습니다."
    }
  }
}

# -----------------------------------------------------------------------------
# 1) 알람용 헬스체크 (레코드 미부착)
# -----------------------------------------------------------------------------
resource "aws_route53_health_check" "alarm" {
  count = var.create_alarm_health_check ? 1 : 0

  fqdn              = local.health_check_fqdn
  type              = "HTTPS"
  port              = 443
  resource_path     = var.health_check_path
  enable_sni        = true
  request_interval  = 30
  failure_threshold = 3
  # count 로 끄면 ID 가 바뀌어 ⑤ 의 CloudWatch 알람(HealthCheckId 차원)이 끊기므로 disabled 로만 끔
  disabled = !var.alarm_health_check_enabled

  tags = merge(local.web_tags, { Name = local.hc_names.alarm })
}

# -----------------------------------------------------------------------------
# 2) 전환용 헬스체크 (apex Primary 에 부착, 항상 disabled)
# - 대상은 알람용과 같게 둠 (disabled 라 실제로 검사하지 않지만, 나중에 자동 전환으로 바꿀 때 그대로 쓸 수 있게)
# - invert 는 전환 가드를 통과한 값만 받음
# -----------------------------------------------------------------------------
resource "aws_route53_health_check" "failover" {
  count = var.enable_failover_dns ? 1 : 0

  fqdn               = local.health_check_fqdn
  type               = "HTTPS"
  port               = 443
  resource_path      = var.health_check_path
  enable_sni         = true
  request_interval   = 30
  failure_threshold  = 3
  disabled           = true
  invert_healthcheck = var.dr_failover_active

  tags = merge(local.web_tags, { Name = local.hc_names.failover })

  # 가드의 precondition 은 plan 단계에서 평가되므로, 확인 문구 없이 true 로 바꾸면 여기까지 오지 않음
  depends_on = [terraform_data.dr_switch_guard]
}

# -----------------------------------------------------------------------------
# 3) apex failover 레코드
# -----------------------------------------------------------------------------
resource "aws_route53_record" "apex_primary" {
  count = var.enable_failover_dns ? 1 : 0

  zone_id         = var.zone_id
  name            = var.domain_name
  type            = "A"
  set_identifier  = "primary-aws"
  health_check_id = aws_route53_health_check.failover[0].id

  failover_routing_policy {
    type = "PRIMARY"
  }

  alias {
    name                   = var.cloudfront_domain_name
    zone_id                = var.cloudfront_hosted_zone_id
    evaluate_target_health = false
  }

  lifecycle {
    precondition {
      condition     = var.cloudfront_domain_name != null && var.cloudfront_hosted_zone_id != null
      error_message = "failover Primary 는 CloudFront 가 있어야 합니다 (edge_create_cloudfront = true)."
    }
  }
}

resource "aws_route53_record" "apex_secondary" {
  count = var.enable_failover_dns ? 1 : 0

  zone_id        = var.zone_id
  name           = var.domain_name
  type           = "A"
  set_identifier = "secondary-gcp"
  ttl            = var.secondary_ttl
  records        = [var.gcp_lb_ip]

  failover_routing_policy {
    type = "SECONDARY"
  }

  lifecycle {
    precondition {
      condition     = var.gcp_lb_ip != null
      error_message = "failover Secondary 는 GCP LB 고정 IP 가 필요합니다 (gcp-prod 출력 traffic_lb_ip_address → traffic_gcp_lb_ip)."
    }
  }
}

# www → apex (같은 영역 Alias: apex 의 failover 결과를 그대로 따라감)
resource "aws_route53_record" "www" {
  count = var.enable_failover_dns ? 1 : 0

  zone_id = var.zone_id
  name    = "www.${var.domain_name}"
  type    = "A"

  alias {
    name                   = var.domain_name
    zone_id                = var.zone_id
    evaluate_target_health = true
  }

  depends_on = [aws_route53_record.apex_primary, aws_route53_record.apex_secondary]
}

# dr.<도메인> → GCP LB (전환 전 시험 경로)
resource "aws_route53_record" "dr" {
  count = var.enable_failover_dns ? 1 : 0

  zone_id = var.zone_id
  name    = "dr.${var.domain_name}"
  type    = "A"
  ttl     = var.secondary_ttl
  records = [var.gcp_lb_ip]
}

# -----------------------------------------------------------------------------
# 4) GCP Certificate Manager DNS 인증 CNAME (gcp-prod 출력 traffic_cert_dns_auth_records 를 그대로 받음)
# - failover 와 상관없이 먼저 등록 가능 (인증서 ACTIVE 까지 시간이 걸려 가장 먼저 넣는 값)
# -----------------------------------------------------------------------------
resource "aws_route53_record" "gcp_cert_auth" {
  for_each = var.gcp_cert_dns_auth_records

  zone_id = var.zone_id
  name    = each.value.name
  type    = each.value.type
  ttl     = 300
  records = [each.value.data]
}

# -----------------------------------------------------------------------------
# 5) 알람용 헬스체크 → CloudWatch 알람 (us-east-1)
# - Route 53 헬스체크 지표(AWS/Route53 HealthCheckStatus)는 us-east-1 에만 쌓이므로 us_east_1 provider 로 만듦
# - 1분 Minimum 이 3분 연속 1 미만(=비정상)이면 ALARM. 30초 × 3회 실패 판정과 합쳐 대략 4~5분 안에 알림
# - teardown 때 헬스체크를 disabled 로 바꾸면 지표가 끊김 → notBreaching 으로 두어 거짓 알림을 막음
# - SNS 주제가 없으면(null) 알람은 만들되 actions_enabled = false 로 알림만 끔
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "health_check" {
  count    = var.create_alarm_health_check ? 1 : 0
  provider = aws.us_east_1

  alarm_name          = "${local.hc_names.alarm}-status"
  alarm_description   = "${local.health_check_fqdn}${var.health_check_path} Route 53 헬스체크 실패 (AWS 주 사이트 응답 없음). DR 런북 확인"
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    HealthCheckId = aws_route53_health_check.alarm[0].id
  }

  actions_enabled = var.alarm_sns_topic_arn != null
  alarm_actions   = var.alarm_sns_topic_arn != null ? [var.alarm_sns_topic_arn] : []
  ok_actions      = var.alarm_sns_topic_arn != null ? [var.alarm_sns_topic_arn] : []

  tags = merge(local.web_tags, { Name = "${local.hc_names.alarm}-status" })
}
