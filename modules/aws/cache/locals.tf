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
    replication_group = local.n.redis_session # vetcore-aws-prod-sec-app-redis-session (40자 제한)
    subnet_group      = local.n.redis_sng
    security_group    = local.n.redis_sg
    secret            = local.n.aws_secret_redis
    # naming 에 아직 없음 → naming PR 에서 redis_pg·cw_redis_memory 추가 후 교체
    parameter_group = "${module.naming.prefix}-sec-app-redis-pg"
    alarm_memory    = "${module.naming.prefix}-sec-app-cw-redis-memory"
  }

  # 11개 공통 태그 (common_variables.tf). 루트에서 tier = "app", part = "data" 로 전달
  # (원본은 tier·lifecycle·owner 3개만 두고 나머지를 default_tags에 맡겼으나,
  #  루트 default_tags 의 part 가 k8s 라서 캐시 리소스에는 part = data 로 덮어써야 함)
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

  parameters = merge(
    { "notify-keyspace-events" = var.notify_keyspace_events },
    var.extra_parameters,
  )

  # 노드 ID는 ElastiCache 규칙상 <복제 그룹 ID>-001, -002 ...
  # member_clusters 출력은 첫 생성 때 plan에서 값을 몰라 for_each에 못 쓰므로 직접 계산
  node_ids = [for i in range(1, var.num_cache_clusters + 1) : format("%s-%03d", local.names.replication_group, i)]

  # 알람은 첫 노드(-001)에만 건다. 복제본은 같은 데이터를 복제하므로 메모리 사용률이 같음
  alarm_node_id = local.node_ids[0]

  alarm_metrics = var.enable_alarms ? {
    # 1회(5분)만 넘어도 울림: 예약 오픈처럼 갑자기 차는 경우를 세션이 밀려나기 전에 잡기 위함
    memory-high = {
      name       = local.names.alarm_memory
      metric     = "DatabaseMemoryUsagePercentage"
      comparison = "GreaterThanThreshold"
      threshold  = var.alarm_memory_percent
      statistic  = "Average"
      periods    = 1
      desc       = "메모리 사용률이 5분 동안 기준을 넘음 (가득 차면 세션이 밀려나 사용자가 로그아웃됨)"
    }
  } : {}

  alarm_actions = var.alarm_sns_topic_arn == null ? [] : [var.alarm_sns_topic_arn]
}
