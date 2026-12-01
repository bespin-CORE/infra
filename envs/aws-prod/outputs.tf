# 모듈 출력을 <모듈명>_<출력명> 으로 다시 내보냄 (AGENTS A4). 민감 값은 sensitive = true

output "vpc_vpc_id" {
  description = "gitops: LBC vpcId"
  value       = module.vpc.vpc_id
}

output "vpc_vpc_cidr" {
  value = module.vpc.vpc_cidr
}

output "vpc_public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

output "vpc_private_app_subnet_ids" {
  value = module.vpc.private_app_subnet_ids
}

output "vpc_private_db_subnet_ids" {
  value = module.vpc.private_db_subnet_ids
}

output "vpc_private_route_table_ids" {
  description = "앱 서브넷 라우팅 테이블 (2a, 2c). VPN 라우트 전파 대상"
  value       = module.vpc.private_route_table_ids
}

output "vpc_db_route_table_id" {
  value = module.vpc.db_route_table_id
}

output "vpc_nat_public_ips" {
  value = module.vpc.nat_public_ips
}

output "vpc_mgmt_sg_id" {
  value = module.vpc.mgmt_sg_id
}

output "vpc_mgmt_iam_role_arn" {
  value = module.vpc.mgmt_iam_role_arn
}

output "vpc_mgmt_instance_profile_name" {
  value = module.vpc.mgmt_instance_profile_name
}

output "vpc_mgmt_instance_id" {
  description = "aws ssm start-session --target <이 값>"
  value       = module.vpc.mgmt_instance_id
}

output "vpc_mgmt_private_ip" {
  value = module.vpc.mgmt_private_ip
}
