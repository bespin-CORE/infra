variable "victoria_metrics_probe" {
  description = "Opt-in probe. Use the existing us-east-1 SNS topic ARN after verifying its Amazon Q Developer in chat applications connection to #vetcore-alerts-critical. No Slack webhook URL is required. Verify the heartbeat before enabling actions."
  type = object({
    sns_topic_arn   = string
    actions_enabled = optional(bool, false)
  })
  default  = null
  nullable = true

  validation {
    condition = var.victoria_metrics_probe == null ? true : can(regex(
      "^arn:aws:sns:us-east-1:[0-9]{12}:[A-Za-z0-9_-]{1,256}$",
      var.victoria_metrics_probe.sns_topic_arn
    ))
    error_message = "Use the confirmed existing standard SNS topic ARN in us-east-1."
  }

  validation {
    condition = var.victoria_metrics_probe == null || (
      var.enable_cluster_resources && var.vpc_enable_mgmt_ec2
    )
    error_message = "The VictoriaMetrics probe requires Phase 2 and the management EC2 instance."
  }
}

locals {
  victoria_metrics_probe_name      = "${var.project}-${var.env}-victoria-metrics-availability"
  victoria_metrics_probe_namespace = "VetCore/Observability"
  victoria_metrics_probe_metric    = "VictoriaMetricsQueryReachable"
  victoria_metrics_probe_target    = "monitoring/victoria-metrics"
  victoria_metrics_probe_region    = "us-east-1"
  victoria_metrics_probe_tags = {
    tier      = "app"
    lifecycle = var.lifecycle_tag
    part      = "k8s"
  }
}

resource "aws_iam_role_policy" "victoria_metrics_probe" {
  count = var.victoria_metrics_probe == null ? 0 : 1
  name  = local.victoria_metrics_probe_name
  role  = element(split("/", module.vpc.mgmt_iam_role_arn), -1)
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "cloudwatch:PutMetricData"
      Resource = "*"
      Condition = {
        StringEquals = {
          "cloudwatch:namespace" = local.victoria_metrics_probe_namespace
          "aws:RequestedRegion"  = local.victoria_metrics_probe_region
        }
      }
    }]
  })
}

resource "aws_ssm_association" "victoria_metrics_probe" {
  count = var.victoria_metrics_probe == null ? 0 : 1

  name                = "AWS-RunShellScript"
  association_name    = local.victoria_metrics_probe_name
  schedule_expression = "rate(30 minutes)"

  targets {
    key    = "InstanceIds"
    values = [module.vpc.mgmt_instance_id]
  }

  parameters = {
    commands = join("\n", [
      "bash -s -- ${join(" ", [
        for argument in [
          one(module.eks[*].cluster_name),
          var.aws_region,
          local.victoria_metrics_probe_region,
          local.victoria_metrics_probe_namespace,
          local.victoria_metrics_probe_metric,
          local.victoria_metrics_probe_target,
        ] : format("'%s'", replace(argument, "'", "'\\''"))
      ])} <<'VICTORIA_METRICS_PROBE'",
      file("${path.module}/../../scripts/probe-victoria-metrics.sh"),
      "VICTORIA_METRICS_PROBE"
    ])
    # 2 x (60s + 2s) for AWS CLI, 2 x (25s + 2s) for kubectl,
    # and 3s between queries leave 44s for setup, parsing, and cleanup.
    executionTimeout = "225"
  }

  tags = local.victoria_metrics_probe_tags

  depends_on = [aws_iam_role_policy.victoria_metrics_probe]
}

resource "aws_cloudwatch_metric_alarm" "victoria_metrics_probe" {
  count    = var.victoria_metrics_probe == null ? 0 : 1
  provider = aws.us_east_1

  alarm_name          = local.victoria_metrics_probe_name
  alarm_description   = "VictoriaMetrics query via the private EKS API failed or its management EC2 probe heartbeat is missing. Check the SSM association and monitoring/victoria-metrics."
  namespace           = local.victoria_metrics_probe_namespace
  metric_name         = local.victoria_metrics_probe_metric
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  statistic           = "Minimum"
  period              = 1800
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "breaching"

  dimensions = {
    ClusterName = one(module.eks[*].cluster_name)
    Target      = local.victoria_metrics_probe_target
  }

  # 노드(ng-system)가 꺼진 밤 teardown 중에는 probe 가 돌 곳이 없어 heartbeat 가 끊기고
  # treat_missing_data = "breaching" 때문에 거짓 알림이 감 → 노드가 켜져 있을 때만 알림을 보냄
  # (알람 리소스 자체는 그대로 두므로 bring-up 뒤 apply 한 번으로 다시 알림이 켜짐)
  actions_enabled = var.victoria_metrics_probe.actions_enabled && var.eks_ng_system_enabled
  alarm_actions   = [var.victoria_metrics_probe.sns_topic_arn]

  tags = local.victoria_metrics_probe_tags
}
