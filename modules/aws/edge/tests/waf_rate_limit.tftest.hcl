# WAF 요청 수 제한 (waf.tf) — IP 별·전체·로그인 3개 규칙, 전체 한도만 정적 경로를 뺌
# 실제 AWS 호출 없이 mock provider 로 plan 만 확인. VPC·CIDR 은 가짜 값
# 실행: terraform -chdir=modules/aws/edge init -backend=false && terraform -chdir=modules/aws/edge test
mock_provider "aws" {}
mock_provider "aws" {
  alias = "us_east_1"
}

variables {
  vpc_id   = "vpc-00000000000000000"
  vpc_cidr = "10.0.0.0/16"
}

# 기본값: 요청 수 제한 규칙은 IP 별(20)·전체(21)·로그인(22) 3개, 모두 count, 관리형 규칙(30~)보다 먼저
run "rate_rules_default" {
  command = plan
  assert {
    condition     = length([for r in aws_wafv2_web_acl.cf[0].rule : r if contains([20, 21, 22], r.priority)]) == 3
    error_message = "요청 수 제한 규칙은 priority 20·21·22 세 개여야 합니다."
  }
  assert {
    condition     = alltrue([for r in aws_wafv2_web_acl.cf[0].rule : length(r.action[0].count) == 1 if contains([20, 21, 22], r.priority)])
    error_message = "기본값(count)에서는 요청 수 제한 규칙이 집계만 해야 합니다."
  }
}

# 로그인 규칙: 5분 20회 기본값, block 으로 바꾸면 요청 수 제한과 같이 429 로 차단
run "rate_login_block" {
  command = plan
  variables {
    waf_rate_limit_mode = "block"
    notice_bucket_name  = "example-notice"
    waf_logging_enabled = true
    waf_log_bucket_arn  = "arn:aws:s3:::aws-waf-logs-example"
  }
  assert {
    condition     = one([for r in aws_wafv2_web_acl.cf[0].rule : r.statement[0].rate_based_statement[0].limit if r.priority == 22]) == 20
    error_message = "로그인 한도 기본값은 20 이어야 합니다."
  }
  assert {
    condition     = one([for r in aws_wafv2_web_acl.cf[0].rule : r.statement[0].rate_based_statement[0].evaluation_window_sec if r.priority == 22]) == 300
    error_message = "로그인 한도 구간 기본값은 300초여야 합니다."
  }
  assert {
    condition     = alltrue([for r in aws_wafv2_web_acl.cf[0].rule : length(r.action[0].block) == 1 if contains([20, 21, 22], r.priority)])
    error_message = "waf_rate_limit_mode = block 이면 로그인 규칙까지 차단해야 합니다."
  }
}

run "rate_login_too_low" {
  command = plan
  variables {
    waf_login_rate_limit = 5
  }
  expect_failures = [var.waf_login_rate_limit]
}

# /%6cogin·/log%69n 도 /login 으로 비교되도록 URI 디코딩을 유지.
# mock 은 AWS 요청 매칭을 실행하지 않으므로 계획에 전달되는 URI·method 변환 설정을 검증함.
run "rate_login_url_decoding" {
  command = plan
  assert {
    condition = toset(flatten([
      for r in aws_wafv2_web_acl.cf[0].rule : [
        for s in r.statement[0].rate_based_statement[0].scope_down_statement[0].and_statement[0].statement : [
          for t in s.byte_match_statement[0].text_transformation : "${t.priority}:${t.type}"
        ] if s.byte_match_statement[0].search_string == "/login" &&
        s.byte_match_statement[0].positional_constraint == "EXACTLY" &&
        length(s.byte_match_statement[0].field_to_match[0].uri_path) == 1
      ] if r.priority == 22
    ])) == toset(["0:URL_DECODE"])
    error_message = "로그인 URI 는 URL_DECODE 후 /login 과 정확히 비교해야 합니다."
  }
  assert {
    condition = toset(flatten([
      for r in aws_wafv2_web_acl.cf[0].rule : [
        for s in r.statement[0].rate_based_statement[0].scope_down_statement[0].and_statement[0].statement : [
          for t in s.byte_match_statement[0].text_transformation : "${t.priority}:${t.type}"
        ] if s.byte_match_statement[0].search_string == "POST" &&
        length(s.byte_match_statement[0].field_to_match[0].method) == 1
      ] if r.priority == 22
    ])) == toset(["0:NONE"])
    error_message = "로그인 제한은 HTTP POST 메서드를 변환 없이 비교해야 합니다."
  }
}

# 전체 한도(21)는 정적 경로와 DR 상태 경로를 제외. IP 별 한도(20)는 /notice/ 만
run "rate_total_excludes_static" {
  command = plan
  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.cf[0].rule : r.statement[0].rate_based_statement[0].scope_down_statement[0].not_statement[0].statement[0].or_statement[0].statement if r.priority == 21])) == 4
    error_message = "전체 한도는 /notice/·/resources/·/webjars/·/dr-health 네 경로를 세지 않아야 합니다."
  }
  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.cf[0].rule : r.statement[0].rate_based_statement[0].scope_down_statement[0].not_statement[0].statement[0].or_statement if r.priority == 20])) == 0
    error_message = "IP 별 한도는 정적 경로를 빼지 않고 /notice/ 만 빼야 합니다."
  }
}

run "rate_total_excludes_exact_health_probe" {
  command = plan
  assert {
    condition = length(flatten([
      for r in aws_wafv2_web_acl.cf[0].rule : [
        for s in r.statement[0].rate_based_statement[0].scope_down_statement[0].not_statement[0].statement[0].or_statement[0].statement :
        [for b in s.byte_match_statement : b if b.search_string == "/dr-health" && b.positional_constraint == "EXACTLY"]
      ] if r.priority == 21
    ])) == 1
    error_message = "DR 상태 경로는 EXACTLY 로 제외해야 합니다."
  }
}

run "rate_block_requires_notice_bucket" {
  command = plan
  variables {
    waf_rate_limit_mode = "block"
    waf_logging_enabled = true
    waf_log_bucket_arn  = "arn:aws:s3:::aws-waf-logs-example"
  }
  expect_failures = [var.waf_rate_limit_mode]
}
