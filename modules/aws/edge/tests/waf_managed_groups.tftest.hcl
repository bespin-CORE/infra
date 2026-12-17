# WAF 관리형 규칙 그룹 (waf.tf) — OS 명령 주입 그룹(Unix, priority 60)이 들어 있고 waf_mode 를 따르는지 확인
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

# 기본(count): Unix 그룹이 priority 60 에 있고 차단하지 않음 (override_action = count)
run "unix_group_present_count" {
  command = plan
  assert {
    condition     = length([for r in aws_wafv2_web_acl.cf[0].rule : r if r.priority == 60 && r.statement[0].managed_rule_group_statement[0].name == "AWSManagedRulesUnixRuleSet"]) == 1
    error_message = "priority 60 에 AWSManagedRulesUnixRuleSet 이 있어야 합니다."
  }
  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.cf[0].rule : r if r.priority == 60]).override_action[0].count) == 1
    error_message = "waf_mode = count 이면 Unix 그룹도 count 여야 합니다."
  }
}

# block: 다른 관리형 그룹과 같이 override_action = none (그룹 안 규칙의 block 이 그대로 적용)
run "unix_group_block" {
  command = plan
  variables {
    waf_mode            = "block"
    notice_bucket_name  = "example-notice"
    waf_logging_enabled = true
    waf_log_bucket_arn  = "arn:aws:s3:::aws-waf-logs-example"
  }
  assert {
    condition     = length(one([for r in aws_wafv2_web_acl.cf[0].rule : r if r.priority == 60]).override_action[0].none) == 1
    error_message = "waf_mode = block 이면 Unix 그룹은 override_action none(차단 적용)이어야 합니다."
  }
}
