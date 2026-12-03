# =============================================================================
# modules/aws/edge/ops.tf — 운영 도구(Grafana·Argo CD 등) 내부 진입 (B안)
#
#   운영자(관리 EC2·VPN) → *.ops.<도메인> (PHZ, VPC 안에서만 조회) → 운영 내부 ALB(LBC 생성) → 운영 도구 파드
#
#   1차 apply: PHZ ops.<도메인> + ACM *.ops.<도메인>(공개 영역 DNS 검증) + 운영 ALB SG
#   gitops 운영 Ingress(group.name 공유, load-balancer-name = names.alb_ops) → LBC 가 운영 ALB 생성
#   2차 apply (create_ops_dns = true): PHZ 와일드카드 *.ops → 운영 ALB Alias
#
# 이름: naming tier 는 web·app·db·cmn 만 허용 → 운영 도구는 cmn + 접미사 -ops
#       (modules/naming 에 키가 없어 같은 규칙으로 조합. naming 키 추가는 후속 PR)
# =============================================================================

# -----------------------------------------------------------------------------
# PHZ ops.<도메인> — VPC 에 연결된 Private Hosted Zone (인터넷에서는 조회되지 않음)
# -----------------------------------------------------------------------------
resource "aws_route53_zone" "ops" {
  name    = local.ops_domain
  comment = "VetCore ops tools (internal only)"

  vpc {
    vpc_id = var.vpc_id
  }

  tags = merge(local.ops_tags, { Name = local.ops_domain })
}

# -----------------------------------------------------------------------------
# ACM *.ops.<도메인> (서울) — 운영 ALB HTTPS 리스너. LBC 가 Ingress tls.hosts 로 자동 탐색
# DNS 검증 CNAME 은 ACM 이 공개 DNS 로 확인하므로 공개 영역(bespin-core.cloud)에 만듦
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "ops" {
  domain_name       = local.ops_wildcard
  validation_method = "DNS"

  tags = merge(local.ops_tags, { Name = local.ops_names["acm_ops"] })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "acm_ops_validation" {
  # 키는 변수에서 계산한 도메인이라 plan 때 정해짐 (인증서 생성 전에도 for_each 가능)
  for_each = toset([local.ops_wildcard])

  zone_id = data.aws_route53_zone.main.zone_id
  name    = local.ops_validation_options[each.value].resource_record_name
  type    = local.ops_validation_options[each.value].resource_record_type
  records = [local.ops_validation_options[each.value].resource_record_value]
  ttl     = 300

  allow_overwrite = true # 예전 인증서가 남긴 같은 검증 CNAME 이 있어도 덮어씀 (검증 전용 레코드)
}

resource "aws_acm_certificate_validation" "ops" {
  certificate_arn         = aws_acm_certificate.ops.arn
  validation_record_fqdns = [for r in aws_route53_record.acm_ops_validation : r.fqdn]
}

# -----------------------------------------------------------------------------
# 운영 ALB 보안 그룹 — gitops 운영 Ingress 의 alb.ingress.kubernetes.io/security-groups 가 이 이름으로 찾음
#   인바운드 443: 관리 EC2 SG 등 허용 SG + 허용 CIDR (VPN 등)
#   아웃바운드: VPC 안 운영 도구 파드 포트만 (파드 쪽 인바운드는 LBC 가 manage-backend-security-group-rules 로 추가)
# -----------------------------------------------------------------------------
resource "aws_security_group" "alb_ops" {
  name        = local.ops_names["alb_ops_sg"]
  description = "VetCore internal ops ALB (Grafana, Argo CD)"
  vpc_id      = var.vpc_id

  tags = merge(local.ops_tags, { Name = local.ops_names["alb_ops_sg"] })
}

resource "aws_vpc_security_group_ingress_rule" "alb_ops_from_sg" {
  for_each = var.ops_allowed_security_group_ids

  security_group_id            = aws_security_group.alb_ops.id
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  description                  = "ops https from ${each.key}"

  tags = merge(local.ops_tags, { Name = "${local.ops_names["alb_ops_sg"]}-ingress-${each.key}" })
}

resource "aws_vpc_security_group_ingress_rule" "alb_ops_from_cidr" {
  for_each = var.ops_allowed_cidrs

  security_group_id = aws_security_group.alb_ops.id
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "ops https from ${each.key}"

  tags = merge(local.ops_tags, { Name = "${local.ops_names["alb_ops_sg"]}-ingress-${each.key}" })
}

resource "aws_vpc_security_group_egress_rule" "alb_ops_to_app" {
  for_each = toset([for p in var.ops_target_ports : tostring(p)])

  security_group_id = aws_security_group.alb_ops.id
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
  description       = "ops tool pod ${each.value} (target-type ip)"

  tags = merge(local.ops_tags, { Name = "${local.ops_names["alb_ops_sg"]}-egress-${each.value}" })
}

# -----------------------------------------------------------------------------
# 2차: PHZ 와일드카드 *.ops → 운영 ALB (create_ops_dns = true, 운영 ALB 생성 후)
#   운영 도구가 늘어도 Ingress host 만 추가하면 됨 (이 레코드는 그대로)
# -----------------------------------------------------------------------------
data "aws_lb" "ops" {
  count = var.create_ops_dns ? 1 : 0
  name  = local.ops_names["alb_ops"]

  # 이름만 맞으면 연결되지 않도록, 운영 ALB 가 내부 진입 조건을 지키는지 확인 (아니면 plan 실패, 레코드 미생성)
  # - internal (internet-facing 이면 운영 도구가 인터넷에 열릴 수 있음)
  # - 같은 VPC
  # - 운영 ALB SG 가 붙어 있음 (Ingress security-groups 누락 시 LBC 기본 SG 가 붙음)
  lifecycle {
    postcondition {
      condition     = self.internal && self.vpc_id == var.vpc_id && contains(tolist(self.security_groups), aws_security_group.alb_ops.id)
      error_message = "운영 ALB ${local.ops_names["alb_ops"]} 가 내부 진입 조건을 지키지 않습니다 (internal·같은 VPC·SG ${local.ops_names["alb_ops_sg"]} 필요). gitops 운영 Ingress 의 scheme: internal, security-groups 를 확인하세요."
    }
  }
}

resource "aws_route53_record" "ops_wildcard" {
  count = var.create_ops_dns ? 1 : 0

  zone_id = aws_route53_zone.ops.zone_id
  name    = local.ops_wildcard
  type    = "A"

  alias {
    name                   = data.aws_lb.ops[0].dns_name
    zone_id                = data.aws_lb.ops[0].zone_id
    evaluate_target_health = true
  }
}
