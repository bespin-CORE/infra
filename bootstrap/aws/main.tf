# =============================================================================
# bootstrap/aws — AWS 계정 토대 리소스 (0단계, 계정당 최초 1회 사람이 수동 apply)
# - 만드는 것: ① Terraform 원격 state S3 버킷(+버전 관리·KMS 암호화·퍼블릭 차단·TLS 강제)
#              ② state 전용 KMS 키·별칭
#              ③ GitHub Actions OIDC 공급자
#              ④ 읽기 전용 CI plan IAM 역할(+state 읽기·잠금 파일 전용 인라인 정책)
# - 왜 별도 루트인가: envs/aws-prod 의 backend "s3" 가 이 버킷을 전제로 하므로 먼저 있어야 하고,
#   본 서비스 루트와 수명주기를 분리해 실수로 state 버킷이 삭제되는 것을 막기 위함
# - 이후 재적용은 OIDC 지문 변경·허용 레포 변경 같은 드문 경우에만 함
# =============================================================================

# [네이밍 모듈] 리소스 이름(module.naming.names.*)의 단일 소스
# - common_variables.tf 공통 변수 11개를 그대로 전달 (cloud=aws, dr_role=primary 는 기본값)
# - 태그는 tflint 검사를 위해 module 출력 대신 var.* 로 직접 붙임 (providers.tf·아래 locals 참고)
module "naming" {
  source = "../../modules/naming"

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
  # state 버킷 이름: 기본은 naming 모듈 이름, 전역 이름 충돌 시에만 접미사를 덧붙임
  state_bucket_name = var.state_bucket_suffix != "" ? "${module.naming.names.tfstate_s3}-${var.state_bucket_suffix}" : module.naming.names.tfstate_s3

  # 리소스별 태그 (provider default_tags 9개 + 여기 3개 → 필수 태그 11개 충족)
  # - tier·lifecycle: 필수 태그 중 provider 가 붙이지 않는 2개 (기본 cmn / permanent)
  # - part = "cicd": 이 루트는 CI/CD 파트(⑤) 담당이므로 default_tags 의 part 를 덮어써
  #   OpsNow 비용이 CI/CD 파트로 집계되게 함
  resource_tags = {
    tier      = var.tier
    lifecycle = var.lifecycle_tag
    part      = "cicd"
  }
}

# -----------------------------------------------------------------------------
# ① state 암호화 KMS 키
# -----------------------------------------------------------------------------

# state 파일에는 리소스 ID·속성값이 평문으로 들어가므로 AWS 관리형 키 대신 전용 고객 관리형 키로 암호화
# - enable_key_rotation: 키 자료를 매년 자동 교체 (보안 기준)
# - deletion_window_in_days = 30: 실수로 삭제 예약해도 30일 안에 취소 가능 (최대값)
# - prevent_destroy: 키가 지워지면 기존 state 를 복호화할 수 없으므로 destroy 자체를 막음
resource "aws_kms_key" "tfstate" {
  description             = "KMS key for Terraform remote state bucket encryption"
  deletion_window_in_days = 30
  enable_key_rotation     = true

  lifecycle {
    prevent_destroy = true
  }

  tags = merge(local.resource_tags, {
    Name = "${module.naming.prefix}-sec-cmn-kms-tfstate"
  })
}

# 사람이 콘솔·CLI 에서 키를 알아보기 쉽게 붙이는 별칭 (alias/...-kms-tfstate)
resource "aws_kms_alias" "tfstate" {
  name          = module.naming.names.tfstate_kms_alias
  target_key_id = aws_kms_key.tfstate.key_id
}

# -----------------------------------------------------------------------------
# ② state S3 버킷과 보호 설정
# -----------------------------------------------------------------------------

# 모든 AWS 루트의 state·tfvars(Tier 2·3)를 보관하는 버킷
# - force_destroy = false + prevent_destroy: 객체가 남아 있으면 삭제 불가, Terraform destroy 도 차단
resource "aws_s3_bucket" "tfstate" {
  bucket        = local.state_bucket_name
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }

  tags = merge(local.resource_tags, {
    Name = local.state_bucket_name
  })
}

# 버전 관리: state 가 잘못 덮어써지거나 깨졌을 때 이전 버전으로 되돌리기 위함
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# 기본 암호화: 위 KMS 키로 모든 객체를 SSE-KMS 암호화
# - bucket_key_enabled: 객체마다 KMS 를 호출하지 않고 버킷 키를 써서 KMS 요청 비용 절감
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.tfstate.arn
    }
    bucket_key_enabled = true
  }
}

# 퍼블릭 접근 4가지 모두 차단: ACL·버킷 정책 어느 쪽으로도 state 가 공개되지 않게 함
resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 버킷 정책 문서: HTTPS(TLS)가 아닌 요청은 모두 거부 → 전송 중 state 평문 노출 방지
data "aws_iam_policy_document" "tfstate_tls_only" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.tfstate.arn,
      "${aws_s3_bucket.tfstate.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

# 위 TLS 강제 정책을 버킷에 연결
resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = data.aws_iam_policy_document.tfstate_tls_only.json
}

# -----------------------------------------------------------------------------
# ③ GitHub Actions OIDC 공급자
# -----------------------------------------------------------------------------

# GitHub Actions 가 단기 토큰으로 AWS 역할을 맡게 하는 공급자 (계정당 1개)
# - 왜: 장기 액세스 키를 GitHub 시크릿에 두지 않기 위함 (public 레포 보안 원칙)
# - client_id_list = sts.amazonaws.com: aws-actions/configure-aws-credentials 의 기본 audience
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = var.github_oidc_thumbprints

  tags = merge(local.resource_tags, {
    Name = "${module.naming.prefix}-sec-cmn-oidc-github"
  })
}

# -----------------------------------------------------------------------------
# ④ 읽기 전용 CI plan 역할
# -----------------------------------------------------------------------------

# 신뢰 정책: 지정한 조직/레포의 워크플로만 이 역할을 맡을 수 있게 제한
# - aud 조건: 토큰 audience 가 sts.amazonaws.com 인지 확인
# - sub 조건: PR(plan.yml) 과 main 브랜치(drift.yml, workflow_dispatch) 실행만 허용
#   → 다른 브랜치 push·다른 레포·포크에서는 역할 위임 불가
resource "aws_iam_role" "ci_plan" {
  name               = module.naming.names.ci_plan_role
  assume_role_policy = data.aws_iam_policy_document.ci_plan_assume.json

  tags = merge(local.resource_tags, {
    Name = module.naming.names.ci_plan_role
  })
}

data "aws_iam_policy_document" "ci_plan_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        # plan.yml: main 대상 PR
        "repo:${var.github_org}/${var.infra_repo_name}:pull_request",
        # drift.yml: 기본 브랜치(main)에서 workflow_dispatch 로 실행
        "repo:${var.github_org}/${var.infra_repo_name}:ref:refs/heads/main",
        # GitHub 불변(immutable) OIDC subject 를 켠 레포 형식: repo:<org>@<id>/<repo>@<id>:...
        "repo:${var.github_org}@*/${var.infra_repo_name}@*:pull_request",
        "repo:${var.github_org}@*/${var.infra_repo_name}@*:ref:refs/heads/main",
      ]
    }
  }
}

# 계정 전체 읽기 권한(AWS 관리형 ReadOnlyAccess): plan 이 기존 리소스 상태를 조회하는 데 필요
# - 쓰기 권한이 없으므로 PR 코드가 apply 를 시도해도 실패 (apply 는 항상 사람이 수동)
resource "aws_iam_role_policy_attachment" "ci_plan_readonly" {
  role       = aws_iam_role.ci_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# state 버킷 전용 최소 권한 (거버넌스 1.2·3.5)
# - ReadStateAndTfvars: state·tfvars 객체 읽기
# - ManageLockFilesOnly: use_lockfile 잠금 파일(*.tflock)만 쓰기·삭제 → state 자체는 수정 불가
#   (plan.yml 은 -lock=false 지만 drift.yml·로컬 plan 이 잠금을 쓸 수 있어 허용)
# - KmsForStateAndLock: KMS 암호화된 state 복호화·잠금 파일 암호화
data "aws_iam_policy_document" "ci_plan_state_lock" {
  statement {
    sid       = "ReadStateAndTfvars"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetObject"]
    resources = [aws_s3_bucket.tfstate.arn, "${aws_s3_bucket.tfstate.arn}/*"]
  }

  statement {
    sid       = "ManageLockFilesOnly"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*.tflock"]
  }

  statement {
    sid       = "KmsForStateAndLock"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.tfstate.arn]
  }
}

# 위 최소 권한 문서를 CI plan 역할에 인라인 정책으로 연결
resource "aws_iam_role_policy" "ci_plan_state_lock" {
  name   = "${module.naming.prefix}-sec-cmn-pol-ci-plan-lock"
  role   = aws_iam_role.ci_plan.id
  policy = data.aws_iam_policy_document.ci_plan_state_lock.json
}
