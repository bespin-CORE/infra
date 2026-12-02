# ElastiCache for Valkey: 세션(Spring Session Data Redis) + 캐시 (docs/db_rule.md 5장, docs/agent_infra_v2.md A4)
# AWS 전용. GCP는 메모리 세션 + LB 어피니티, 캐시 없음

# ---------------------------------------------------------------------------
# 보안 그룹: 6379만 허용, 출발지는 EKS 노드 SG만 (SG 체이닝)
# ---------------------------------------------------------------------------
resource "aws_security_group" "this" {
  name        = local.names.security_group
  description = var.security_group_description
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = local.names.security_group })
}

resource "aws_vpc_security_group_ingress_rule" "from_sg" {
  for_each = var.allowed_security_group_ids

  security_group_id            = aws_security_group.this.id
  description                  = "valkey from ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
  referenced_security_group_id = each.value

  tags = merge(local.tags, { Name = "${local.names.security_group}-${each.key}" })
}

# ---------------------------------------------------------------------------
# 서브넷 그룹·파라미터 그룹
# ---------------------------------------------------------------------------
resource "aws_elasticache_subnet_group" "this" {
  name        = local.names.subnet_group
  description = local.names.subnet_group
  subnet_ids  = var.cache_subnet_ids

  tags = merge(local.tags, { Name = local.names.subnet_group })
}

resource "aws_elasticache_parameter_group" "this" {
  name        = local.names.parameter_group
  family      = var.parameter_group_family
  description = "VetCore Valkey - keyspace events for Spring Session"

  dynamic "parameter" {
    for_each = local.parameters

    content {
      name  = parameter.key
      value = parameter.value
    }
  }

  tags = merge(local.tags, { Name = local.names.parameter_group })

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------------------------------------------------------------------
# 슬로 로그 그룹
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "slowlog" {
  name              = "/aws/elasticache/${local.names.replication_group}/slow-log"
  retention_in_days = var.slowlog_retention_days

  tags = merge(local.tags, { Name = "${local.names.replication_group}-slow-log" })
}

# ---------------------------------------------------------------------------
# AUTH 토큰: ephemeral이라 state·plan에 값이 남지 않음.
# write-only 속성은 *_wo_version이 바뀔 때만 전송되므로, 같은 apply 안에서
# Valkey와 시크릿이 같은 토큰을 받는다. 교체는 auth_token_version을 올림
# ---------------------------------------------------------------------------
ephemeral "random_password" "auth" {
  length  = 32
  special = false # AUTH 토큰은 @ " / 를 쓸 수 없음
}

# ---------------------------------------------------------------------------
# 복제 그룹 (클러스터 모드 끔, 기본 1 + 복제본, Multi-AZ 자동 장애 조치)
# ---------------------------------------------------------------------------
resource "aws_elasticache_replication_group" "this" {
  replication_group_id = local.names.replication_group
  description          = "VetCore session and cache (Valkey)"

  engine               = "valkey"
  engine_version       = var.engine_version
  node_type            = var.node_type
  port                 = var.port
  parameter_group_name = aws_elasticache_parameter_group.this.name

  num_cache_clusters         = var.num_cache_clusters
  automatic_failover_enabled = true
  multi_az_enabled           = true

  subnet_group_name  = aws_elasticache_subnet_group.this.name
  security_group_ids = [aws_security_group.this.id]

  at_rest_encryption_enabled = true
  kms_key_id                 = var.kms_key_id
  transit_encryption_enabled = true
  transit_encryption_mode    = "required"

  auth_token_wo              = ephemeral.random_password.auth.result
  auth_token_wo_version      = var.auth_token_version
  auth_token_update_strategy = var.auth_token_update_strategy

  snapshot_retention_limit   = var.snapshot_retention_limit
  snapshot_window            = var.snapshot_retention_limit > 0 ? var.snapshot_window : null
  maintenance_window         = var.maintenance_window
  auto_minor_version_upgrade = var.auto_minor_version_upgrade
  apply_immediately          = var.apply_immediately

  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.slowlog.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "slow-log"
  }

  tags = merge(local.tags, { Name = local.names.replication_group })

  lifecycle {
    precondition {
      condition     = length(local.names.replication_group) <= 40
      error_message = "ElastiCache 복제 그룹 ID는 40자 이하여야 합니다 (modules/naming redis_session 확인)."
    }
  }
}

# ---------------------------------------------------------------------------
# 시크릿: 접속 정보 + 토큰. ESO가 EKS Secret vetcore-redis로 동기화
# ---------------------------------------------------------------------------
resource "aws_secretsmanager_secret" "this" {
  name                    = local.names.secret
  description             = "VetCore Valkey connection (VALKEY_HOST, VALKEY_PORT, VALKEY_PASSWORD), written by Terraform write-only"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = merge(local.tags, { Name = local.names.secret })
}

resource "aws_secretsmanager_secret_version" "this" {
  secret_id = aws_secretsmanager_secret.this.id

  # 키 이름 = 앱 환경변수 이름 (gitops envFrom 으로 그대로 주입, CONFIG_AND_SECRET_SPEC.md 2장)
  secret_string_wo = jsonencode({
    VALKEY_HOST     = aws_elasticache_replication_group.this.primary_endpoint_address
    VALKEY_PORT     = tostring(var.port)
    VALKEY_PASSWORD = ephemeral.random_password.auth.result
  })
  secret_string_wo_version = var.auth_token_version

  # 복제 그룹이 재생성되면 새 토큰·새 주소를 받으므로, 시크릿도 같은 apply 안에서 다시 씀
  # (버전 숫자는 그대로라 이 설정이 없으면 시크릿에 이전 토큰·주소가 남음)
  lifecycle {
    replace_triggered_by = [aws_elasticache_replication_group.this.id]
  }
}

# ---------------------------------------------------------------------------
# 알람
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarm_metrics

  alarm_name          = each.value.name
  alarm_description   = each.value.desc
  namespace           = "AWS/ElastiCache"
  metric_name         = each.value.metric
  dimensions          = { CacheClusterId = local.alarm_node_id }
  statistic           = each.value.statistic
  period              = 300
  evaluation_periods  = each.value.periods
  comparison_operator = each.value.comparison
  threshold           = each.value.threshold
  treat_missing_data  = "missing"

  alarm_actions = local.alarm_actions
  ok_actions    = local.alarm_actions

  tags = merge(local.tags, { Name = each.value.name })
}
