# =============================================================================
# modules/aws/edge/outputs.tf — 인증서 ARN, ALB 보안 그룹, CloudFront
# =============================================================================

output "zone_id" {
  description = "Route 53 호스팅 영역 ID"
  value       = data.aws_route53_zone.main.zone_id
}

output "acm_cf_certificate_arn" {
  description = "CloudFront 인증서 ARN (us-east-1, 검증 완료 후 값)"
  value       = aws_acm_certificate_validation.cf.certificate_arn
}

output "acm_alb_certificate_arn" {
  description = "ALB 인증서 ARN (서울, 검증 완료 후 값). LBC 는 Ingress tls.hosts 로 자동 탐색"
  value       = aws_acm_certificate_validation.alb.certificate_arn
}

output "alb_security_group_id" {
  description = "ALB 보안 그룹 ID"
  value       = aws_security_group.alb.id
}

output "alb_security_group_name" {
  description = "gitops Ingress alb.ingress.kubernetes.io/security-groups 에 넣는 이름"
  value       = aws_security_group.alb.name
}

output "cloudfront_distribution_id" {
  description = "CloudFront 배포 ID (create_cloudfront = false 면 null). 캐시 무효화에 사용"
  value       = one(aws_cloudfront_distribution.main[*].id)
}

output "cloudfront_domain_name" {
  description = "CloudFront 기본 도메인 (*.cloudfront.net)"
  value       = one(aws_cloudfront_distribution.main[*].domain_name)
}

output "cloudfront_hosted_zone_id" {
  description = "CloudFront Alias 대상 호스팅 영역 ID (create_cloudfront = false 면 null). aws/traffic failover Primary Alias 에 사용"
  value       = one(aws_cloudfront_distribution.main[*].hosted_zone_id)
}

# -----------------------------------------------------------------------------
# 운영 도구 내부 진입 (ops.tf)
# -----------------------------------------------------------------------------
output "ops_zone_id" {
  description = "PHZ ops.<도메인> ID"
  value       = aws_route53_zone.ops.zone_id
}

output "acm_ops_certificate_arn" {
  description = "*.ops 인증서 ARN (서울, 검증 완료 후 값). LBC 는 운영 Ingress tls.hosts 로 자동 탐색"
  value       = aws_acm_certificate_validation.ops.certificate_arn
}

output "alb_ops_name" {
  description = "gitops 운영 Ingress alb.ingress.kubernetes.io/load-balancer-name 에 넣는 이름 (32자)"
  value       = local.ops_names["alb_ops"]
}

output "alb_ops_security_group_name" {
  description = "gitops 운영 Ingress alb.ingress.kubernetes.io/security-groups 에 넣는 이름"
  value       = aws_security_group.alb_ops.name
}

# -----------------------------------------------------------------------------
# WAF (waf.tf)
# -----------------------------------------------------------------------------
output "waf_web_acl_arn" {
  description = "CloudFront WAF Web ACL ARN (us-east-1, enable_waf = false 면 null)"
  value       = one(aws_wafv2_web_acl.cf[*].arn)
}

output "waf_mode" {
  description = "WAF 동작 모드 (count / block)"
  value       = var.waf_mode
}
