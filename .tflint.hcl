# =============================================================================
# VetCore TFLint 설정
# - make tflint / make check 에서 4개 루트마다 실행되는 정적 린트 규칙
# - terraform validate가 못 잡는 잘못된 인스턴스 타입·네이밍·태그 누락 등을 PR 전에 잡는 것이 목적
# =============================================================================

# [전역 설정]
# - call_module_type="local": 루트가 호출하는 로컬 모듈(modules/*)까지 함께 검사
#   (원격 레지스트리 모듈은 다운로드가 필요해 제외)
# - force=false: 위반이 있으면 실패 처리 → CI·커밋 전 검사가 실제로 막아 줌
config {
  call_module_type = "local"
  force            = false
}

# [terraform 기본 룰셋] recommended 프리셋: 미사용 변수·deprecated 문법 등 공통 실수 검사
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# [AWS 룰셋] 존재하지 않는 인스턴스 타입 등 AWS 리소스 값 검사
# - version 고정: 플러그인 업데이트로 규칙이 바뀌어 갑자기 CI가 깨지는 것 방지
plugin "aws" {
  enabled = true
  version = "0.35.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

# [GCP 룰셋] 머신 타입 등 Google 리소스 값 검사 (버전 고정 이유는 AWS와 동일)
plugin "google" {
  enabled = true
  version = "0.30.0"
  source  = "github.com/terraform-linters/tflint-ruleset-google"
}

# [필수 규칙] 모든 루트가 required_version을 선언해야 함 (.terraform-version과 버전 일치 유지)
rule "terraform_required_version" {
  enabled = true
}

# [필수 규칙] provider 소스·버전 제약을 명시해야 함 (의도치 않은 provider 업그레이드 방지)
rule "terraform_required_providers" {
  enabled = true
}

# [네이밍 규칙] 리소스·변수·출력 이름은 snake_case (팀 네이밍 규칙 문서와 일치)
rule "terraform_naming_convention" {
  enabled = true
  format  = "snake_case"
}

# [태그 규칙] AWS 리소스에 tier·lifecycle 태그 필수
# - 비용 집계·정리(teardown) 대상 구분에 쓰이므로 누락 시 린트 실패
rule "aws_resource_missing_tags" {
  enabled = true
  tags    = ["tier", "lifecycle"]
}
