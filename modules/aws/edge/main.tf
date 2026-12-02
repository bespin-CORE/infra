# =============================================================================
# modules/aws/edge/main.tf — 1차 apply 대상 (ALB 가 없어도 만들 수 있는 것)
#   1. ACM 인증서 2개 + DNS 검증 (cf: us-east-1, alb: 서울. alb 는 LBC 가 Ingress tls.hosts 로 자동 탐색)
#   2. ALB 보안 그룹 (ALB 자체는 gitops Ingress → LBC 가 만듦. Ingress 가 SG 를 이름으로 지정)
# Route 53 호스팅 영역은 콘솔로 만든 것을 조회만 함 (지우면 도메인 NS 위임이 깨짐)
# CloudFront·VPC origin·Alias 레코드는 cloudfront.tf (create_cloudfront = true 일 때)
# =============================================================================

data "aws_route53_zone" "main" {
  name         = var.domain_name
  private_zone = false
}

# -----------------------------------------------------------------------------
# 1. ACM 인증서
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "cf" {
  provider = aws.us_east_1

  domain_name               = var.domain_name
  subject_alternative_names = local.cf_sans
  validation_method         = "DNS"

  tags = merge(local.tags, { Name = local.names["acm_cf"] })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "alb" {
  domain_name               = var.domain_name
  subject_alternative_names = local.alb_sans
  validation_method         = "DNS"

  tags = merge(local.tags, { Name = local.names["acm_alb"] })

  lifecycle {
    create_before_destroy = true
  }
}

# DNS 검증 레코드 (두 인증서가 같은 도메인이면 같은 CNAME 을 쓰므로 도메인당 한 벌)
resource "aws_route53_record" "acm_validation" {
  for_each = local.validation_domains

  zone_id = data.aws_route53_zone.main.zone_id
  name    = local.validation_options[each.value].resource_record_name
  type    = local.validation_options[each.value].resource_record_type
  records = [local.validation_options[each.value].resource_record_value]
  ttl     = 300

  allow_overwrite = true # 예전 인증서가 남긴 같은 CNAME 이 영역에 있어도 덮어씀
}

# 검증 완료(ISSUED)까지 기다림. 보통 1~5분
resource "aws_acm_certificate_validation" "cf" {
  provider = aws.us_east_1

  certificate_arn = aws_acm_certificate.cf.arn
  validation_record_fqdns = [
    for d in concat([var.domain_name], local.cf_sans) : aws_route53_record.acm_validation[d].fqdn
  ]
}

resource "aws_acm_certificate_validation" "alb" {
  certificate_arn = aws_acm_certificate.alb.arn
  validation_record_fqdns = [
    for d in concat([var.domain_name], local.alb_sans) : aws_route53_record.acm_validation[d].fqdn
  ]
}

# -----------------------------------------------------------------------------
# 2. ALB 보안 그룹 — gitops Ingress 의 alb.ingress.kubernetes.io/security-groups 가 이 이름으로 찾음
#    인바운드: CloudFront VPC origin 관리형 SG 에서 443 만 (cloudfront.tf, create_cloudfront)
#    아웃바운드: VPC 안 web 파드 포트만 (파드 쪽 인바운드는 LBC 가 manage-backend-security-group-rules 로 추가)
# -----------------------------------------------------------------------------
resource "aws_security_group" "alb" {
  name        = local.names["alb_sg"]
  description = "VetCore internal ALB (CloudFront VPC origin only)"
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = local.names["alb_sg"] })
}

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = var.app_port
  to_port           = var.app_port
  description       = "web pod ${var.app_port} (target-type ip)"

  tags = merge(local.tags, { Name = "${local.names["alb_sg"]}-egress-app" })
}
