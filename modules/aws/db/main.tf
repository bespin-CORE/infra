# RDS MySQL 8.4 Primary (docs/db_rule.md 1·2·7·8장, docs/agent_infra.md A4·A5)

data "aws_kms_alias" "rds" {
  name = "alias/aws/rds"
}

# ---------------------------------------------------------------------------
# 보안 그룹: 3306만 허용, 출발지는 SG 체이닝 원칙 (예외: CIDR)
# ---------------------------------------------------------------------------
resource "aws_security_group" "rds" {
  count = var.create_security_group ? 1 : 0

  name        = local.names.security_group
  description = var.security_group_description
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = local.names.security_group })
}

resource "aws_vpc_security_group_ingress_rule" "from_sg" {
  for_each = var.allowed_security_group_ids

  security_group_id            = local.security_group_id
  description                  = "mysql from ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = each.value

  tags = merge(local.tags, { Name = "${local.names.security_group}-${each.key}" })
}

resource "aws_vpc_security_group_ingress_rule" "from_cidr" {
  for_each = var.allowed_cidr_blocks

  security_group_id = local.security_group_id
  description       = "mysql from ${each.key}"
  ip_protocol       = "tcp"
  from_port         = 3306
  to_port           = 3306
  cidr_ipv4         = each.value

  tags = merge(local.tags, { Name = "${local.names.security_group}-${each.key}" })
}

# ---------------------------------------------------------------------------
# 서브넷 그룹·파라미터 그룹
# ---------------------------------------------------------------------------
resource "aws_db_subnet_group" "this" {
  name        = local.names.subnet_group
  description = local.names.subnet_group
  subnet_ids  = var.db_subnet_ids

  tags = merge(local.tags, { Name = local.names.subnet_group })
}

resource "aws_db_parameter_group" "this" {
  name        = local.names.parameter_group
  family      = "mysql8.4"
  description = var.parameter_group_description

  dynamic "parameter" {
    for_each = local.parameters

    content {
      name         = parameter.key
      value        = parameter.value
      apply_method = "immediate"
    }
  }

  tags = merge(local.tags, { Name = local.names.parameter_group })

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------------------------------------------------------------------
# 로그 그룹: RDS보다 먼저 만들어야 보존 기간이 적용됨
# 내보내기 대상은 에러·슬로 쿼리만. 감사 로그는 보류 (옵션 그룹 필요)
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "error" {
  name              = "/aws/rds/instance/${local.names.instance}/error"
  retention_in_days = var.error_log_retention_days

  tags = merge(local.tags, { Name = "${local.names.instance}-error" })
}

resource "aws_cloudwatch_log_group" "slowquery" {
  name              = "/aws/rds/instance/${local.names.instance}/slowquery"
  retention_in_days = var.slowquery_log_retention_days

  tags = merge(local.tags, { Name = "${local.names.instance}-slowquery" })
}

# ---------------------------------------------------------------------------
# RDS 인스턴스
# ---------------------------------------------------------------------------
resource "aws_db_instance" "primary" {
  identifier = local.names.instance

  engine                     = "mysql"
  engine_version             = var.engine_version
  auto_minor_version_upgrade = false
  engine_lifecycle_support   = "open-source-rds-extended-support-disabled"
  instance_class             = var.instance_class
  multi_az                   = var.multi_az

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = local.kms_key_id

  db_name  = var.db_name
  port     = 3306
  username = var.master_username
  # 암호 값은 코드·state에 두지 않음. true면 Secrets Manager가 생성·관리
  manage_master_user_password = var.manage_master_user_password ? true : null

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [local.security_group_id]
  publicly_accessible    = false
  ca_cert_identifier     = var.ca_cert_identifier

  parameter_group_name = aws_db_parameter_group.this.name
  option_group_name    = var.option_group_name

  # 자동 백업이 켜져 있어야 binlog가 남음 (PITR, DMS)
  backup_retention_period = var.backup_retention_period
  backup_window           = var.backup_window
  maintenance_window      = var.maintenance_window
  copy_tags_to_snapshot   = true

  enabled_cloudwatch_logs_exports = ["error", "slowquery"]
  database_insights_mode          = var.database_insights_mode
  performance_insights_enabled    = var.performance_insights_enabled
  monitoring_interval             = var.monitoring_interval

  # 정기 덤프가 없으므로 인스턴스 삭제는 복구 불가 → 삭제 보호 필수 (db_rule.md 7장)
  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.names.instance}-final"
  apply_immediately         = var.apply_immediately

  tags = merge(local.tags, { Name = local.names.instance })

  depends_on = [
    aws_cloudwatch_log_group.error,
    aws_cloudwatch_log_group.slowquery,
  ]

  lifecycle {
    prevent_destroy = true
  }
}

# ---------------------------------------------------------------------------
# 시크릿 항목: 값은 사람이 콘솔에서 입력, 클러스터 동기화는 ESO
# ---------------------------------------------------------------------------
resource "aws_secretsmanager_secret" "this" {
  for_each = toset(var.secret_names)

  name                    = each.value
  description             = "VetCore DB credentials (${each.value}), value entered manually"
  recovery_window_in_days = var.secret_recovery_window_days

  tags = merge(local.tags, { Name = each.value })
}

# ---------------------------------------------------------------------------
# 알람
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  alarm_name          = each.value.name
  alarm_description   = each.value.desc
  namespace           = "AWS/RDS"
  metric_name         = each.value.metric
  dimensions          = { DBInstanceIdentifier = aws_db_instance.primary.identifier }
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
