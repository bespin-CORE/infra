# -----------------------------------------------------------------------------
# 장애 주입용 Route 53 Resolver DNS Firewall (DR 리허설 전용)
# - 규칙 그룹(RDS 주소 → BLOCK, NXDOMAIN)은 도메인이 있으면 항상 만들어 둠
# - VPC 연결만 dns_fault_injection_enabled 로 켜고 끔 → 켜고 끄는 apply 는 연결 1건만 바뀜
# - DMS(GCP → VPN → RDS)는 GCP 쪽에서 이름을 조회해 영향 없음 → 리허설 RPO 는 최선의 경우
# - 이미 열린 커넥션(HikariCP)은 DNS 를 다시 묻지 않음 → 주입 후 WAS 재시작 필요
# -----------------------------------------------------------------------------

locals {
  dns_fault_create = length(var.dns_fault_block_domains) > 0

  # naming 모듈에 항목이 없어 vpc 이름("<prefix>-pri-cmn-vpc")에서 접두를 따옴
  dns_fault_name = "${trimsuffix(local.n.vpc, "-vpc")}-dnsfw-fault"
}

resource "aws_route53_resolver_firewall_domain_list" "fault" {
  count = local.dns_fault_create ? 1 : 0

  name    = local.dns_fault_name
  domains = [for d in var.dns_fault_block_domains : "${trimsuffix(d, ".")}."]
  tags    = merge(local.tags, { Name = local.dns_fault_name })
}

resource "aws_route53_resolver_firewall_rule_group" "fault" {
  count = local.dns_fault_create ? 1 : 0

  name = local.dns_fault_name
  tags = merge(local.tags, { Name = local.dns_fault_name })
}

resource "aws_route53_resolver_firewall_rule" "fault_block" {
  count = local.dns_fault_create ? 1 : 0

  name                    = "${local.dns_fault_name}-block"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.fault[0].id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.fault[0].id
  priority                = 100
}

resource "aws_route53_resolver_firewall_rule_group_association" "fault" {
  count = local.dns_fault_create && var.dns_fault_injection_enabled ? 1 : 0

  name                   = local.dns_fault_name
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.fault[0].id
  vpc_id                 = aws_vpc.main.id
  priority               = 101 # 연결 우선순위 허용 범위 101~9899
  mutation_protection    = "DISABLED"
  tags                   = merge(local.tags, { Name = local.dns_fault_name })

  # 규칙이 먼저 있어야 연결 즉시 차단됨
  depends_on = [aws_route53_resolver_firewall_rule.fault_block]
}
