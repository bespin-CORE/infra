# =============================================================================
# modules/aws/pod-identity/locals.tf — Pod Identity 6종 정의
# 역할별 namespace / service account, 직접 만든 정책·AWS 관리형 정책 목록, 공통 태그 11개
# =============================================================================

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

# [네이밍 모듈] 이름의 단일 소스 (modules/aws/vpc 와 같은 방식: 모듈 안에서 직접 호출)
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
  # 역할 이름 (modules/naming names.pod_identity_*)
  role_names = {
    lbc        = module.naming.names.pod_identity_lbc        # sec-app-iam-lbc
    karpenter  = module.naming.names.pod_identity_karpenter  # sec-app-iam-karpenter
    eso        = module.naming.names.pod_identity_eso        # sec-app-iam-eso
    db_backup  = module.naming.names.pod_identity_db_backup  # sec-app-iam-dbbackup
    monitoring = module.naming.names.pod_identity_monitoring # sec-app-iam-monitoring
    fluent_bit = module.naming.names.pod_identity_fluent_bit # sec-app-iam-fluentbit
  }

  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  # monitoring(Grafana) 이 CloudWatch 를 읽을 리전: 서울 + us-east-1(CloudFront·Route 53 지표)
  monitoring_regions = distinct([local.region, "us-east-1"])

  # 11개 공통 태그 (common_variables.tf)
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

  # ---------------------------------------------------------------------------
  # Pod Identity 6종 (팀 README 기준). EBS CSI 역할은 애드온과 함께 modules/aws/eks 에 있음
  # ---------------------------------------------------------------------------
  roles = {
    lbc = {
      namespace       = var.lbc_namespace
      service_account = var.lbc_service_account
      association     = true
    }
    karpenter = {
      namespace       = var.karpenter_namespace
      service_account = var.karpenter_service_account
      association     = true
    }
    eso = {
      namespace       = var.eso_namespace
      service_account = var.eso_service_account
      association     = true
    }
    # AWS 권한 없음. 이 역할 ARN을 GCP modules/gcp/db 의 AWS WIF가 신뢰 → GCS 업로드 권한으로 교환
    db_backup = {
      namespace       = var.db_backup_namespace
      service_account = var.db_backup_service_account
      association     = true
    }
    # Grafana CloudWatch 데이터 소스 (gitops kube-prometheus-stack grafana.serviceAccount.name)
    monitoring = {
      namespace       = var.monitoring_namespace
      service_account = var.monitoring_service_account
      association     = true
    }
    # 앱 파드 stdout → CloudWatch Logs (/aws/eks/<클러스터>/application). gitops aws-for-fluent-bit Helm SA 와 같게
    fluent_bit = {
      namespace       = var.fluent_bit_namespace
      service_account = var.fluent_bit_service_account
      association     = true
    }
  }

  # 직접 만든 정책 (키는 plan 시점에 확정되도록 고정 문자열)
  custom_policies = {
    lbc        = file("${path.module}/policies/lbc.json") # AWS Load Balancer Controller 공식 정책
    karpenter  = data.aws_iam_policy_document.karpenter.json
    eso        = data.aws_iam_policy_document.eso.json
    fluent_bit = data.aws_iam_policy_document.fluent_bit.json
    monitoring = data.aws_iam_policy_document.monitoring.json # 메트릭·로그 읽기, 서울 + us-east-1
  }
}
