# =============================================================================
# modules/aws/edge/cloudfront.tf — CloudFront (사용자 → CloudFront → VPC origin → 내부 ALB → web 파드)
#
# 순서
#   1차 apply (create_cloudfront = false): 공지 페이지 OAC·파일 업로드 (main.tf 의 ACM·ALB SG 와 함께)
#   gitops Ingress 배포 → LBC 가 내부 ALB(names.alb) 생성
#   2차 apply (create_cloudfront = true) : VPC origin, 배포, ALB SG 인바운드, 공지 버킷 정책, Alias 레코드
# =============================================================================

# -----------------------------------------------------------------------------
# 503 공지 페이지 (modules/aws/traffic 의 notice 버킷 재사용)
#   ALB 가 5xx 를 주면 CloudFront 가 /notice/index.html 로 응답
# -----------------------------------------------------------------------------
# 공지 페이지 파일 (팀 디자인, CSS·아이콘 인라인). 파일을 고치면 etag 가 바뀌어 다시 올라감
# S3 객체 태그는 최대 10개라 11개 공통 태그를 붙이면 apply 가 실패함 → provider default_tags(9개)만 적용
# tflint-ignore: aws_resource_missing_tags
resource "aws_s3_object" "notice_index" {
  count    = local.has_notice ? 1 : 0
  provider = aws.us_east_1

  bucket        = var.notice_bucket_name
  key           = local.notice_object_key
  source        = "${path.module}/notice/index.html"
  etag          = filemd5("${path.module}/notice/index.html")
  content_type  = "text/html; charset=utf-8"
  cache_control = "no-cache"
}

# 429 대기 페이지 (5xx 공지와 같은 디자인). WAF 응답 본문은 최대 4KB 라 이 파일을 직접 넣지 못함
#   → WAF 는 작은 응답(notice/busy-waf.html)만 주고, 그 안의 스크립트가 이 파일을 불러와 같은 주소에서 화면을 바꿈
# tflint-ignore: aws_resource_missing_tags
resource "aws_s3_object" "notice_busy" {
  count    = local.has_notice ? 1 : 0
  provider = aws.us_east_1

  bucket        = var.notice_bucket_name
  key           = local.notice_busy_key
  source        = "${path.module}/notice/busy.html"
  etag          = filemd5("${path.module}/notice/busy.html")
  content_type  = "text/html; charset=utf-8"
  cache_control = "no-cache"
}

resource "aws_cloudfront_origin_access_control" "notice" {
  count = local.has_notice ? 1 : 0

  name                              = "oac-${var.notice_bucket_name}"
  description                       = "CloudFront -> 503 notice S3"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# 배포 ARN 이 필요해서 CloudFront 와 함께 만듦 (traffic 모듈 README: "OAC 읽기 정책은 CloudFront 구성 시 추가")
resource "aws_s3_bucket_policy" "notice" {
  count    = var.create_cloudfront && local.has_notice ? 1 : 0
  provider = aws.us_east_1

  bucket = var.notice_bucket_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowCloudFrontOACRead"
        Effect    = "Allow"
        Principal = { Service = "cloudfront.amazonaws.com" }
        Action    = "s3:GetObject"
        Resource  = "${var.notice_bucket_arn}/*"
        Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.main[0].arn } }
      },
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [var.notice_bucket_arn, "${var.notice_bucket_arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
    ]
  })
}

# -----------------------------------------------------------------------------
# VPC origin → 내부 ALB (create_cloudfront = true)
# -----------------------------------------------------------------------------
# gitops Ingress(alb.ingress.kubernetes.io/load-balancer-name)로 LBC 가 만든 내부 ALB
data "aws_lb" "web" {
  count = var.create_cloudfront ? 1 : 0
  name  = local.names["alb"]
}

# CloudFront → ALB 443 (ALB 리스너에 서울 ACM 인증서. gitops Ingress listen-ports 가 HTTPS 443 만)
resource "aws_cloudfront_vpc_origin" "alb" {
  count = var.create_cloudfront ? 1 : 0

  vpc_origin_endpoint_config {
    name                   = local.names["cf_vpc_origin"]
    arn                    = data.aws_lb.web[0].arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "https-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  tags = merge(local.tags, { Name = local.names["cf_vpc_origin"] })
}

# VPC origin 을 처음 만들면 AWS 가 VPC 에 관리형 SG 를 자동 생성 → ALB SG 인바운드에 허용
data "aws_security_group" "cf_vpc_origin" {
  count = var.create_cloudfront ? 1 : 0

  vpc_id = var.vpc_id
  name   = "CloudFront-VPCOrigins-Service-SG"

  depends_on = [aws_cloudfront_vpc_origin.alb]
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_cf" {
  count = var.create_cloudfront ? 1 : 0

  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = data.aws_security_group.cf_vpc_origin[0].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  description                  = "CloudFront VPC origin https"

  tags = merge(local.tags, { Name = "${local.names["alb_sg"]}-ingress-cf" })
}

# -----------------------------------------------------------------------------
# CloudFront 배포
# -----------------------------------------------------------------------------
resource "aws_cloudfront_distribution" "main" {
  count = var.create_cloudfront ? 1 : 0

  comment             = local.names["cloudfront"]
  aliases             = local.cf_aliases
  enabled             = true
  http_version        = "http2"
  is_ipv6_enabled     = true
  price_class         = "PriceClass_All"
  retain_on_delete    = false
  wait_for_deployment = true

  # WAF (waf.tf). CLOUDFRONT 범위 Web ACL 은 ID 가 아니라 ARN 으로 연결
  web_acl_id = one(aws_wafv2_web_acl.cf[*].arn)

  tags = merge(local.tags, { Name = local.names["cloudfront"] })

  # ALB 5xx → 503 공지 페이지. 캐시 시간은 코드별 (locals.notice_error_ttl)
  dynamic "custom_error_response" {
    for_each = local.has_notice ? local.notice_error_ttl : {}
    content {
      error_code            = tonumber(custom_error_response.key)
      response_code         = 503
      response_page_path    = "/${local.notice_object_key}"
      error_caching_min_ttl = custom_error_response.value
    }
  }

  default_cache_behavior {
    target_origin_id = local.cf_origin_alb
    allowed_methods  = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods   = ["GET", "HEAD"]
    cache_policy_id  = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # 관리형 CachingDisabled
    # 관리형 AllViewer: Host 헤더(bespin-core.cloud 등)를 ALB 로 전달
    # → CloudFront 가 ALB 인증서를 Host 기준으로 검증 (ALB DNS 이름은 인증서에 없어서 HostHeader 를 빼면 502)
    origin_request_policy_id = "216adef6-5c7f-47e4-b989-5492eafa07d3"
    compress                 = true
    viewer_protocol_policy   = "redirect-to-https"
  }

  dynamic "ordered_cache_behavior" {
    for_each = local.has_notice ? [1] : []
    content {
      path_pattern           = "/notice/*"
      target_origin_id       = local.cf_origin_notice
      allowed_methods        = ["GET", "HEAD"]
      cached_methods         = ["GET", "HEAD"]
      cache_policy_id        = "658327ea-f89d-4fab-a63d-7e88639e58f6" # 관리형 CachingOptimized
      compress               = true
      viewer_protocol_policy = "redirect-to-https"
    }
  }

  # 정적 파일 (nginx 가 Cache-Control max-age=43200 으로 줌) → 엣지에서 캐시해 오리진(ALB→WEB→WAS) 부하를 줄임
  # HTML·API 는 세션·CSRF·잔여 정원 때문에 캐시하지 않음 (default_cache_behavior 의 CachingDisabled 유지)
  ordered_cache_behavior {
    path_pattern           = "/resources/*"
    target_origin_id       = local.cf_origin_alb
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = aws_cloudfront_cache_policy.static[0].id
    compress               = true
    viewer_protocol_policy = "redirect-to-https"
  }

  origin {
    origin_id           = local.cf_origin_alb
    domain_name         = data.aws_lb.web[0].dns_name
    connection_attempts = 3
    connection_timeout  = 10

    vpc_origin_config {
      vpc_origin_id            = aws_cloudfront_vpc_origin.alb[0].id
      origin_keepalive_timeout = 5
      # 타임아웃 순서 유지: nginx proxy_read_timeout 25초 < 여기 30초 < ALB idle 60초
      # (nginx 가 더 길면 CloudFront 가 먼저 끊어 ALB 460 이 남. gitops/overlays/aws-prod/README.md 참고)
      origin_read_timeout = 30
    }
  }

  dynamic "origin" {
    for_each = local.has_notice ? [1] : []
    content {
      origin_id                = local.cf_origin_notice
      domain_name              = local.notice_bucket_domain
      origin_access_control_id = aws_cloudfront_origin_access_control.notice[0].id
      connection_attempts      = 3
      connection_timeout       = 10
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
      locations        = []
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.cf.certificate_arn # 검증 완료 후 연결
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# /resources/* 캐시 정책. 관리형 CachingOptimized 를 쓰지 않는 이유:
# ALB 오리진은 Host 헤더가 있어야 인증서 검증이 됨(없으면 502). Host 를 넘기려고 관리형 AllViewer 요청 정책을 붙이면
# 쿠키까지 오리진으로 감 → Host·쿼리만 캐시 키(= 오리진 전달)에 넣고 쿠키는 빼서 사용자별 응답이 캐시에 섞이지 않게 함
resource "aws_cloudfront_cache_policy" "static" {
  count = var.create_cloudfront ? 1 : 0

  name        = local.cf_static_cache_policy
  comment     = "static /resources/* (Host + query, no cookies)"
  min_ttl     = 0
  default_ttl = 86400    # 오리진이 Cache-Control 을 안 줄 때
  max_ttl     = 31536000 # 오리진 max-age 를 이 값까지 따름

  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_gzip   = true
    enable_accept_encoding_brotli = true

    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      header_behavior = "whitelist"
      headers {
        items = ["Host"]
      }
    }
    query_strings_config {
      query_string_behavior = "all" # ?v= 같은 버전 쿼리가 바뀌면 새로 받음
    }
  }
}

# 도메인 → CloudFront (apex + cf_san_prefixes, A·AAAA)
# - allow_overwrite = false: 같은 이름 레코드가 이미 있으면(예: 다른 모듈의 DR 페일오버 레코드) 덮어쓰지 않고 실패
#   (덮어쓴 뒤 create_cloudfront=false 로 끄면 원래 값이 복구되지 않음)
# - create_cloudfront=false 는 롤백이 아니라 철거: 이 레코드가 지워져 도메인이 응답하지 않음
resource "aws_route53_record" "cf_alias" {
  for_each = var.create_cloudfront ? local.cf_alias_records : {}

  zone_id         = data.aws_route53_zone.main.zone_id
  name            = each.value.name
  type            = each.value.type
  allow_overwrite = false

  alias {
    name                   = aws_cloudfront_distribution.main[0].domain_name
    zone_id                = aws_cloudfront_distribution.main[0].hosted_zone_id
    evaluate_target_health = false
  }

  # 도메인을 CloudFront 로 돌리기 전에 CloudFront → ALB 443 허용과 공지 버킷 읽기 정책이 먼저 끝나야 함
  # (배포만 기다리면 SG 규칙이 늦거나 실패했을 때 사이트가 502·403 상태로 공개됨)
  depends_on = [
    aws_vpc_security_group_ingress_rule.alb_from_cf,
    aws_s3_bucket_policy.notice,
  ]
}
