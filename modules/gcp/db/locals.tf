# 이름은 modules/naming 에서 직접 받음 (modules/aws/db 와 같은 방식)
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
    instance   = "${local.n.gcp_sql_mysql}${var.cloudsql_name_suffix}" # vetcore-gcp-prod-sec-db-sql-standby(+접미사)
    dms_src    = local.n.gcp_dms_src_rds                               # RDS 원본 연결 프로필
    dms_dst    = local.n.gcp_dms_dst_sql                               # Cloud SQL 대상 연결 프로필
    dms_job    = local.n.gcp_dms_job                                   # 연속 이전 작업
    secret_app = local.n.gcp_secret_db_app                             # vetcore-prod-db-app
    # naming 에 GCP 복제 계정 항목이 없어 같은 규칙으로 만듦 (AWS aws_secret_db_repl 에 대응)
    secret_repl = "${var.project}-${var.env}-db-repl" # vetcore-prod-db-repl
    psa         = local.n.gcp_psa                     # modules/gcp/vpc 가 같은 naming 값으로 만든 PSA 대역
  }

  # 리소스별 라벨. 공통 9개는 루트 provider default_labels 가 최상위 labels 필드에 붙이고, 여기서는 tier·lifecycle·part 를 덮어씀
  # Cloud SQL 은 최상위 labels 가 없고 settings.user_labels 라 default_labels 가 안 붙음 → main.tf 에서 공통 라벨을 직접 merge
  # 루트에서 tier = "db", part = "data" 로 전달
  labels = {
    tier      = var.tier
    lifecycle = var.lifecycle_tag
    part      = var.part
  }
}
