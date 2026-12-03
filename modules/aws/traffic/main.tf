# =============================================================================
# modules/aws/traffic — S3 스토리지 · 수명주기 (통합 로그, WAF 로그, 503 공지)
# =============================================================================

# -----------------------------------------------------------------------------
# 1. 서울 통합 로그 버킷 (CloudTrail, ALB, VPC Flow, CloudFront)
# - Append-only 로그 데이터이므로 Versioning OFF 로 두고 Prefix별 Expiration만 적용
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "logs" {
  bucket = local.names["logs_s3"]

  tags = merge(local.cmn_tags, {
    Name = local.names["logs_s3"]
  })
}

resource "aws_s3_bucket_versioning" "logs" {
  bucket = aws_s3_bucket.logs.id

  versioning_configuration {
    status = "Disabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket = aws_s3_bucket.logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket                                 = aws_s3_bucket.logs.id
  transition_default_minimum_object_size = "all_storage_classes_128K"

  dynamic "rule" {
    for_each = var.log_retention_days
    content {
      id     = "${rule.key}-logs-retention"
      status = "Enabled"

      filter {
        prefix = "${rule.key}/"
      }

      expiration {
        days = rule.value
      }
    }
  }

  rule {
    id     = "abort-incomplete-multipart"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.logs]
}

data "aws_iam_policy_document" "logs" {
  # CloudTrail (cloudtrail/AWSLogs/<ACCOUNT_ID>/*)
  statement {
    sid    = "AWSCloudTrailAclCheck"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.logs.arn]

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid    = "AWSCloudTrailWrite"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/cloudtrail/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # VPC Flow Logs 및 CloudFront 표준 로그 v2 (vpc-flow/AWSLogs/..., cloudfront/AWSLogs/...)
  statement {
    sid    = "AWSLogDeliveryAclCheck"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.logs.arn]

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid    = "AWSLogDeliveryWrite"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    actions = ["s3:PutObject"]
    resources = [
      "${aws_s3_bucket.logs.arn}/vpc-flow/AWSLogs/${data.aws_caller_identity.current.account_id}/*",
      "${aws_s3_bucket.logs.arn}/cloudfront/AWSLogs/${data.aws_caller_identity.current.account_id}/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # ALB 액세스 로그 (alb/AWSLogs/<ACCOUNT_ID>/*)
  statement {
    sid    = "AWSALBAccessLogsWrite"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.current.arn]
    }

    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/alb/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.id
  policy = data.aws_iam_policy_document.logs.json
}

# -----------------------------------------------------------------------------
# 1-1. CloudTrail 트레일 (계정 API 호출 감사 로그 → 위 통합 로그 버킷 cloudtrail/)
# - 모든 리전 + 글로벌 서비스 이벤트: us-east-1(IAM·CloudFront·WAF·Route 53)과 안 쓰는 리전 활동도 기록
# - 관리 이벤트 읽기·쓰기 전체: GetSecretValue 같은 읽기 이벤트도 조회 대상. 계정의 첫 트레일이라 무료
# - 무결성 검증: 다이제스트 파일도 cloudtrail/ 경로에 쌓여 같은 365일 보관 규칙을 따름
# - 데이터 이벤트·Insights·CloudWatch Logs 전송은 하지 않음. 보안 알림은 EventBridge 규칙으로 처리
# - s3_key_prefix 는 위 버킷 정책 경로(cloudtrail/AWSLogs/<ACCOUNT_ID>/*)와 같아야 함
# -----------------------------------------------------------------------------
resource "aws_cloudtrail" "main" {
  name           = module.naming.names.cloudtrail
  s3_bucket_name = aws_s3_bucket.logs.id
  s3_key_prefix  = "cloudtrail"

  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  enable_logging                = true

  advanced_event_selector {
    name = "management-events-all"

    field_selector {
      field  = "eventCategory"
      equals = ["Management"]
    }
  }

  tags = merge(local.cmn_tags, {
    Name = module.naming.names.cloudtrail
  })

  # 버킷 정책이 먼저 있어야 트레일 생성 때 버킷 쓰기 권한 확인을 통과함
  # (없으면 InsufficientS3BucketPolicyException)
  depends_on = [aws_s3_bucket_policy.logs]
}

# -----------------------------------------------------------------------------
# 2. us-east-1 CloudFront WAF 로그 버킷 (aws-waf-logs-* 접두사 필수)
# - AWS 기본 관리형 KMS(aws/s3) 미지원 -> SSE-S3(AES256) 적용
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "waf_logs" {
  count    = var.enable_waf_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = local.names["waf_logs_s3"]

  tags = merge(local.web_tags, {
    Name = local.names["waf_logs_s3"]
  })
}

resource "aws_s3_bucket_versioning" "waf_logs" {
  count    = var.enable_waf_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.waf_logs[0].id

  versioning_configuration {
    status = "Disabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "waf_logs" {
  count    = var.enable_waf_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.waf_logs[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "waf_logs" {
  count    = var.enable_waf_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.waf_logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "waf_logs" {
  count                                  = var.enable_waf_bucket ? 1 : 0
  provider                               = aws.us_east_1
  bucket                                 = aws_s3_bucket.waf_logs[0].id
  transition_default_minimum_object_size = "all_storage_classes_128K"

  rule {
    id     = "waf-logs-retention"
    status = "Enabled"

    filter {}

    expiration {
      days = var.waf_log_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.waf_logs]
}

data "aws_iam_policy_document" "waf_logs" {
  count = var.enable_waf_bucket ? 1 : 0

  statement {
    sid    = "AWSLogDeliveryAclCheck"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.waf_logs[0].arn]

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:*"]
    }
  }

  statement {
    sid    = "AWSLogDeliveryWrite"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.waf_logs[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

resource "aws_s3_bucket_policy" "waf_logs" {
  count    = var.enable_waf_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.waf_logs[0].id
  policy   = data.aws_iam_policy_document.waf_logs[0].json
}

# -----------------------------------------------------------------------------
# 3. us-east-1 503 장애 공지 정적 페이지 버킷
# - Versioning ON + 현재 버전 만료 금지 + 이전 버전 30일 정리
# - 추후 CloudFront OAC 배포 ARN 생성 시 버킷 정책 추가 연결
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "notice" {
  count    = var.enable_notice_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = local.names["notice_s3"]

  tags = merge(local.web_tags, {
    Name = local.names["notice_s3"]
  })
}

resource "aws_s3_bucket_versioning" "notice" {
  count    = var.enable_notice_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.notice[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "notice" {
  count    = var.enable_notice_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.notice[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "notice" {
  count    = var.enable_notice_bucket ? 1 : 0
  provider = aws.us_east_1
  bucket   = aws_s3_bucket.notice[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "notice" {
  count                                  = var.enable_notice_bucket ? 1 : 0
  provider                               = aws.us_east_1
  bucket                                 = aws_s3_bucket.notice[0].id
  transition_default_minimum_object_size = "all_storage_classes_128K"

  rule {
    id     = "cleanup-noncurrent-notice-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.notice_noncurrent_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = var.abort_incomplete_multipart_days
    }
  }

  rule {
    id     = "cleanup-expired-delete-markers"
    status = "Enabled"

    filter {}

    expiration {
      expired_object_delete_marker = true
    }
  }

  depends_on = [aws_s3_bucket_versioning.notice]
}
