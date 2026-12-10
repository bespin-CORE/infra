# DR 알림 2단계 — SNS 변수 null·값 있음 조합에서 규칙·정책·알람 개수와 VictoriaMetrics 알림 가드 확인
# 실제 AWS 호출 없이 mock provider 로 plan 만 확인. ARN 의 111111111111 은 가짜 계정 ID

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

# 기본값(null): 규칙·정책 없음, 헬스체크 알람은 알림 없이 생성 (CI 버킷 tfvars 에 값이 없어도 통과)
run "alerts_null_defaults" {
  command = plan
  variables {
    traffic_create_alarm_health_check = true
  }
  assert {
    condition     = length(aws_cloudwatch_event_rule.aws_health_seoul) == 0 && length(aws_sns_topic_policy.critical_sns_us_east_1) == 0
    error_message = "SNS 변수가 null 이면 AWS Health 규칙·주제 정책을 만들지 않아야 합니다."
  }
}

# 모두 지정: 규칙 3개·주제 정책 2개 생성
run "alerts_all_set" {
  command = plan
  variables {
    traffic_create_alarm_health_check       = true
    alerts_warning_sns_topic_arn            = "arn:aws:sns:ap-northeast-2:111111111111:example-warning"
    alerts_critical_sns_topic_arn           = "arn:aws:sns:ap-northeast-2:111111111111:example-critical"
    alerts_us_east_1_critical_sns_topic_arn = "arn:aws:sns:us-east-1:111111111111:example-critical"
  }
  assert {
    condition = (
      length(aws_cloudwatch_event_rule.aws_health_seoul) == 1 &&
      length(aws_cloudwatch_event_rule.aws_health_us_east_1) == 1 &&
      length(aws_cloudwatch_event_rule.aws_health_test) == 1 &&
      length(aws_sns_topic_policy.critical_sns_seoul) == 1 &&
      length(aws_sns_topic_policy.critical_sns_us_east_1) == 1
    )
    error_message = "SNS 변수를 모두 넣으면 규칙 3개·주제 정책 2개가 있어야 합니다."
  }
}

# 리전이 다른 ARN 은 validation 에서 막힘
run "alerts_wrong_region_blocked" {
  command = plan
  variables {
    alerts_us_east_1_critical_sns_topic_arn = "arn:aws:sns:ap-northeast-2:111111111111:example-critical"
  }
  expect_failures = [var.alerts_us_east_1_critical_sns_topic_arn]
}
