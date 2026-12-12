# WAF 부하 테스트(k6) 출발지 예외 (waf.tf) — 기본은 없음, CIDR 을 주면 priority 5 allow 규칙 + IP 세트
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

# 기본값: 예외 IP 세트·규칙 없음
run "exempt_default_none" {
  command = plan
  assert {
    condition     = length(aws_wafv2_ip_set.exempt) == 0
    error_message = "waf_exempt_cidrs 가 비어 있으면 IP 세트가 없어야 합니다."
  }
  assert {
    condition     = length([for r in aws_wafv2_web_acl.cf[0].rule : r if r.priority == 5]) == 0
    error_message = "waf_exempt_cidrs 가 비어 있으면 예외 규칙이 없어야 합니다."
  }
}

# CIDR 을 주면 IP 세트와 priority 5 allow 규칙이 요청 수 제한(20)보다 먼저 생김
run "exempt_cidrs_allow_first" {
  command = plan
  variables {
    waf_exempt_cidrs = ["192.0.2.10/32"]
  }
  assert {
    condition     = length(aws_wafv2_ip_set.exempt) == 1
    error_message = "예외 CIDR 이 있으면 IP 세트가 하나 있어야 합니다."
  }
  assert {
    condition     = aws_wafv2_ip_set.exempt[0].tags["tier"] == var.tier && aws_wafv2_ip_set.exempt[0].tags["lifecycle"] == var.lifecycle_tag
    error_message = "예외 IP 세트에 tier·lifecycle 태그가 있어야 합니다."
  }
  assert {
    condition     = length([for r in aws_wafv2_web_acl.cf[0].rule : r if r.priority == 5 && length(r.action[0].allow) == 1]) == 1
    error_message = "예외 CIDR 이 있으면 priority 5 allow 규칙이 하나 있어야 합니다."
  }
}

# IPv4 CIDR 이 아니면 막힘
run "exempt_cidrs_invalid" {
  command = plan
  variables {
    waf_exempt_cidrs = ["not-an-ip"]
  }
  expect_failures = [var.waf_exempt_cidrs]
}
