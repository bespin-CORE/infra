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
# - 0.39.0: PR #7 리뷰(①~⑤ 중 ③) 반영. 최신 AWS 리소스·인스턴스 타입 규칙을 반영하기 위해 상향
#   (google 플러그인은 0.30.0 유지 — 이번 리뷰 범위 밖)
plugin "aws" {
  enabled = true
  version = "0.39.0"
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

# [태그 규칙] AWS 리소스에 필수 태그 11개 (네이밍·태그 규칙 5.1, AGENTS.md A3)
# - 무엇: 아래 11개 태그 중 하나라도 빠진 AWS 리소스가 있으면 린트 실패
# - 왜: 비용 집계(cost_center·tier·part)·소유자 추적(team·owner)·정리 대상 구분(lifecycle)·
#   DR 역할 구분(dr_role)에 쓰이므로, 태그 누락을 PR 단계에서 막기 위함
# - 11개 구성: provider default_tags 9개(project, env, cloud, dr_role, team, owner,
#   cost_center, managed_by, part) + 리소스별 2개(tier, lifecycle)
# - 주의: tflint 는 module 출력값을 평가하지 못함. default_tags 는 루트 providers.tf 에서 var.* 로,
#   tier·lifecycle 은 리소스 tags 에 var.tier·var.lifecycle_tag(또는 리터럴)로 붙여야 실제로 검사됨
rule "aws_resource_missing_tags" {
  enabled = true
  tags = [
    "project",
    "env",
    "cloud",
    "dr_role",
    "team",
    "owner",
    "cost_center",
    "managed_by",
    "tier",
    "lifecycle",
    "part",
  ]
}
