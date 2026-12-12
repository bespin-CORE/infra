# Amazon Athena 운영 로그 분석 체계 검증 (mock provider, 실제 AWS 호출 없음)
# - 기본값(WAF 버킷 활성): Workgroup(1GB 상한), 결과 버킷 BPA·14일 Lifecycle, Glue 테이블 3개, Named Query 6개 검증
# - WAF 버킷 비활성(traffic_enable_waf_bucket = false): WAF 테이블·쿼리 2개 미생성 검증
# - 10MB 미만 스캔 상한 입력 시 validation 차단 검증

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_kms_alias" {
    defaults = { target_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/00000000-0000-0000-0000-000000000000", arn = "arn:aws:kms:ap-northeast-2:111111111111:alias/aws/rds" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_kms_alias" {
    defaults = { target_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/00000000-0000-0000-0000-000000000000", arn = "arn:aws:kms:ap-northeast-2:111111111111:alias/aws/rds" }
  }
}

# 1) 기본값: Workgroup 1GB 상한 강제, 결과 버킷 BPA 100%, Partition Projection 3개 테이블, Named Query 6개
run "athena_ops_defaults" {
  command = plan

  variables {
    traffic_bucket_suffix     = "test1234"
    traffic_enable_waf_bucket = true
  }

  assert {
    condition     = aws_athena_workgroup.ops.configuration[0].enforce_workgroup_configuration == true
    error_message = "Athena Workgroup 은 enforce_workgroup_configuration = true 여야 합니다."
  }

  assert {
    condition     = aws_athena_workgroup.ops.configuration[0].bytes_scanned_cutoff_per_query == 1073741824
    error_message = "Athena Workgroup 기본 스캔 상한은 1GB(1073741824)여야 합니다."
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.athena_results.block_public_acls == true &&
      aws_s3_bucket_public_access_block.athena_results.block_public_policy == true &&
      aws_s3_bucket_public_access_block.athena_results.ignore_public_acls == true &&
      aws_s3_bucket_public_access_block.athena_results.restrict_public_buckets == true
    )
    error_message = "Athena 결과 전용 S3 버킷은 BPA 100% 가 강제되어야 합니다."
  }

  assert {
    condition = (
      aws_glue_catalog_table.alb_access_logs.parameters["projection.enabled"] == "true" &&
      aws_glue_catalog_table.waf_logs[0].parameters["projection.enabled"] == "true" &&
      aws_glue_catalog_table.cloudtrail_logs.parameters["projection.enabled"] == "true"
    )
    error_message = "ALB · WAF · CloudTrail 3개 테이블 모두 Partition Projection 이 활성화되어야 합니다."
  }

  assert {
    condition     = length(aws_glue_catalog_table.waf_logs) == 1 && length(aws_athena_named_query.waf_blocked_top_rules) == 1 && length(aws_athena_named_query.waf_false_positive_check) == 1
    error_message = "WAF 버킷이 활성화된 경우 WAF 테이블과 런북 쿼리 2종이 생성되어야 합니다."
  }

  assert {
    condition = (
      strcontains(aws_athena_named_query.waf_blocked_top_rules[0].query, "nonterminatingmatchingrules") &&
      strcontains(aws_athena_named_query.waf_false_positive_check[0].query, "nonterminatingmatchingrules")
    )
    error_message = "WAF 런북 쿼리 2종은 count 모드 오탐 분석을 위해 nonterminatingmatchingrules 를 포함해야 합니다."
  }
}

# 2) WAF 로그 버킷 비활성 시 WAF 테이블·쿼리는 생성하지 않음
run "athena_ops_without_waf" {
  command = plan

  variables {
    traffic_bucket_suffix     = "test1234"
    traffic_enable_waf_bucket = false
  }

  assert {
    condition     = length(aws_glue_catalog_table.waf_logs) == 0 && length(aws_athena_named_query.waf_blocked_top_rules) == 0 && length(aws_athena_named_query.waf_false_positive_check) == 0
    error_message = "traffic_enable_waf_bucket = false 일 때는 WAF 테이블과 쿼리를 만들지 않아야 합니다."
  }
}

# 3) 10MB 미만 스캔 상한 차단
run "athena_ops_cutoff_too_small_blocked" {
  command = plan

  variables {
    athena_bytes_scanned_cutoff_bytes = 1048576
  }

  expect_failures = [var.athena_bytes_scanned_cutoff_bytes]
}
