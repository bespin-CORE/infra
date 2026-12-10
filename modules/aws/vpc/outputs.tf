output "vpc_id" {
  value = aws_vpc.main.id
}

output "vpc_cidr" {
  value = aws_vpc.main.cidr_block
}

output "public_subnet_ids" {
  value = [aws_subnet.this["pub_2a"].id, aws_subnet.this["pub_2c"].id]
}

# NAT 경로(퍼블릭·앱 라우팅 연결)가 생긴 뒤 넘김 (EKS 노드가 아웃바운드 없이 먼저 떠서 조인 실패하는 것 방지)
output "private_app_subnet_ids" {
  value      = [aws_subnet.this["app_2a"].id, aws_subnet.this["app_2c"].id]
  depends_on = [aws_route_table_association.app, aws_route_table_association.public]
}

output "private_db_subnet_ids" {
  value = [aws_subnet.this["db_2a"].id, aws_subnet.this["db_2c"].id]
}

output "private_route_table_ids" {
  description = "앱 서브넷 라우팅 테이블 (2a, 2c). VPN 라우트 전파 대상"
  value       = [aws_route_table.app["2a"].id, aws_route_table.app["2c"].id]
}

output "db_route_table_id" {
  value = aws_route_table.db.id
}

output "nat_public_ips" {
  value = [for k in keys(local.azs) : aws_eip.nat[k].public_ip]
}

output "mgmt_sg_id" {
  value = aws_security_group.mgmt.id
}

output "mgmt_iam_role_arn" {
  value = aws_iam_role.mgmt.arn
}

output "mgmt_instance_profile_name" {
  description = "관리 EC2 생성 시 iam_instance_profile 에 넣을 값"
  value       = aws_iam_instance_profile.mgmt.name
}

output "mgmt_instance_id" {
  description = "관리 EC2 (aws ssm start-session --target <이 값>)"
  value       = try(aws_instance.mgmt[0].id, null)
}

output "mgmt_private_ip" {
  value = try(aws_instance.mgmt[0].private_ip, null)
}

output "dns_fault_injection_active" {
  description = "장애 주입 규칙 그룹이 VPC에 연결돼 있는지 (true면 RDS 이름 조회가 NXDOMAIN)"
  value       = length(aws_route53_resolver_firewall_rule_group_association.fault) > 0
}
