# =============================================================================
# modules/aws/pod-identity — Pod Identity 6종 (담당 ②)
#   lbc, karpenter, eso, db_backup, monitoring, fluent_bit
# 서비스 계정 ↔ IAM 역할 연결. IRSA(OIDC)는 쓰지 않습니다.
# EBS CSI 역할·연결은 modules/aws/eks (aws-ebs-csi-driver 애드온) 에 있습니다.
# =============================================================================

data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"] # Pod Identity는 TagSession 필수
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  for_each = local.roles

  name               = local.role_names[each.key]
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
  tags               = merge(local.tags, { Name = local.role_names[each.key] })
}

# -----------------------------------------------------------------------------
# 정책
# -----------------------------------------------------------------------------
resource "aws_iam_policy" "this" {
  for_each = local.custom_policies

  name   = "${aws_iam_role.this[each.key].name}-policy"
  policy = each.value
  tags   = merge(local.tags, { Name = "${aws_iam_role.this[each.key].name}-policy" })
}

resource "aws_iam_role_policy_attachment" "custom" {
  for_each = local.custom_policies

  role       = aws_iam_role.this[each.key].name
  policy_arn = aws_iam_policy.this[each.key].arn
}

# -----------------------------------------------------------------------------
# 연결
# var.cluster_name 은 eks 모듈에서 eks-pod-identity-agent 애드온 생성 후 전달됨
# -----------------------------------------------------------------------------
resource "aws_eks_pod_identity_association" "this" {
  for_each = { for k, v in local.roles : k => v if v.association }

  cluster_name    = var.cluster_name
  namespace       = each.value.namespace
  service_account = each.value.service_account
  role_arn        = aws_iam_role.this[each.key].arn
  tags            = merge(local.tags, { Name = "${var.cluster_name}-pi-${replace(each.key, "_", "-")}" })
}
