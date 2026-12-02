# =============================================================================
# envs/aws-prod/guards.tf — 실수로 큰 변경이 일어나지 않게 plan 을 막는 가드 2개
#
# 1) nat_off_guard   : EKS 노드(ng-system + Karpenter)가 남아 있으면 NAT 를 끄지 못하게
# 2) phase_down_guard: 클러스터가 있는데 enable_cluster_resources=false 로 plan 하면 막기
#
# 둘 다 AWS 리소스를 만들지 않는 terraform_data + precondition 입니다.
# (modules/aws/vpc 는 건드리지 않고, 루트 변수만 읽음)
# =============================================================================

# -----------------------------------------------------------------------------
# 1) NAT 끄기 가드
# 한 번의 apply 에서 노드 축소와 NAT 삭제를 같이 하면 Terraform 이 둘을 동시에 진행해서
# "노드 먼저, NAT 나중" 순서가 보장되지 않습니다. 그래서 두 번에 나눠 apply 하고,
# 실제 AWS 에 클러스터 노드가 하나라도 떠 있으면 vpc_enable_nat=false plan 을 실패시킵니다.
#
# 코드로 못 막는 것 (README "NAT 끄기·켜기 순서" 절차로 막음)
# - plan 이후 apply 전에 새로 뜨는 노드 → 먼저 Karpenter NodePool 삭제
# - -target 으로 apply 하면 이 가드가 평가되지 않음 → NAT 를 끌 때 -target 금지
# -----------------------------------------------------------------------------

# ng-system(MNG)과 Karpenter 노드 모두 kubernetes.io/cluster/<클러스터> 태그가 붙음 (없으면 빈 목록, 에러 아님)
data "aws_instances" "cluster_nodes_alive" {
  instance_state_names = ["pending", "running", "stopping", "shutting-down"]

  filter {
    name   = "tag-key"
    values = ["kubernetes.io/cluster/${module.naming.names.eks_cluster}"]
  }
}

resource "terraform_data" "nat_off_guard" {
  input = var.vpc_enable_nat

  lifecycle {
    precondition {
      condition     = var.vpc_enable_nat || length(data.aws_instances.cluster_nodes_alive.ids) == 0
      error_message = "클러스터 노드(ng-system + Karpenter)가 아직 떠 있습니다 (${length(data.aws_instances.cluster_nodes_alive.ids)}대). Karpenter NodePool 삭제 → eks_ng_system_enabled=false 로 apply 해서 노드를 0대로 내린 뒤 vpc_enable_nat=false 로 apply 하세요."
    }
  }
}

# -----------------------------------------------------------------------------
# 2) Phase 내림 가드
# enable_cluster_resources 기본값은 false 라서, 클러스터가 있는 상태에서 PHASE=2 를 빠뜨리고
# plan/apply 하면 module.eks·module.pod_identity 전체(64개 중 50개)가 삭제 대상이 됩니다.
# 클러스터·로그 그룹·Karpenter SQS 중 하나라도 실제로 있으면 이 plan 을 실패시키고,
# 정말 내릴 때만 eks_allow_cluster_destroy=true 로 허용합니다.
# - 클러스터만 보면, 콘솔에서 클러스터를 먼저 지운 경우 가드를 통과해 state 에 남은
#   로그 그룹·SQS 가 삭제 대상이 되므로 클러스터보다 오래 남는 리소스도 함께 확인
# -----------------------------------------------------------------------------

# 아래 data 3개는 대상이 없으면 빈 목록을 돌려줌 (에러 아님 → Phase 1 에서도 안전)
data "aws_eks_clusters" "existing" {}

# modules/aws/eks 의 로그 그룹 2개: /aws/eks/<클러스터>/cluster, /aws/eks/<클러스터>/application
data "aws_cloudwatch_log_groups" "eks" {
  log_group_name_prefix = "/aws/eks/${module.naming.names.eks_cluster}/"
}

# modules/aws/eks 의 Karpenter 중단 처리 큐
data "aws_sqs_queues" "karpenter" {
  queue_name_prefix = module.naming.names.karpenter_sqs
}

# 클러스터가 있을 때만 상세 조회 (없는 이름을 조회하면 에러이므로 count 로 분기)
data "aws_eks_cluster" "existing" {
  count = contains(data.aws_eks_clusters.existing.names, module.naming.names.eks_cluster) ? 1 : 0
  name  = module.naming.names.eks_cluster
}

locals {
  # 실제 클러스터의 삭제 보호 상태 (클러스터가 없거나 값이 없으면 false)
  cluster_deletion_protected = coalesce(one(data.aws_eks_cluster.existing[*].deletion_protection), false)

  # Phase 2 리소스 중 실제 AWS 에 남아 있는 것 (에러 메시지용)
  phase2_leftovers = concat(
    contains(data.aws_eks_clusters.existing.names, module.naming.names.eks_cluster) ? ["EKS 클러스터"] : [],
    length(data.aws_cloudwatch_log_groups.eks.log_group_names) > 0 ? ["로그 그룹 ${length(data.aws_cloudwatch_log_groups.eks.log_group_names)}개"] : [],
    length(data.aws_sqs_queues.karpenter.queue_urls) > 0 ? ["Karpenter SQS"] : [],
  )
}

resource "terraform_data" "phase_down_guard" {
  input = var.enable_cluster_resources

  lifecycle {
    precondition {
      condition = (
        var.enable_cluster_resources
        || var.eks_allow_cluster_destroy
        || length(local.phase2_leftovers) == 0
      )
      error_message = "Phase 2 리소스(${join(", ", local.phase2_leftovers)})가 남아 있는데 enable_cluster_resources=false 입니다. 이대로 apply 하면 EKS·Pod Identity 리소스가 모두 삭제됩니다. PHASE=2(-var=enable_cluster_resources=true)로 실행하세요. 정말 내릴 때만 eks_allow_cluster_destroy=true 를 같이 지정하세요."
    }

    # 내리기를 허용했어도 실제 클러스터 삭제 보호가 켜져 있으면 막음
    # - Terraform 은 Access Entry·Pod Identity 연결을 먼저 지우고 마지막에 클러스터를 지우는데,
    #   삭제 보호로 클러스터 삭제가 거부되면 "클러스터는 살아 있고 관리자 접속·컨트롤러 권한만 사라진" 상태가 됨
    precondition {
      condition     = var.enable_cluster_resources || !var.eks_allow_cluster_destroy || !local.cluster_deletion_protected
      error_message = "클러스터 ${module.naming.names.eks_cluster} 의 삭제 보호가 아직 켜져 있습니다. 이대로 내리면 Access Entry·Pod Identity 연결만 지워지고 클러스터는 남습니다. 먼저 PHASE=2 + eks_deletion_protection=false 로 apply 한 뒤 다시 내리세요."
    }
  }
}
