# #77 알람용 헬스체크 on/off validation — 노드 상태 × 알람 상태 4가지 조합
# 실제 AWS 호출 없이 mock provider 로 plan 만 확인 (terraform -chdir=envs/aws-prod test)

# IAM 정책 문서는 mock 기본값(임의 문자열)이 JSON 이 아니라 역할 생성 검증에서 막히므로 빈 정책으로 고정
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_kms_alias" {
    defaults = { target_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/00000000-0000-0000-0000-000000000000", arn = "arn:aws:kms:ap-northeast-2:111111111111:alias/aws/rds" }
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
# random 은 실제 provider 사용 (mock 이 ephemeral random_password 를 지원하지 않음, 로컬 계산이라 자격 증명 불필요)

variables {
  traffic_create_alarm_health_check = true
}

run "nodes_off_alarm_on_blocked" {
  command = plan
  variables {
    eks_ng_system_enabled              = false
    traffic_alarm_health_check_enabled = true
  }
  expect_failures = [var.traffic_alarm_health_check_enabled]
}

run "nodes_on_alarm_on_ok" {
  command = plan
  variables {
    eks_ng_system_enabled              = true
    traffic_alarm_health_check_enabled = true
  }
}

run "nodes_off_alarm_off_ok_teardown" {
  command = plan
  variables {
    eks_ng_system_enabled              = false
    traffic_alarm_health_check_enabled = false
  }
}

run "nodes_on_alarm_off_ok_bringup_step2" {
  command = plan
  variables {
    eks_ng_system_enabled              = true
    traffic_alarm_health_check_enabled = false
  }
}
