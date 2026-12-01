# =============================================================================
# envs/aws-prod/guards.tf — 순서 가드: EKS 노드가 남아 있으면 NAT 를 끄지 못하게
#
# 한 번의 apply 에서 노드 축소와 NAT 삭제를 같이 하면 Terraform 이 둘을 동시에 진행해서
# "노드 먼저, NAT 나중" 순서가 보장되지 않습니다. 그래서 두 번에 나눠 apply 하고,
# 실제 AWS 에 ng-system 인스턴스가 하나라도 떠 있으면 vpc_enable_nat=false plan 을 실패시킵니다.
# (modules/aws/vpc 는 건드리지 않고, 루트 변수 vpc_enable_nat 만 읽음)
# =============================================================================

# MNG 가 띄운 인스턴스에는 eks:nodegroup-name 태그가 자동으로 붙음 (없으면 빈 목록, 에러 아님)
# 노드 그룹 이름은 modules/aws/eks 의 names.ng_system 과 같은 규칙
data "aws_instances" "ng_system_alive" {
  instance_state_names = ["pending", "running", "stopping", "shutting-down"]

  filter {
    name   = "tag:eks:nodegroup-name"
    values = ["${module.naming.prefix}-pri-app-ng-system"]
  }
}

resource "terraform_data" "nat_off_guard" {
  input = var.vpc_enable_nat

  lifecycle {
    precondition {
      condition     = var.vpc_enable_nat || length(data.aws_instances.ng_system_alive.ids) == 0
      error_message = "ng-system 노드가 아직 떠 있습니다 (${length(data.aws_instances.ng_system_alive.ids)}대). 먼저 eks_ng_system_enabled=false 로 apply 해서 노드를 0대로 내린 뒤 vpc_enable_nat=false 로 apply 하세요."
    }
  }
}
