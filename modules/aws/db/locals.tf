# 이름은 modules/naming 에서 직접 받음 (modules/aws/vpc 와 같은 방식)
module "naming" {
  source = "../../naming"

  project       = var.project
  env           = var.env
  cloud         = var.cloud
  dr_role       = var.dr_role
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = var.tier
  lifecycle_tag = var.lifecycle_tag
  part          = var.part
}

locals {
  n = module.naming.names

  names = {
    instance        = local.n.rds_mysql # vetcore-aws-prod-sec-db-rds-primary
    subnet_group    = local.n.rds_sng
    parameter_group = local.n.rds_pg
    security_group  = local.n.rds_sg
    alarm_cpu       = local.n.cw_rds_cpu
    alarm_storage   = local.n.cw_rds_storage
    # naming 에 아직 없음 → naming PR 에서 cw_rds_memory 추가 후 교체
    alarm_memory = "${module.naming.prefix}-sec-db-cw-rds-memory"
  }

  # 11개 공통 태그 (common_variables.tf). 루트에서 tier = "db", part = "data" 로 전달
  # (루트 default_tags 의 part 와 다르므로 DB 리소스에는 part = data 로 덮어씀)
  tags = {
    project     = var.project
    env         = var.env
    cloud       = var.cloud
    dr_role     = var.dr_role
    team        = var.team
    owner       = var.owner
    cost_center = var.cost_center
    managed_by  = var.managed_by
    tier        = var.tier
    lifecycle   = var.lifecycle_tag
    part        = var.part
  }

  security_group_id = var.create_security_group ? aws_security_group.rds[0].id : var.security_group_id

  kms_key_id = coalesce(var.kms_key_id, data.aws_kms_alias.rds.target_key_arn)

  # binlog ROW·FULL: DMS 복제 요구사항 / slow_query_log: CloudWatch Logs 내보내기
  parameters = merge(
    {
      binlog_format    = "ROW"
      binlog_row_image = "full"
      slow_query_log   = "1"
      long_query_time  = var.long_query_time
    },
    var.extra_parameters,
  )

  alarms = var.enable_alarms ? {
    cpu-high = {
      name       = local.names.alarm_cpu
      metric     = "CPUUtilization"
      comparison = "GreaterThanThreshold"
      threshold  = var.alarm_cpu_percent
      statistic  = "Average"
      periods    = 3
      desc       = "CPU 사용률이 15분 동안 기준을 넘음"
    }
    memory-low = {
      name       = local.names.alarm_memory
      metric     = "FreeableMemory"
      comparison = "LessThanThreshold"
      threshold  = var.alarm_freeable_memory_bytes
      statistic  = "Average"
      periods    = 3
      desc       = "가용 메모리가 15분 동안 기준보다 적음"
    }
    storage-low = {
      name       = local.names.alarm_storage
      metric     = "FreeStorageSpace"
      comparison = "LessThanThreshold"
      threshold  = var.alarm_free_storage_bytes
      statistic  = "Minimum"
      periods    = 1
      desc       = "남은 스토리지가 기준보다 적음 (자동 확장 상한 확인)"
    }
  } : {}

  alarm_actions = var.alarm_sns_topic_arn == null ? [] : [var.alarm_sns_topic_arn]
}
