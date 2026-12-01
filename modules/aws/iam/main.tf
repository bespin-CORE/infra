# =============================================================================
# modules/aws/iam — EKS 클러스터·노드 IAM 역할 (담당 ②)
# - 클러스터 역할, ng-system 노드 역할, Karpenter 앱 노드 역할
# Pod Identity 역할(6종)은 modules/aws/pod-identity
# =============================================================================

data "aws_iam_policy_document" "eks_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# -----------------------------------------------------------------------------
# 클러스터 역할
# -----------------------------------------------------------------------------
resource "aws_iam_role" "eks_cluster" {
  name               = local.names["iam_eks_cluster"]
  assume_role_policy = data.aws_iam_policy_document.eks_assume.json
  tags               = merge(local.tags, { Name = local.names["iam_eks_cluster"] })
}

resource "aws_iam_role_policy_attachment" "eks_cluster" {
  role       = aws_iam_role.eks_cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

# -----------------------------------------------------------------------------
# ng-system 노드 역할
# -----------------------------------------------------------------------------
resource "aws_iam_role" "eks_node" {
  name               = local.names["iam_eks_node"]
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = merge(local.tags, { Name = local.names["iam_eks_node"] })
}

resource "aws_iam_role_policy_attachment" "eks_node" {
  for_each = local.node_policy_arns

  role       = aws_iam_role.eks_node.name
  policy_arn = each.value
}

# ng-system 만: ECR Public 이미지 pull 한도 완화 (플랫폼 Helm 차트 이미지)
resource "aws_iam_role_policy_attachment" "eks_node_ecr_public" {
  role       = aws_iam_role.eks_node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonElasticContainerRegistryPublicReadOnly"
}

# -----------------------------------------------------------------------------
# Karpenter 앱 노드 역할 (gitops EC2NodeClass.spec.role 에 이 이름을 넣음)
# 인스턴스 프로파일은 Karpenter v1이 직접 만듭니다.
# -----------------------------------------------------------------------------
resource "aws_iam_role" "karpenter_node" {
  name               = local.names["iam_karpenter_node"]
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = merge(local.tags, { Name = local.names["iam_karpenter_node"] })
}

resource "aws_iam_role_policy_attachment" "karpenter_node" {
  for_each = local.node_policy_arns

  role       = aws_iam_role.karpenter_node.name
  policy_arn = each.value
}
