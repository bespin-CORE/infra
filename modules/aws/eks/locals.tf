# =============================================================================
# modules/aws/eks/locals.tf — 내부 계산 값
# 공통 태그 11개, 클러스터 관리자 목록, 시스템 노드 배치(nodeSelector·toleration), Karpenter 중단 이벤트 목록
# =============================================================================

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

data "aws_caller_identity" "current" {}

locals {
  # 이름. naming 에 있는 것은 names.*, 없는 것(노드 그룹·시작 템플릿·EventBridge)은 같은 규칙으로 조합
  # (modules/naming 은 CI/CD 담당이라 건드리지 않음 → 필요하면 naming 에 키 추가 PR)
  names = {
    cluster               = module.naming.names.eks_cluster # pri-app-eks
    ng_system             = "${module.naming.prefix}-pri-app-ng-system"
    ng_system_lt          = "${module.naming.prefix}-pri-app-lt-ng-system"
    ng_system_ec2         = "${module.naming.prefix}-pri-app-ec2-system"
    karpenter_queue       = module.naming.names.karpenter_sqs # sec-app-sqs-karpenter
    karpenter_rule_prefix = "${module.naming.prefix}-sec-app-evb-karpenter"
    ebs_csi_role          = "${module.naming.prefix}-sec-app-iam-ebscsi"
  }

  cluster_name = local.names["cluster"]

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

  # 클러스터 관리자 Access Entry. for_each 키 = 역할·사용자 ARN
  # - 관리 EC2 역할 키는 계정 ID + naming 이름으로 plan 때 계산 (var.mgmt_iam_role_arn 은 VPC 와 같은 apply 에서
  #   만들면 apply 전까지 값을 몰라 for_each 키로 쓰면 "Invalid for_each argument" 로 plan 이 실패함)
  # - 값은 vpc 모듈 출력을 그대로 써서 역할이 만들어진 뒤에 Access Entry 가 생기게 함
  # - distinct: tfvars 목록 안에 같은 ARN 이 두 번 있으면 for 식이 "Duplicate object key" 로 실패하므로 중복 제거
  # - merge 로 관리 EC2 역할과 겹치는 ARN 은 하나만 남음 (tfvars 에 관리 EC2 역할을 또 넣어도 안전)
  mgmt_role_arn_key = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${module.naming.names.ec2_mgmt_role}"
  cluster_admins = merge(
    { for a in distinct(var.admin_principal_arns) : a => a },
    { (local.mgmt_role_arn_key) = var.mgmt_iam_role_arn },
  )

  # 클러스터 읽기 전용 Access Entry. 한 주체에 Access Entry 는 하나만 만들 수 있으므로 관리자와 겹치면 뺌
  cluster_viewers = {
    for a in distinct(var.viewer_principal_arns) : a => a
    if !contains(keys(local.cluster_admins), a)
  }

  # 시스템 노드에만 뜨고 ng-system 테인트를 견디게 (coredns, metrics-server, ebs-csi controller)
  system_pod_placement = {
    nodeSelector = { "node-role" = "system" }
    tolerations = [{
      key      = "node-role"
      operator = "Equal"
      value    = "system"
      effect   = "NoSchedule"
    }]
  }

  # Karpenter 중단 처리 이벤트 → SQS
  karpenter_events = {
    spot      = { source = ["aws.ec2"], detail_type = ["EC2 Spot Instance Interruption Warning"] }
    rebalance = { source = ["aws.ec2"], detail_type = ["EC2 Instance Rebalance Recommendation"] }
    state     = { source = ["aws.ec2"], detail_type = ["EC2 Instance State-change Notification"] }
    health    = { source = ["aws.health"], detail_type = ["AWS Health Event"] }
  }
}
