# =============================================================================
# modules/aws/registry — 컨테이너 이미지 레지스트리와 CI push 역할 (담당 ⑤ CI/CD)
# - ① ECR 레포 2개(vetcore/web·vetcore/was) + 수명주기 정책
# - ② GitHub Actions(앱 레포 main 브랜치)가 keyless(OIDC)로 이미지를 push 하는 IAM 역할
# - 노드의 이미지 pull 은 modules/aws/iam 노드 역할(AmazonEC2ContainerRegistryReadOnly)이 담당
# =============================================================================

# -----------------------------------------------------------------------------
# ① ECR 레포
# -----------------------------------------------------------------------------

# - IMMUTABLE: 같은 태그로 덮어쓰기 금지 → 배포된 태그가 가리키는 이미지가 바뀌지 않음 (GitOps 재현성·롤백 보장)
# - scan_on_push: push 때 기본 취약점 스캔 (추가 비용 없음)
# - AES256: AWS 관리 키 암호화. KMS CMK 비용·키 정책 관리 없이 저장 데이터 암호화 충족
# - force_delete = false (aws provider 의 ECR 인자명, force_destroy 아님): 이미지가 남아 있으면 삭제 거부 → 실수로 운영 이미지를 지우는 일 방지
resource "aws_ecr_repository" "this" {
  for_each = local.repositories

  name                 = each.value
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = merge(local.tags, { Name = each.value })
}

# 수명주기 정책: (규칙 description 은 AWS 콘솔 호환을 위해 영문) 저장 비용이 무한히 늘지 않게 오래된 이미지를 자동 정리
# - 규칙 1(우선): 태그 없는 이미지는 N일 뒤 삭제
# - 규칙 2: 태그 이미지는 최신 N개만 유지 (tagStatus=any 는 반드시 가장 낮은 우선순위여야 하므로 tagged 로 지정)
# - tagPatternList ["*"]: 모든 태그 이미지를 대상으로 함 (tagged 규칙은 패턴/접두사 지정이 필수)
resource "aws_ecr_lifecycle_policy" "this" {
  for_each = aws_ecr_repository.this

  repository = each.value.name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after ${var.untagged_expire_days} days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = var.untagged_expire_days
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep only the latest ${var.keep_tagged_images} tagged images"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["*"]
          countType      = "imageCountMoreThan"
          countNumber    = var.keep_tagged_images
        }
        action = { type = "expire" }
      },
    ]
  })
}

# -----------------------------------------------------------------------------
# ② CI push 역할 (GitHub Actions OIDC)
# -----------------------------------------------------------------------------

# 계정에 이미 있는 GitHub OIDC 공급자 조회 (bootstrap/aws 가 생성, 계정당 1개)
# - 변수로 ARN 을 넘긴 경우 count = 0 으로 조회를 건너뜀
data "aws_iam_openid_connect_provider" "github" {
  count = var.github_oidc_provider_arn == null ? 1 : 0

  url = "https://token.actions.githubusercontent.com"
}

# 신뢰 정책: 지정한 앱 레포의 허용 브랜치 워크플로만 역할을 맡을 수 있음
# - aud: 토큰 audience 가 sts.amazonaws.com 인지 확인 (aws-actions/configure-aws-credentials 기본값)
# - sub: PR·다른 브랜치·포크·다른 레포에서는 위임 불가 → 운영 레지스트리 오염 방지
data "aws_iam_policy_document" "ci_push_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.allowed_subjects
    }
  }
}

resource "aws_iam_role" "ci_push" {
  name = local.ci_push_role_name
  # description 은 AWS 제약상 Latin-1 문자만 허용(한글 불가) → 영문으로 작성
  description          = "ECR image push only for GitHub Actions ${var.github_org}/${var.app_repo_name}@${var.allowed_branch}"
  assume_role_policy   = data.aws_iam_policy_document.ci_push_assume.json
  max_session_duration = 3600 # 빌드·push 한 번에 충분한 1시간. 토큰 노출 시 피해 시간을 줄임

  tags = merge(local.tags, { Name = local.ci_push_role_name })
}

# 최소 권한 정책
# - GetAuthorizationToken: 레지스트리 로그인 토큰 발급 API 는 리소스 지정이 불가능해 "*" 만 허용됨 (AWS 제약)
# - 나머지 push/pull 동작: 위 ECR 레포 2개 ARN 으로만 제한 → 다른 레포·다른 서비스 접근 불가
# - 삭제(BatchDeleteImage)·정책 변경 권한 없음: 이미지 정리는 수명주기 정책이 담당
data "aws_iam_policy_document" "ci_push" {
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "EcrPushPull"
    effect = "Allow"
    actions = [
      # push
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      # pull·조회 (docker buildx 캐시·레이어 존재 확인에 필요)
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
    ]
    resources = [for r in aws_ecr_repository.this : r.arn]
  }
}

# 인라인 정책: 이 역할 전용이고 다른 역할이 재사용하지 않으므로 관리형 정책 대신 인라인으로 둠
resource "aws_iam_role_policy" "ci_push" {
  name   = "${local.ci_push_role_name}-ecr"
  role   = aws_iam_role.ci_push.id
  policy = data.aws_iam_policy_document.ci_push.json
}
