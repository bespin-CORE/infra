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

# -----------------------------------------------------------------------------
# modules/aws/iam · eks · pod-identity (eks·pod_identity 는 Phase 1 에서 null)
# -----------------------------------------------------------------------------
output "eks_cluster_name" {
  description = "gitops: karpenter settings.clusterName, LBC clusterName"
  value       = one(module.eks[*].cluster_name)
}

output "eks_cluster_arn" {
  value = one(module.eks[*].cluster_arn)
}

output "eks_cluster_endpoint" {
  value = one(module.eks[*].cluster_endpoint)
}

output "eks_cluster_security_group_id" {
  description = "EKS 클러스터 SG (modules/aws/db, cache 인바운드 허용 대상)"
  value       = one(module.eks[*].cluster_security_group_id)
}

output "eks_application_log_group_name" {
  description = "gitops: aws-for-fluent-bit cloudWatchLogs.logGroupName"
  value       = one(module.eks[*].application_log_group_name)
}

output "eks_karpenter_interruption_queue_name" {
  description = "gitops: karpenter settings.interruptionQueue"
  value       = one(module.eks[*].karpenter_interruption_queue_name)
}

output "iam_karpenter_node_role_name" {
  description = "gitops: EC2NodeClass.spec.role"
  value       = module.iam.karpenter_node_role_name
}

output "pod_identity_role_arns" {
  description = "Pod Identity 역할 ARN 7종"
  value       = one(module.pod_identity[*].role_arns)
}

output "pod_identity_db_backup_role_arn" {
  description = "GCP modules/gcp/db 의 AWS WIF 신뢰 대상"
  value       = one(module.pod_identity[*].db_backup_role_arn)
}

# -----------------------------------------------------------------------------
# modules/aws/traffic — S3 버킷 (통합 로그, WAF 로그, 503 공지)
# -----------------------------------------------------------------------------
output "traffic_logs_bucket_name" {
  description = "서울 통합 로그 S3 버킷 이름"
  value       = module.traffic.logs_bucket_name
}

output "traffic_logs_bucket_arn" {
  description = "서울 통합 로그 S3 버킷 ARN"
  value       = module.traffic.logs_bucket_arn
}

output "traffic_waf_logs_bucket_name" {
  description = "us-east-1 CloudFront WAF 로그 S3 버킷 이름"
  value       = module.traffic.waf_logs_bucket_name
}

output "traffic_waf_logs_bucket_arn" {
  description = "us-east-1 CloudFront WAF 로그 S3 버킷 ARN"
  value       = module.traffic.waf_logs_bucket_arn
}

output "traffic_notice_bucket_name" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 이름"
  value       = module.traffic.notice_bucket_name
}

output "traffic_notice_bucket_arn" {
  description = "us-east-1 503 정적 공지 페이지 S3 버킷 ARN"
  value       = module.traffic.notice_bucket_arn
}

output "traffic_health_check_alarm_id" {
  description = "알람용 Route 53 헬스체크 ID (⑤ us-east-1 CloudWatch 알람 대상)"
  value       = module.traffic.health_check_alarm_id
}

output "traffic_health_check_failover_id" {
  description = "전환용 Route 53 헬스체크 ID (apex Primary 부착, 항상 disabled)"
  value       = module.traffic.health_check_failover_id
}

output "traffic_dr_failover_active" {
  description = "현재 전환 상태 (true 면 apex → GCP)"
  value       = module.traffic.dr_failover_active
}

output "db_address" {
  description = "gitops: MYSQL_URL 호스트 (jdbc:mysql://<address>:3306/vetcore)"
  value       = module.db.address
}

output "db_port" {
  value = module.db.port
}

output "db_security_group_id" {
  value = module.db.security_group_id
}

output "db_master_user_secret_arn" {
  description = "RDS 가 관리하는 마스터 암호 시크릿 (rds!db-…, 7일 자동 교체)"
  value       = module.db.master_user_secret_arn
}

output "cache_primary_endpoint_address" {
  description = "gitops: VALKEY_HOST"
  value       = module.cache.primary_endpoint_address
}

output "cache_port" {
  value = module.cache.port
}

output "cache_security_group_id" {
  value = module.cache.security_group_id
}

output "cache_secret_arn" {
  description = "vetcore/prod/redis (VALKEY_HOST, VALKEY_PORT, VALKEY_PASSWORD). ESO 동기화 대상"
  value       = module.cache.secret_arn
}

# -----------------------------------------------------------------------------
# modules/aws/edge — 인증서·ALB SG·CloudFront
# -----------------------------------------------------------------------------
output "edge_acm_alb_certificate_arn" {
  description = "ALB 인증서 ARN (서울). LBC 가 Ingress tls.hosts 로 자동 탐색"
  value       = module.edge.acm_alb_certificate_arn
}

output "edge_acm_cf_certificate_arn" {
  description = "CloudFront 인증서 ARN (us-east-1)"
  value       = module.edge.acm_cf_certificate_arn
}

output "edge_alb_security_group_name" {
  description = "gitops Ingress alb.ingress.kubernetes.io/security-groups 값"
  value       = module.edge.alb_security_group_name
}

output "edge_cloudfront_distribution_id" {
  description = "CloudFront 배포 ID (edge_create_cloudfront = false 면 null)"
  value       = module.edge.cloudfront_distribution_id
}

output "edge_cloudfront_domain_name" {
  description = "CloudFront 기본 도메인"
  value       = module.edge.cloudfront_domain_name
}

# -----------------------------------------------------------------------------
# modules/aws/registry — ECR·CI push 역할
# -----------------------------------------------------------------------------
# gitops values 의 image.repository 값 (키: web·was)
output "registry_repository_urls" {
  description = "ECR 레포 URL 맵 (web·was)"
  value       = module.registry.repository_urls
}

output "registry_repository_arns" {
  description = "ECR 레포 ARN 맵 (web·was)"
  value       = module.registry.repository_arns
}

# 앱 레포 GitHub 변수 AWS_CI_PUSH_ROLE_ARN 에 넣을 값 (configure-aws-credentials 의 role-to-assume)
output "registry_ci_push_role_arn" {
  description = "GitHub Actions ECR push 역할 ARN"
  value       = module.registry.ci_push_role_arn
}

output "edge_ops_zone_id" {
  description = "PHZ ops.<도메인> ID"
  value       = module.edge.ops_zone_id
}

output "edge_alb_ops_name" {
  description = "gitops 운영 Ingress load-balancer-name 값"
  value       = module.edge.alb_ops_name
}

output "edge_alb_ops_security_group_name" {
  description = "gitops 운영 Ingress security-groups 값"
  value       = module.edge.alb_ops_security_group_name
}

output "traffic_cloudtrail_arn" {
  description = "CloudTrail 트레일 ARN"
  value       = module.traffic.cloudtrail_arn
}

output "edge_waf_web_acl_arn" {
  description = "CloudFront WAF Web ACL ARN (us-east-1)"
  value       = module.edge.waf_web_acl_arn
}

output "edge_waf_mode" {
  description = "CloudFront WAF 모드 (count / block)"
  value       = module.edge.waf_mode
}

# -----------------------------------------------------------------------------
# modules/aws/vpn
# -----------------------------------------------------------------------------

output "vpn_vpn_gateway_id" {
  value = module.vpn.vpn_gateway_id
}

output "vpn_vpn_connection_ids" {
  value = module.vpn.vpn_connection_ids
}

# GCP 로 넘길 값: envs/gcp-prod 버킷 tfvars 의 vpn_aws_tunnels (PSK 는 들어 있지 않음)
output "vpn_tunnels_for_gcp" {
  value = module.vpn.tunnels_for_gcp
}

# -----------------------------------------------------------------------------
# Amazon Athena 운영 로그 분석 (athena-ops.tf)
# -----------------------------------------------------------------------------

output "athena_ops_workgroup_name" {
  description = "운영 로그 분석 전용 Athena Workgroup 이름 (쿼리당 1GB 스캔 상한 강제)"
  value       = aws_athena_workgroup.ops.name
}

output "athena_ops_glue_database_name" {
  description = "ALB · CloudFront WAF · CloudTrail 로그 테이블이 등록된 Glue Database 이름"
  value       = aws_glue_catalog_database.ops_logs.name
}

output "athena_ops_results_bucket_name" {
  description = "Athena 쿼리 결과 CSV 저장 전용 S3 버킷 이름 (14일 Lifecycle 자동 삭제)"
  value       = aws_s3_bucket.athena_results.bucket
}

output "athena_ops_console_url" {
  description = "AWS Athena 쿼리 편집기 콘솔 바로가기 URL"
  value       = "https://${var.aws_region}.console.aws.amazon.com/athena/home?region=${var.aws_region}#/query-editor"
}
