# =============================================================================
# envs/aws-prod/aws-health-alerts.tf — Tier 0 AWS Health 알림 (EventBridge → SNS → Slack)
#
# AWS 쪽 서비스 장애(AWS Health "issue")를 Critical 채널로 바로 받기 위한 규칙 3개
#   1) 서울    : EC2·ELB·RDS·EKS 장애           → alerts_critical_sns_topic_arn
#   2) us-east-1: ROUTE53·CLOUDFRONT 장애 (글로벌 서비스 Health 이벤트는 us-east-1 로만 옴)
#                                               → alerts_us_east_1_critical_sns_topic_arn
#   3) 서울 시연용: source = "vetcore.health.test" (실제 AWS Health 가 아님)
#      → DR 발표·훈련 때 aws events put-events 로 가짜 이벤트를 넣어 Slack 까지 오는지 확인 (README "AWS Health 알림")
#
# - 각 SNS 변수가 null 이면 해당 규칙·정책을 만들지 않음 (버킷 tfvars 에 값이 없어도 plan 이 깨지지 않음)
# - SNS 주제 자체는 콘솔에서 만든 기존 주제 (Amazon Q Developer in chat applications 로 Slack 연결)
#
# [SNS 주제 정책] EventBridge 가 주제에 Publish 하려면 주제 정책에 events.amazonaws.com 허용이 있어야 함
# - aws_sns_topic_policy 는 주제 정책 "전체"를 덮어씀 → 콘솔 기본 정책(계정 소유자 전체 권한)을 그대로 다시 넣고
#   EventBridge 허용(이 계정·이 규칙 ARN 으로만 제한)을 더함
# - 콘솔에서 정책을 따로 고쳐 두었다면 apply 때 이 내용으로 돌아감 → 정책 변경은 여기서만 할 것
# - 같은 주제의 정책을 다른 곳(다른 루트·콘솔)에서 관리하지 않음 (레포 안 다른 aws_sns_topic_policy 없음)
# =============================================================================

data "aws_caller_identity" "current" {}

locals {
  health_alert_name_prefix = "${var.project}-${var.env}-aws-health"

  # 대상 서비스 이름은 AWS Health 이벤트 detail.service 값 그대로 (대문자)
  health_alert_services_seoul     = ["EC2", "ELASTICLOADBALANCING", "RDS", "EKS"]
  health_alert_services_us_east_1 = ["ROUTE53", "CLOUDFRONT"]

  health_alert_tags = {
    tier      = "cmn"
    lifecycle = var.lifecycle_tag
    part      = "network"
  }

  # 서울 Critical 주제에 Publish 하는 규칙 (1·3)
  health_alert_seoul_rule_arns = concat(
    aws_cloudwatch_event_rule.aws_health_seoul[*].arn,
    aws_cloudwatch_event_rule.aws_health_test[*].arn,
  )
}

# -----------------------------------------------------------------------------
# 1) 서울 AWS Health (EC2·ELB·RDS·EKS 장애)
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_event_rule" "aws_health_seoul" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  name        = "${local.health_alert_name_prefix}-seoul"
  description = "AWS Health issue (EC2/ELB/RDS/EKS, ap-northeast-2) -> Critical SNS"
  event_pattern = jsonencode({
    source      = ["aws.health"]
    detail-type = ["AWS Health Event"]
    detail = {
      service           = local.health_alert_services_seoul
      eventTypeCategory = ["issue"]
    }
  })

  tags = local.health_alert_tags
}

resource "aws_cloudwatch_event_target" "aws_health_seoul" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  rule      = aws_cloudwatch_event_rule.aws_health_seoul[0].name
  target_id = "critical-sns"
  arn       = var.alerts_critical_sns_topic_arn
}

# -----------------------------------------------------------------------------
# 2) us-east-1 AWS Health (Route 53·CloudFront 장애)
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_event_rule" "aws_health_us_east_1" {
  count    = var.alerts_us_east_1_critical_sns_topic_arn != null ? 1 : 0
  provider = aws.us_east_1

  name        = "${local.health_alert_name_prefix}-global"
  description = "AWS Health issue (Route 53/CloudFront, us-east-1) -> Critical SNS"
  event_pattern = jsonencode({
    source      = ["aws.health"]
    detail-type = ["AWS Health Event"]
    detail = {
      service           = local.health_alert_services_us_east_1
      eventTypeCategory = ["issue"]
    }
  })

  tags = local.health_alert_tags
}

resource "aws_cloudwatch_event_target" "aws_health_us_east_1" {
  count    = var.alerts_us_east_1_critical_sns_topic_arn != null ? 1 : 0
  provider = aws.us_east_1

  rule      = aws_cloudwatch_event_rule.aws_health_us_east_1[0].name
  target_id = "critical-sns"
  arn       = var.alerts_us_east_1_critical_sns_topic_arn
}

# -----------------------------------------------------------------------------
# 3) 서울 시연용 규칙 (DR 발표·훈련)
# - aws.* source 는 PutEvents 로 보낼 수 없어서 별도 source 를 씀. detail-type 은 실제 이벤트와 같게 둠
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_event_rule" "aws_health_test" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  name        = "${local.health_alert_name_prefix}-test"
  description = "DR drill: vetcore.health.test events (aws events put-events) -> Critical SNS"
  event_pattern = jsonencode({
    source      = ["vetcore.health.test"]
    detail-type = ["AWS Health Event"]
  })

  tags = local.health_alert_tags
}

resource "aws_cloudwatch_event_target" "aws_health_test" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  rule      = aws_cloudwatch_event_rule.aws_health_test[0].name
  target_id = "critical-sns"
  arn       = var.alerts_critical_sns_topic_arn

  # 직접 넣은 이벤트는 Amazon Q Developer in chat applications 가 그대로 표시하지 못함 (AWS 서비스 이벤트만 기본 지원)
  # → 사용자 지정 알림 스키마(version 1.0, source custom)로 바꿔 보내야 Slack 에 메시지가 뜸
  input_transformer {
    input_paths = {
      service   = "$.detail.service"
      eventType = "$.detail.eventTypeCode"
      time      = "$.time"
    }
    input_template = <<-EOT
      {
        "version": "1.0",
        "source": "custom",
        "content": {
          "textType": "client-markdown",
          "title": ":rotating_light: [DR 훈련] AWS Health 장애 시뮬레이션",
          "description": "*service*: <service>\n*eventTypeCode*: <eventType>\n*time*: <time>\n실제 장애가 아닌 vetcore.health.test 시연 이벤트입니다."
        }
      }
    EOT
  }
}

# -----------------------------------------------------------------------------
# SNS 주제 정책 (기본 정책 + EventBridge Publish 허용)
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "critical_sns_seoul" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  # 콘솔 기본 정책과 같은 "계정 소유자 전체 권한" (CloudWatch 알람 등 같은 계정의 기존 발행이 계속 되게)
  statement {
    sid    = "AccountOwnerFullAccess"
    effect = "Allow"
    actions = [
      "SNS:GetTopicAttributes", "SNS:SetTopicAttributes", "SNS:AddPermission", "SNS:RemovePermission",
      "SNS:DeleteTopic", "SNS:Subscribe", "SNS:ListSubscriptionsByTopic", "SNS:Publish",
    ]
    resources = [var.alerts_critical_sns_topic_arn]

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceOwner"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # EventBridge: 이 계정의 규칙 1·3 에서 온 Publish 만 허용
  statement {
    sid       = "AllowEventBridgePublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [var.alerts_critical_sns_topic_arn]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = local.health_alert_seoul_rule_arns
    }
  }
}

resource "aws_sns_topic_policy" "critical_sns_seoul" {
  count = var.alerts_critical_sns_topic_arn != null ? 1 : 0

  arn    = var.alerts_critical_sns_topic_arn
  policy = data.aws_iam_policy_document.critical_sns_seoul[0].json
}

data "aws_iam_policy_document" "critical_sns_us_east_1" {
  count = var.alerts_us_east_1_critical_sns_topic_arn != null ? 1 : 0

  statement {
    sid    = "AccountOwnerFullAccess"
    effect = "Allow"
    actions = [
      "SNS:GetTopicAttributes", "SNS:SetTopicAttributes", "SNS:AddPermission", "SNS:RemovePermission",
      "SNS:DeleteTopic", "SNS:Subscribe", "SNS:ListSubscriptionsByTopic", "SNS:Publish",
    ]
    resources = [var.alerts_us_east_1_critical_sns_topic_arn]

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceOwner"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid       = "AllowEventBridgePublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [var.alerts_us_east_1_critical_sns_topic_arn]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = aws_cloudwatch_event_rule.aws_health_us_east_1[*].arn
    }
  }
}

# us-east-1 주제이므로 us_east_1 provider 로 정책을 씀
resource "aws_sns_topic_policy" "critical_sns_us_east_1" {
  count    = var.alerts_us_east_1_critical_sns_topic_arn != null ? 1 : 0
  provider = aws.us_east_1

  arn    = var.alerts_us_east_1_critical_sns_topic_arn
  policy = data.aws_iam_policy_document.critical_sns_us_east_1[0].json
}
