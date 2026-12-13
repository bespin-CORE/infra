# =============================================================================
# modules/aws/eks — EKS 클러스터 (담당 ②)
# 1. 클러스터 (v1.35, Private Only, API 인증, 컨트롤 플레인 로그)
# 2. 애드온 6개
# 3. ng-system 관리형 노드 그룹 (시작 템플릿, 테인트)
# 4. 액세스 항목 (관리자, Karpenter 노드)
# 5. Karpenter 중단 처리 SQS + EventBridge
# IAM 역할은 modules/aws/iam, Pod Identity는 modules/aws/pod-identity
# 앱 노드는 Karpenter NodePool (gitops platform/aws/karpenter)
# =============================================================================

# =============================================================================
# 1. 클러스터
# =============================================================================

# EKS가 자동으로 만들기 전에 먼저 만들어 보관 기간과 태그를 관리합니다 (이름은 AWS 고정 형식)
resource "aws_cloudwatch_log_group" "eks" {
  name              = "/aws/eks/${local.cluster_name}/cluster"
  retention_in_days = var.log_retention_days
  tags              = merge(local.tags, { Name = "/aws/eks/${local.cluster_name}/cluster" })
}

# 앱 파드 stdout 로그 (Fluent Bit 가 적재, 쓰기 권한은 pod-identity 모듈 fluent_bit 역할)
resource "aws_cloudwatch_log_group" "application" {
  name              = "/aws/eks/${local.cluster_name}/application"
  retention_in_days = var.application_log_retention_days
  tags              = merge(local.tags, { Name = "/aws/eks/${local.cluster_name}/application" })
}

resource "aws_eks_cluster" "this" {
  name     = local.cluster_name
  version  = var.cluster_version
  role_arn = var.cluster_role_arn # 정책 연결 후 전달됨 (iam 모듈 output depends_on)

  enabled_cluster_log_types = var.enabled_cluster_log_types

  vpc_config {
    subnet_ids              = var.subnet_ids
    endpoint_private_access = true
    # 최초 구축 때만 임시로 Public+Private(허용 CIDR 제한), 이후 Private Only
    endpoint_public_access = var.endpoint_public_access
    public_access_cidrs    = var.endpoint_public_access ? var.public_access_cidrs : []
  }

  kubernetes_network_config {
    ip_family         = "ipv4"
    service_ipv4_cidr = var.service_ipv4_cidr
  }

  access_config {
    authentication_mode = "API"
    # 만든 사람에게 자동 관리자 권한을 주지 않고 아래 액세스 항목으로만 관리
    # (true면 같은 사람을 액세스 항목에 넣을 때 충돌)
    bootstrap_cluster_creator_admin_permissions = false
  }

  # 기본 애드온을 EKS가 따로 깔지 않게 하고 aws_eks_addon으로만 관리
  bootstrap_self_managed_addons = false

  # 표준 지원이 끝나도 연장 지원(비용 6배)으로 넘어가지 않음
  upgrade_policy {
    support_type = "STANDARD"
  }

  deletion_protection = var.deletion_protection # aws provider 6.9 이상

  tags = merge(local.tags, { Name = local.cluster_name })

  depends_on = [aws_cloudwatch_log_group.eks]
}

# 관리 EC2 → 클러스터 API 443. 프라이빗 엔드포인트라 없으면 kubectl이 안 됩니다.
resource "aws_vpc_security_group_ingress_rule" "eks_api_from_mgmt" {
  security_group_id            = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  referenced_security_group_id = var.mgmt_sg_id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  description                  = "kubectl from mgmt EC2"
  tags                         = merge(local.tags, { Name = "${local.cluster_name}-allow-mgmt-443" })
}

# Karpenter EC2NodeClass.securityGroupSelectorTerms 용
# (서브넷 디스커버리 태그는 modules/aws/vpc 담당)
resource "aws_ec2_tag" "karpenter_cluster_sg" {
  resource_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  key         = "karpenter.sh/discovery"
  value       = local.cluster_name
}

# =============================================================================
# 2. 애드온 6개
# 버전은 var.addon_versions 에 고정하세요. 확인:
#   aws eks describe-addon-versions --kubernetes-version 1.35 --addon-name coredns \
#     --query 'addons[0].addonVersions[0].addonVersion'
# =============================================================================

# --- 노드보다 먼저 (DaemonSet) ---
resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "vpc-cni"
  addon_version               = lookup(var.addon_versions, "vpc-cni", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  # NetworkPolicy (gitops networkpolicy-was.yaml) 동작에 필요
  configuration_values = jsonencode({ enableNetworkPolicy = "true" })

  tags = merge(local.tags, { Name = "${local.cluster_name}-addon-vpc-cni" })
}

resource "aws_eks_addon" "kube_proxy" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "kube-proxy"
  addon_version               = lookup(var.addon_versions, "kube-proxy", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  tags                        = merge(local.tags, { Name = "${local.cluster_name}-addon-kube-proxy" })
}

resource "aws_eks_addon" "pod_identity_agent" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "eks-pod-identity-agent"
  addon_version               = lookup(var.addon_versions, "eks-pod-identity-agent", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  tags                        = merge(local.tags, { Name = "${local.cluster_name}-addon-pod-identity-agent" })
}

# --- 노드가 있어야 뜨는 것 (Deployment) → 노드 그룹 다음 ---
resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "coredns"
  addon_version               = lookup(var.addon_versions, "coredns", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  configuration_values        = jsonencode(merge(local.system_pod_placement, local.system_pod_spread["coredns"]))
  tags                        = merge(local.tags, { Name = "${local.cluster_name}-addon-coredns" })

  depends_on = [aws_eks_node_group.system]
}

resource "aws_eks_addon" "metrics_server" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "metrics-server"
  addon_version               = lookup(var.addon_versions, "metrics-server", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  configuration_values        = jsonencode(merge(local.system_pod_placement, local.system_pod_spread["metrics-server"]))
  tags                        = merge(local.tags, { Name = "${local.cluster_name}-addon-metrics-server" })

  depends_on = [aws_eks_node_group.system]
}

# EBS CSI — Prometheus PVC(gp3)용. 역할도 이 모듈이 만들고 애드온에 Pod Identity 로 직접 연결
# (애드온과 함께 연결해야 컨트롤러 파드가 처음부터 자격 증명을 받음.
#  역할을 pod-identity 모듈에 두면 eks ↔ pod-identity 가 서로 참조하게 되어 이 모듈에 둠)
data "aws_iam_policy_document" "ebs_csi_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"] # Pod Identity 는 TagSession 필수
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ebs_csi" {
  name               = local.names["ebs_csi_role"]
  assume_role_policy = data.aws_iam_policy_document.ebs_csi_assume.json
  tags               = merge(local.tags, { Name = local.names["ebs_csi_role"] })
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "aws-ebs-csi-driver"
  addon_version               = lookup(var.addon_versions, "aws-ebs-csi-driver", null)
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  pod_identity_association {
    role_arn        = aws_iam_role.ebs_csi.arn
    service_account = "ebs-csi-controller-sa"
  }

  # 컨트롤러만 시스템 노드에. 노드 DaemonSet은 기본으로 모든 테인트를 견딤
  configuration_values = jsonencode({ controller = merge(local.system_pod_placement, local.system_pod_spread["ebs-csi-controller"]) })

  tags = merge(local.tags, { Name = "${local.cluster_name}-addon-ebs-csi" })

  depends_on = [aws_eks_node_group.system, aws_eks_addon.pod_identity_agent, aws_iam_role_policy_attachment.ebs_csi]
}

# =============================================================================
# 3. ng-system 관리형 노드 그룹
# =============================================================================

# 디스크·IMDSv2·인스턴스 태그. image_id / user_data 는 지정하지 않음 (MNG ami_type에 맡김)
resource "aws_launch_template" "ng_system" {
  # name_prefix: 교체가 필요할 때 새 템플릿을 먼저 만들고(create_before_destroy) 옛것을 지움 → 이름 충돌 없음
  name_prefix = "${local.names["ng_system_lt"]}-"
  description = "VetCore EKS ng-system (IMDSv2, gp3)"

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.ng_system_disk_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2
    http_put_response_hop_limit = 2          # 파드에서 IMDS 조회가 필요한 컨트롤러 대비
  }

  # default_tags는 노드 그룹이 띄운 인스턴스·볼륨·ENI에 전파되지 않아서 여기서 11개를 넣음
  dynamic "tag_specifications" {
    for_each = toset(["instance", "volume", "network-interface"])
    content {
      resource_type = tag_specifications.value
      tags          = merge(local.tags, { Name = local.names["ng_system_ec2"] })
    }
  }

  tags = merge(local.tags, { Name = local.names["ng_system_lt"] })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_eks_node_group" "system" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = local.names["ng_system"]
  node_role_arn   = var.node_role_arn # 정책 연결 후 전달됨 (iam 모듈 output depends_on)
  subnet_ids      = var.subnet_ids

  # AMI 고정: release_version을 비우면 생성 시점 최신이라 나중에 drift
  ami_type        = "AL2023_x86_64_STANDARD"
  version         = aws_eks_cluster.this.version
  release_version = var.ng_system_release_version

  capacity_type  = "ON_DEMAND"
  instance_types = var.ng_system_instance_types

  launch_template {
    id      = aws_launch_template.ng_system.id
    version = aws_launch_template.ng_system.latest_version
  }

  scaling_config {
    min_size     = var.ng_system_min_size
    max_size     = var.ng_system_max_size
    desired_size = var.ng_system_desired_size
  }

  update_config {
    max_unavailable = 1
  }

  node_repair_config {
    enabled = true
  }

  labels = {
    "node-role" = "system"
  }

  # true면 톨러레이션 없는 파드(앱)는 시스템 노드에 못 올라옴 → Karpenter 동작 후 켜기
  dynamic "taint" {
    for_each = var.ng_system_taint ? [1] : []
    content {
      key    = "node-role"
      value  = "system"
      effect = "NO_SCHEDULE"
    }
  }

  tags = merge(local.tags, { Name = local.names["ng_system"] })

  # 노드 대수는 Terraform 변수로만 관리 (vpc_enable_nat=false 면 루트에서 0대로 내림)
  # 팀 기본안은 ignore_changes = [scaling_config[0].desired_size] 였으나 NAT 토글과 묶으려고 뺐음
  # → CLI·콘솔로 바꾼 대수는 다음 apply 때 변수 값으로 되돌아감

  depends_on = [
    aws_eks_addon.vpc_cni,
    aws_eks_addon.kube_proxy,
    aws_eks_addon.pod_identity_agent,
  ]
}

# =============================================================================
# 4. 액세스 항목
# =============================================================================

# 클러스터 관리자 (관리 EC2 역할 + 팀원). 그룹은 안 되고 IAM 사용자·역할 하나씩
resource "aws_eks_access_entry" "admin" {
  for_each = local.cluster_admins

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"
  tags          = merge(local.tags, { Name = "${local.cluster_name}-admin-access" })
}

resource "aws_eks_access_policy_association" "admin" {
  for_each = local.cluster_admins

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.admin]
}

# 클러스터 읽기 전용 (콘솔·kubectl 에서 모든 리소스 조회, 변경 불가)
# AmazonEKSAdminViewPolicy: Secret 포함 전체 조회. Secret 을 빼려면 AmazonEKSViewPolicy
resource "aws_eks_access_entry" "viewer" {
  for_each = local.cluster_viewers

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  type          = "STANDARD"
  tags          = merge(local.tags, { Name = "${local.cluster_name}-viewer-access" })
}

resource "aws_eks_access_policy_association" "viewer" {
  for_each = local.cluster_viewers

  cluster_name  = aws_eks_cluster.this.name
  principal_arn = each.value
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSAdminViewPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.viewer]
}

# Karpenter가 띄운 EC2가 노드로 조인하려면 필요
resource "aws_eks_access_entry" "karpenter_node" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = var.karpenter_node_role_arn
  type          = "EC2_LINUX"
  tags          = merge(local.tags, { Name = "${local.cluster_name}-access-karpenter-node" })
}

# =============================================================================
# 5. Karpenter 중단 처리 (Spot 회수, 리밸런스, 상태 변경, AWS Health)
# Helm values: settings.interruptionQueue = 이 큐 이름
# =============================================================================
resource "aws_sqs_queue" "karpenter" {
  name                      = local.names["karpenter_queue"]
  message_retention_seconds = 300
  sqs_managed_sse_enabled   = true
  tags                      = merge(local.tags, { Name = local.names["karpenter_queue"] })
}

data "aws_iam_policy_document" "karpenter_queue" {
  statement {
    sid       = "AllowEventBridge"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.karpenter.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    # 이 모듈의 EventBridge 규칙 4개에서 온 메시지만 허용 (다른 규칙·계정이 큐에 쓰는 것 방지)
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [for r in aws_cloudwatch_event_rule.karpenter : r.arn]
    }
  }

  statement {
    sid       = "DenyHTTP"
    effect    = "Deny"
    actions   = ["sqs:*"]
    resources = [aws_sqs_queue.karpenter.arn]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "karpenter" {
  queue_url = aws_sqs_queue.karpenter.id
  policy    = data.aws_iam_policy_document.karpenter_queue.json
}

resource "aws_cloudwatch_event_rule" "karpenter" {
  for_each = local.karpenter_events

  name = "${local.names["karpenter_rule_prefix"]}-${each.key}"
  event_pattern = jsonencode({
    source        = each.value.source
    "detail-type" = each.value.detail_type
  })
  tags = merge(local.tags, { Name = "${local.names["karpenter_rule_prefix"]}-${each.key}" })
}

resource "aws_cloudwatch_event_target" "karpenter" {
  for_each = local.karpenter_events

  rule      = aws_cloudwatch_event_rule.karpenter[each.key].name
  target_id = "KarpenterInterruptionQueue"
  arn       = aws_sqs_queue.karpenter.arn
}
