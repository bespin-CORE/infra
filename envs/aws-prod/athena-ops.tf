# =============================================================================
# envs/aws-prod/athena-ops.tf — Amazon Athena 운영 로그 분석 체계
#
# 이미 S3 에 적재 중인 3대 운영 로그를 별도 로그 서버(Loki/ELK) 구축 없이
# 표준 SQL 로 사후 분석·보안 오탐 점검·인프라 변경 감사에 활용하기 위한 구성입니다.
#   1) ALB 액세스 로그   : module.traffic.logs_bucket_name / alb/
#   2) CloudFront WAF   : module.traffic.waf_logs_bucket_name / AWSLogs/.../WAFLogs/cloudfront/
#   3) CloudTrail 감사  : module.traffic.logs_bucket_name / cloudtrail/
#
# [설계 원칙]
# - 비용 안전장치: Workgroup 에 쿼리당 1GB 스캔 상한선(bytes_scanned_cutoff_per_query) 강제
# - 파티션 자동화: 3개 테이블 모두 Partition Projection 적용 (수동 MSCK REPAIR 불필요)
# - 충돌 방지    : 쿼리 결과 CSV 는 기존 로그 버킷과 분리된 전용 S3 버킷에 저장(14일 자동 만료)
# - tfvars 무변경: 추가 필수 변수 없이 기본값만으로 팀 prod plan/apply 통과
# =============================================================================

locals {
  athena_name_prefix = "${var.project}-${var.cloud}-${var.env}-sec-cmn"

  # 결과 전용 S3 버킷 이름 (접미사가 비어 있으면 계정 ID 를 붙여 전역 유일성 보장)
  athena_results_bucket_suffix = var.traffic_bucket_suffix != "" ? var.traffic_bucket_suffix : data.aws_caller_identity.current.account_id
  athena_results_bucket_name   = "${local.athena_name_prefix}-s3-athena-${local.athena_results_bucket_suffix}"

  athena_workgroup_name = "${local.athena_name_prefix}-athena-ops"

  # Glue Database 이름은 소문자·숫자·언더스코어만 허용 (하이픈 금지)
  athena_glue_db_name = "${replace("${var.project}_${var.cloud}_${var.env}", "-", "_")}_ops_logs"

  # 리소스별 필수 태그 (provider default_tags 9개 + tier·lifecycle = 11대 공통 태그)
  athena_tags = {
    tier      = "cmn"
    lifecycle = var.lifecycle_tag
  }

  # 3대 원본 로그 S3 루트 경로 (Partition Projection 기준)
  athena_alb_log_root        = "s3://${module.traffic.logs_bucket_name}/alb/AWSLogs/${data.aws_caller_identity.current.account_id}/elasticloadbalancing/${var.aws_region}"
  athena_cloudtrail_log_root = "s3://${module.traffic.logs_bucket_name}/cloudtrail/AWSLogs/${data.aws_caller_identity.current.account_id}/CloudTrail"
  athena_waf_log_root        = var.traffic_enable_waf_bucket ? "s3://${module.traffic.waf_logs_bucket_name}/AWSLogs/${data.aws_caller_identity.current.account_id}/WAFLogs/cloudfront/${module.naming.names.waf_web_acl}" : ""
}

# -----------------------------------------------------------------------------
# 1. Athena 쿼리 결과 전용 S3 버킷 (원본 로그 버킷과 Lifecycle 충돌 방지)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "athena_results" {
  bucket        = local.athena_results_bucket_name
  force_destroy = var.athena_results_force_destroy

  tags = merge(local.athena_tags, {
    Name = local.athena_results_bucket_name
  })
}

# 모든 S3 버킷 BPA 100% 강제 (project.md A8)
resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 기본 암호화(SSE-S3, AES256, 추가 KMS 비용 없음)
resource "aws_s3_bucket_server_side_encryption_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 쿼리 결과 CSV 는 일회성 분석 산출물이므로 14일 후 자동 삭제하여 스토리지 누적 방지
resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    id     = "expire-athena-query-results-14d"
    status = "Enabled"

    filter {
      prefix = ""
    }

    expiration {
      days = 14
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# TLS(HTTPS) 외 평문 HTTP 접근 전면 차단
data "aws_iam_policy_document" "athena_results_tls_only" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      aws_s3_bucket.athena_results.arn,
      "${aws_s3_bucket.athena_results.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id
  policy = data.aws_iam_policy_document.athena_results_tls_only.json
}

# -----------------------------------------------------------------------------
# 2. 운영 전용 Athena Workgroup (쿼리당 스캔 상한 1GB 강제)
# -----------------------------------------------------------------------------
resource "aws_athena_workgroup" "ops" {
  name          = local.athena_workgroup_name
  description   = "VetCore 운영 로그 사후 분석 전용 Workgroup (쿼리당 1GB 스캔 상한 강제)"
  force_destroy = var.athena_results_force_destroy

  configuration {
    # 사용자가 콘솔에서 결과 경로·스캔 제한을 임의로 해제하지 못하도록 강제
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true
    bytes_scanned_cutoff_per_query     = var.athena_bytes_scanned_cutoff_bytes

    engine_version {
      selected_engine_version = "Athena engine version 3"
    }

    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.bucket}/results/"

      encryption_configuration {
        encryption_option = "SSE_S3"
      }
    }
  }

  tags = merge(local.athena_tags, {
    Name = local.athena_workgroup_name
  })
}

# -----------------------------------------------------------------------------
# 3. Glue Data Catalog Database
# -----------------------------------------------------------------------------
resource "aws_glue_catalog_database" "ops_logs" {
  name        = local.athena_glue_db_name
  description = "VetCore 운영 로그(ALB · CloudFront WAF · CloudTrail) Partition Projection 카탈로그"

  tags = merge(local.athena_tags, {
    Name = local.athena_glue_db_name
  })
}

# -----------------------------------------------------------------------------
# 4. Glue Table 1 — ALB 액세스 로그 (Partition Projection: day = yyyy/MM/dd)
# -----------------------------------------------------------------------------
resource "aws_glue_catalog_table" "alb_access_logs" {
  name          = "alb_access_logs"
  database_name = aws_glue_catalog_database.ops_logs.name
  description   = "VetCore ALB 액세스 로그 (날짜 파티션 자동 투영)"
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "EXTERNAL"                     = "TRUE"
    "projection.enabled"           = "true"
    "projection.day.type"          = "date"
    "projection.day.range"         = "2026/01/01,NOW"
    "projection.day.format"        = "yyyy/MM/dd"
    "projection.day.interval"      = "1"
    "projection.day.interval.unit" = "DAYS"
    "storage.location.template"    = "${local.athena_alb_log_root}/$${day}"
  }

  partition_keys {
    name = "day"
    type = "string"
  }

  storage_descriptor {
    location      = "${local.athena_alb_log_root}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      name                  = "alb-regex-serde"
      serialization_library = "org.apache.hadoop.hive.serde2.RegexSerDe"
      parameters = {
        "serialization.format" = "1"
        "input.regex"          = "([^ ]*) ([^ ]*) ([^ ]*) ([^ ]*):([0-9]*) ([^ ]*)[:-]([0-9]*) ([-.0-9]*) ([-.0-9]*) ([-.0-9]*) (|[-0-9]*) (-|[-0-9]*) ([-0-9]*) ([-0-9]*) \"([^ ]*) (.*) (- |[^ ]*)\" \"([^\"]*)\" ([A-Z0-9-_]+) ([A-Za-z0-9.-]*) ([^ ]*) \"([^\"]*)\" \"([^\"]*)\" \"([^\"]*)\" ([-.0-9]*) ([^ ]*) \"([^\"]*)\" \"([^\"]*)\" \"([^ ]*)\" \"([^\\s]+?)\" \"([^\\s]+)\" \"([^ ]*)\" \"([^ ]*)\" ?([^ ]*)?( .*)?"
      }
    }

    columns {
      name = "type"
      type = "string"
    }
    columns {
      name = "time"
      type = "string"
    }
    columns {
      name = "elb"
      type = "string"
    }
    columns {
      name = "client_ip"
      type = "string"
    }
    columns {
      name = "client_port"
      type = "int"
    }
    columns {
      name = "target_ip"
      type = "string"
    }
    columns {
      name = "target_port"
      type = "int"
    }
    columns {
      name = "request_processing_time"
      type = "double"
    }
    columns {
      name = "target_processing_time"
      type = "double"
    }
    columns {
      name = "response_processing_time"
      type = "double"
    }
    columns {
      name = "elb_status_code"
      type = "int"
    }
    columns {
      name = "target_status_code"
      type = "string"
    }
    columns {
      name = "received_bytes"
      type = "bigint"
    }
    columns {
      name = "sent_bytes"
      type = "bigint"
    }
    columns {
      name = "request_verb"
      type = "string"
    }
    columns {
      name = "request_url"
      type = "string"
    }
    columns {
      name = "request_proto"
      type = "string"
    }
    columns {
      name = "user_agent"
      type = "string"
    }
    columns {
      name = "ssl_cipher"
      type = "string"
    }
    columns {
      name = "ssl_protocol"
      type = "string"
    }
    columns {
      name = "target_group_arn"
      type = "string"
    }
    columns {
      name = "trace_id"
      type = "string"
    }
    columns {
      name = "domain_name"
      type = "string"
    }
    columns {
      name = "chosen_cert_arn"
      type = "string"
    }
    columns {
      name = "matched_rule_priority"
      type = "string"
    }
    columns {
      name = "request_creation_time"
      type = "string"
    }
    columns {
      name = "actions_executed"
      type = "string"
    }
    columns {
      name = "redirect_url"
      type = "string"
    }
    columns {
      name = "lambda_error_reason"
      type = "string"
    }
    columns {
      name = "target_port_list"
      type = "string"
    }
    columns {
      name = "target_status_code_list"
      type = "string"
    }
    columns {
      name = "classification"
      type = "string"
    }
    columns {
      name = "classification_reason"
      type = "string"
    }
    columns {
      name = "conn_trace_id"
      type = "string"
    }
  }
}

# -----------------------------------------------------------------------------
# 5. Glue Table 2 — CloudFront WAF 로그 (traffic_enable_waf_bucket = true 일 때 생성)
# -----------------------------------------------------------------------------
resource "aws_glue_catalog_table" "waf_logs" {
  count = var.traffic_enable_waf_bucket ? 1 : 0

  name          = "waf_logs"
  database_name = aws_glue_catalog_database.ops_logs.name
  description   = "VetCore CloudFront WAF 로그 (날짜 파티션 자동 투영)"
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "EXTERNAL"                     = "TRUE"
    "projection.enabled"           = "true"
    "projection.day.type"          = "date"
    "projection.day.range"         = "2026/01/01,NOW"
    "projection.day.format"        = "yyyy/MM/dd"
    "projection.day.interval"      = "1"
    "projection.day.interval.unit" = "DAYS"
    "storage.location.template"    = "${local.athena_waf_log_root}/$${day}"
  }

  partition_keys {
    name = "day"
    type = "string"
  }

  storage_descriptor {
    location      = "${local.athena_waf_log_root}/"
    input_format  = "org.apache.hadoop.mapred.TextInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      name                  = "waf-json-serde"
      serialization_library = "org.openx.data.jsonserde.JsonSerDe"
      parameters = {
        "ignore.malformed.json" = "true"
      }
    }

    columns {
      name = "timestamp"
      type = "bigint"
    }
    columns {
      name = "formatversion"
      type = "int"
    }
    columns {
      name = "webaclid"
      type = "string"
    }
    columns {
      name = "terminatingruleid"
      type = "string"
    }
    columns {
      name = "terminatingruletype"
      type = "string"
    }
    columns {
      name = "action"
      type = "string"
    }
    columns {
      name = "terminatingrulematchdetails"
      type = "array<struct<conditiontype:string,location:string,matcheddata:array<string>>>"
    }
    columns {
      name = "httpsourcename"
      type = "string"
    }
    columns {
      name = "httpsourceid"
      type = "string"
    }
    columns {
      name = "rulegrouplist"
      type = "array<struct<rulegroupid:string,terminatingrule:struct<ruleid:string,action:string>,nonterminatingmatchingrules:array<struct<ruleid:string,action:string>>,excludedrules:string>>"
    }
    columns {
      name = "ratebasedrulelist"
      type = "array<struct<ratebasedruleid:string,limitkey:string,maxrateallowed:int>>"
    }
    columns {
      name = "nonterminatingmatchingrules"
      type = "array<struct<ruleid:string,action:string>>"
    }
    columns {
      name = "httprequest"
      type = "struct<clientip:string,country:string,headers:array<struct<name:string,value:string>>,uri:string,args:string,httpversion:string,httpmethod:string,requestid:string>"
    }
  }
}

# -----------------------------------------------------------------------------
# 6. Glue Table 3 — CloudTrail 감사 로그 (서울 + us-east-1 멀티 리전 파티션 투영)
# -----------------------------------------------------------------------------
resource "aws_glue_catalog_table" "cloudtrail_logs" {
  name          = "cloudtrail_logs"
  database_name = aws_glue_catalog_database.ops_logs.name
  description   = "VetCore CloudTrail 관리 이벤트 감사 로그 (리전·날짜 파티션 자동 투영)"
  table_type    = "EXTERNAL_TABLE"

  parameters = {
    "EXTERNAL"                     = "TRUE"
    "classification"               = "cloudtrail"
    "projection.enabled"           = "true"
    "projection.region.type"       = "enum"
    "projection.region.values"     = "ap-northeast-2,us-east-1"
    "projection.day.type"          = "date"
    "projection.day.range"         = "2026/01/01,NOW"
    "projection.day.format"        = "yyyy/MM/dd"
    "projection.day.interval"      = "1"
    "projection.day.interval.unit" = "DAYS"
    "storage.location.template"    = "${local.athena_cloudtrail_log_root}/$${region}/$${day}"
  }

  partition_keys {
    name = "region"
    type = "string"
  }

  partition_keys {
    name = "day"
    type = "string"
  }

  storage_descriptor {
    location      = "${local.athena_cloudtrail_log_root}/"
    input_format  = "com.amazon.emr.cloudtrail.CloudTrailInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat"

    ser_de_info {
      name                  = "cloudtrail-json-serde"
      serialization_library = "org.apache.hive.hcatalog.data.JsonSerDe"
      parameters = {
        "serialization.format" = "1"
      }
    }

    columns {
      name = "eventversion"
      type = "string"
    }
    columns {
      name = "useridentity"
      type = "struct<type:string,principalid:string,arn:string,accountid:string,invokedby:string,accesskeyid:string,username:string,sessioncontext:struct<attributes:struct<mfaauthenticated:string,creationdate:string>,sessionissuer:struct<type:string,principalid:string,arn:string,accountid:string,username:string>>>"
    }
    columns {
      name = "eventtime"
      type = "string"
    }
    columns {
      name = "eventsource"
      type = "string"
    }
    columns {
      name = "eventname"
      type = "string"
    }
    columns {
      name = "awsregion"
      type = "string"
    }
    columns {
      name = "sourceipaddress"
      type = "string"
    }
    columns {
      name = "useragent"
      type = "string"
    }
    columns {
      name = "errorcode"
      type = "string"
    }
    columns {
      name = "errormessage"
      type = "string"
    }
    columns {
      name = "requestparameters"
      type = "string"
    }
    columns {
      name = "responseelements"
      type = "string"
    }
    columns {
      name = "requestid"
      type = "string"
    }
    columns {
      name = "eventid"
      type = "string"
    }
    columns {
      name = "readonly"
      type = "string"
    }
    columns {
      name = "eventtype"
      type = "string"
    }
  }
}

# -----------------------------------------------------------------------------
# 7. 운영 런북용 Named Queries (콘솔에서 날짜만 바꿔 즉시 실행)
# -----------------------------------------------------------------------------

# [런북 1] ALB 5xx 발생 상위 URI · 타깃 IP 집계
resource "aws_athena_named_query" "alb_5xx_top_uri" {
  name        = "01-alb-5xx-top-uri"
  description = "[SRE] 특정 날짜 ALB 5xx 오류 발생 상위 URI 및 타깃 파드 IP 집계"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    SELECT
      elb_status_code,
      target_status_code,
      request_verb,
      split_part(request_url, '?', 1) AS uri_path,
      target_ip,
      COUNT(*) AS error_count,
      ROUND(AVG(target_processing_time), 3) AS avg_target_sec
    FROM alb_access_logs
    WHERE day = date_format(current_date, '%Y/%m/%d')
      AND elb_status_code >= 500
    GROUP BY 1, 2, 3, 4, 5
    ORDER BY error_count DESC
    LIMIT 30;
  SQL
}

# [런북 2] ALB 느린 API 응답 시간(P95 / P99) 분석
resource "aws_athena_named_query" "alb_slow_api_p95" {
  name        = "02-alb-slow-api-p95"
  description = "[SRE] 특정 날짜 target_processing_time 기준 느린 API(P95/P99) 집계"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    SELECT
      request_verb,
      split_part(request_url, '?', 1) AS uri_path,
      COUNT(*) AS req_count,
      ROUND(AVG(target_processing_time), 3) AS avg_sec,
      ROUND(approx_percentile(target_processing_time, 0.95), 3) AS p95_sec,
      ROUND(approx_percentile(target_processing_time, 0.99), 3) AS p99_sec,
      ROUND(MAX(target_processing_time), 3) AS max_sec
    FROM alb_access_logs
    WHERE day = date_format(current_date, '%Y/%m/%d')
      AND target_processing_time >= 0
    GROUP BY 1, 2
    ORDER BY p95_sec DESC
    LIMIT 30;
  SQL
}

# [런북 3] WAF 룰별 차단·Count 매칭 Top 30 · 공격 IP/국가
# - edge_waf_mode = "count" 기본 모드에서는 최상위 action 이 ALLOW 로 기록되고
#   실제 매칭 룰이 nonterminatingmatchingrules / rulegrouplist[].nonterminatingmatchingrules 에 남으므로 함께 집계
resource "aws_athena_named_query" "waf_blocked_top_rules" {
  count = var.traffic_enable_waf_bucket ? 1 : 0

  name        = "03-waf-blocked-top-rules"
  description = "[SecOps] 특정 날짜 CloudFront WAF 차단(BLOCK) 및 Count 매칭 룰별 건수·공격 IP·국가 상위 집계"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    WITH matched AS (
      SELECT
        action AS match_action,
        terminatingruleid AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip
      FROM waf_logs
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND action = 'BLOCK'

      UNION ALL

      SELECT
        nt_rule.action AS match_action,
        nt_rule.ruleid AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip
      FROM waf_logs
      CROSS JOIN UNNEST(nonterminatingmatchingrules) AS t(nt_rule)
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND nt_rule.action = 'COUNT'

      UNION ALL

      SELECT
        rg_nt_rule.action AS match_action,
        concat(rule_group.rulegroupid, ':', rg_nt_rule.ruleid) AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip
      FROM waf_logs
      CROSS JOIN UNNEST(rulegrouplist) AS rg(rule_group)
      CROSS JOIN UNNEST(rule_group.nonterminatingmatchingrules) AS rgn(rg_nt_rule)
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND rg_nt_rule.action = 'COUNT'
    )
    SELECT
      match_action,
      matched_rule_id,
      country,
      client_ip,
      COUNT(*) AS hit_count
    FROM matched
    GROUP BY 1, 2, 3, 4
    ORDER BY hit_count DESC
    LIMIT 30;
  SQL
}

# [런북 4] WAF 오탐 의심 요청 상세 조회 (BLOCK 및 non-terminating COUNT 원문 확인)
resource "aws_athena_named_query" "waf_false_positive_check" {
  count = var.traffic_enable_waf_bucket ? 1 : 0

  name        = "04-waf-false-positive-check"
  description = "[SecOps] 정상 사용자 오탐 여부 확인용 WAF BLOCK 및 Count 매칭 상세 요청 조회"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    WITH matched AS (
      SELECT
        timestamp,
        action AS match_action,
        terminatingruleid AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip,
        httprequest.httpmethod AS method,
        httprequest.uri AS uri,
        httprequest.args AS query_args
      FROM waf_logs
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND action = 'BLOCK'

      UNION ALL

      SELECT
        timestamp,
        nt_rule.action AS match_action,
        nt_rule.ruleid AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip,
        httprequest.httpmethod AS method,
        httprequest.uri AS uri,
        httprequest.args AS query_args
      FROM waf_logs
      CROSS JOIN UNNEST(nonterminatingmatchingrules) AS t(nt_rule)
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND nt_rule.action = 'COUNT'

      UNION ALL

      SELECT
        timestamp,
        rg_nt_rule.action AS match_action,
        concat(rule_group.rulegroupid, ':', rg_nt_rule.ruleid) AS matched_rule_id,
        httprequest.country AS country,
        httprequest.clientip AS client_ip,
        httprequest.httpmethod AS method,
        httprequest.uri AS uri,
        httprequest.args AS query_args
      FROM waf_logs
      CROSS JOIN UNNEST(rulegrouplist) AS rg(rule_group)
      CROSS JOIN UNNEST(rule_group.nonterminatingmatchingrules) AS rgn(rg_nt_rule)
      WHERE day = date_format(current_date, '%Y/%m/%d')
        AND rg_nt_rule.action = 'COUNT'
    )
    SELECT
      from_unixtime(timestamp / 1000) AS event_utc,
      match_action,
      matched_rule_id,
      country,
      client_ip,
      method,
      uri,
      query_args
    FROM matched
    ORDER BY timestamp DESC
    LIMIT 50;
  SQL
}

# [런북 5] CloudTrail 최근 주요 인프라 변경 이력 (RDS · Route53 · EC2/SG · EKS)
resource "aws_athena_named_query" "cloudtrail_infra_changes" {
  name        = "05-cloudtrail-infra-changes"
  description = "[Audit] 장애 직전 주요 인프라(RDS·Route53·EC2/SG·EKS) 변경 API 호출 이력"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    SELECT
      eventtime,
      awsregion,
      eventsource,
      eventname,
      useridentity.arn AS actor_arn,
      sourceipaddress,
      errorcode
    FROM cloudtrail_logs
    WHERE region IN ('ap-northeast-2', 'us-east-1')
      AND day = date_format(current_date, '%Y/%m/%d')
      AND readonly = 'false'
      AND eventsource IN (
        'rds.amazonaws.com',
        'route53.amazonaws.com',
        'ec2.amazonaws.com',
        'eks.amazonaws.com',
        'wafv2.amazonaws.com'
      )
    ORDER BY eventtime DESC
    LIMIT 50;
  SQL
}

# [런북 6] CloudTrail AccessDenied / UnauthorizedOperation 실패 API 감사
resource "aws_athena_named_query" "cloudtrail_access_denied" {
  name        = "06-cloudtrail-access-denied"
  description = "[Audit] 권한 거부(AccessDenied/UnauthorizedOperation) 실패 API 감사"
  workgroup   = aws_athena_workgroup.ops.id
  database    = aws_glue_catalog_database.ops_logs.name

  query = <<-SQL
    SELECT
      eventtime,
      awsregion,
      eventsource,
      eventname,
      errorcode,
      useridentity.arn AS actor_arn,
      sourceipaddress,
      errormessage
    FROM cloudtrail_logs
    WHERE region IN ('ap-northeast-2', 'us-east-1')
      AND day = date_format(current_date, '%Y/%m/%d')
      AND errorcode IN ('AccessDenied', 'AccessDeniedException', 'Client.UnauthorizedOperation', 'UnauthorizedOperation')
    ORDER BY eventtime DESC
    LIMIT 50;
  SQL
}
