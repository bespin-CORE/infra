# =============================================================================
# envs/aws-prod/vpc-flow-logs.tf — VPC Flow Logs (REJECT 만) → 서울 통합 로그 버킷
#
#   보안그룹·NACL 이 막은 연결을 기록해, "허용 출처가 아니면 못 들어간다" 를 거부 기록으로 보이게 함
#   (12/17 ALB 직접 접근 시험은 시간 초과만 보였고 거부 기록은 확인하지 못했음)
#
#   대상: traffic 모듈 logs 버킷의 vpc-flow/ 접두사. 버킷 정책(delivery.logs.amazonaws.com 쓰기 허용)과
#         보관 180일(log_retention_days["vpc-flow"]) 은 traffic 모듈에 이미 있어 모듈은 수정하지 않음
#   경로: vpc-flow/AWSLogs/<계정>/vpcflowlogs/<리전>/yyyy/mm/dd/ (AWS 가 AWSLogs/<계정>/ 을 붙임)
#   비용: ACCEPT 를 빼 REJECT 만 남겨 로그량을 최소로 함. 전체 수집이 필요하면 vpc_flow_log_traffic_type
# =============================================================================

locals {
  # 리소스별 필수 태그 (provider default_tags 9개 + tier·lifecycle = 11대 공통 태그)
  flow_log_tags = {
    tier      = "cmn"
    lifecycle = var.lifecycle_tag
  }
}

resource "aws_flow_log" "vpc" {
  count = var.vpc_enable_flow_logs ? 1 : 0

  vpc_id                   = module.vpc.vpc_id
  traffic_type             = var.vpc_flow_log_traffic_type
  log_destination_type     = "s3"
  log_destination          = "${module.traffic.logs_bucket_arn}/vpc-flow/"
  max_aggregation_interval = 600

  # 버킷 정책(traffic 모듈)이 먼저 있어야 로그 전달 검사가 통과함
  depends_on = [module.traffic]

  tags = merge(local.flow_log_tags, {
    Name = "${var.project}-${var.cloud}-${var.env}-sec-cmn-flowlog-vpc"
  })
}
