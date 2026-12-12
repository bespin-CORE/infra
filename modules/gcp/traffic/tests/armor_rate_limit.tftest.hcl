# Cloud Armor 요청 수 제한 (armor.tf) — 기본은 preview, enforce 로 바꾸면 차단으로 바뀌는지 확인
# 실제 GCP 호출 없이 mock provider 로 plan 만 확인. 프로젝트 ID 는 가짜 값
# 실행: terraform -chdir=modules/gcp/traffic init -backend=false && terraform -chdir=modules/gcp/traffic test
mock_provider "google" {}

variables {
  gcp_project_id     = "example-project"
  san_prefixes       = ["www", "dr"]
  enable_app_backend = false
}

# 기본값: throttle 규칙 2개(로그인·전체, IP별은 꺼짐) 모두 preview, 초과 시 429
run "rate_limit_default_preview" {
  command = plan
  assert {
    condition     = length([for r in google_compute_security_policy.armor[0].rule : r if r.action == "throttle"]) == 2
    error_message = "기본 요청 수 제한 throttle 규칙은 로그인·전체 2개여야 합니다 (IP별은 기본 꺼짐)."
  }
  assert {
    condition     = toset([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "throttle"]) == toset([1500, 1600])
    error_message = "기본 모드는 로그인·전체 제한을 유지하고 IP 별 제한을 만들지 않아야 합니다."
  }
  assert {
    condition     = alltrue([for r in google_compute_security_policy.armor[0].rule : r.preview if r.action == "throttle"])
    error_message = "armor_rate_limit_mode 기본값(preview)에서는 요청 수 제한이 preview 여야 합니다."
  }
  assert {
    condition     = alltrue([for r in google_compute_security_policy.armor[0].rule : r.rate_limit_options[0].exceed_action == "deny(429)" if r.action == "throttle"])
    error_message = "요청 수 제한 초과 응답은 429 여야 대기 페이지로 바뀝니다."
  }
}

# enforce: 요청 수 제한만 차단으로 바뀌고 WAF 규칙(armor_mode)은 preview 그대로
run "rate_limit_enforce_only" {
  command = plan
  variables {
    armor_rate_limit_mode = "enforce"
  }
  assert {
    condition     = alltrue([for r in google_compute_security_policy.armor[0].rule : !r.preview if r.action == "throttle"])
    error_message = "armor_rate_limit_mode = enforce 면 요청 수 제한은 preview 가 아니어야 합니다."
  }
  assert {
    condition     = alltrue([for r in google_compute_security_policy.armor[0].rule : r.preview if r.action == "deny(403)"])
    error_message = "요청 수 제한만 enforce 해도 WAF 규칙은 armor_mode(preview) 그대로여야 합니다."
  }
}

# 부하 테스트 예외: 기본(빈 목록)이면 allow 규칙 없음
run "exempt_default_none" {
  command = plan
  assert {
    condition     = length([for r in google_compute_security_policy.armor[0].rule : r if r.priority == 800]) == 0
    error_message = "armor_exempt_cidrs 가 비어 있으면 예외 규칙이 없어야 합니다."
  }
}

# 예외 CIDR 을 주면 priority 800 allow 규칙이 요청 수 제한(900)보다 먼저 생김
run "exempt_cidrs_allow_first" {
  command = plan
  variables {
    armor_exempt_cidrs = ["192.0.2.10/32"]
  }
  assert {
    condition     = length([for r in google_compute_security_policy.armor[0].rule : r if r.priority == 800 && r.action == "allow"]) == 1
    error_message = "예외 CIDR 이 있으면 priority 800 allow 규칙이 하나 있어야 합니다."
  }
}

# IPv4 CIDR 이 아니면 막힘
run "exempt_cidrs_invalid" {
  command = plan
  variables {
    armor_exempt_cidrs = ["not-an-ip"]
  }
  expect_failures = [var.armor_exempt_cidrs]
}

# throttle 규칙은 WAF 규칙(1000~1400)보다 뒤여야 함: 한도 안의 요청은 throttle 의 allow 에서 평가가 끝나 WAF 규칙을 건너뛰기 때문
run "throttle_after_waf" {
  command = plan
  assert {
    condition     = min([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "throttle"]...) > max([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "deny(403)"]...)
    error_message = "요청 수 제한(throttle) 규칙은 WAF 규칙보다 priority 숫자가 커야 합니다 (뒤에 평가)."
  }
}

# 전체 한도(ALL)는 정적 경로를 세지 않고, 로그인 규칙은 POST /login 만 맞음
run "throttle_match_expressions" {
  command = plan
  assert {
    condition     = strcontains(one([for r in google_compute_security_policy.armor[0].rule : r.match[0].expr[0].expression if r.priority == 1600]), "/resources/") && strcontains(one([for r in google_compute_security_policy.armor[0].rule : r.match[0].expr[0].expression if r.priority == 1600]), "/webjars/")
    error_message = "전체 한도 규칙은 /resources/·/webjars/ 를 제외하는 식이어야 합니다."
  }
  assert {
    condition     = strcontains(one([for r in google_compute_security_policy.armor[0].rule : r.match[0].expr[0].expression if r.priority == 1500]), "'/login'")
    error_message = "로그인 규칙은 /login 경로에만 맞아야 합니다."
  }
  assert {
    condition     = one([for r in google_compute_security_policy.armor[0].rule : r.rate_limit_options[0].rate_limit_threshold[0].interval_sec if r.priority == 1500]) == 300
    error_message = "로그인 한도 구간 기본값은 300초여야 합니다."
  }
}

# sqli 규칙에만 _csrf 제외가 붙음 (다른 WAF 규칙은 제외 없음)
run "sqli_csrf_exclusion" {
  command = plan
  assert {
    condition     = length(one([for r in google_compute_security_policy.armor[0].rule : r.preconfigured_waf_config if r.priority == 1000])[0].exclusion) == 1
    error_message = "sqli 규칙에는 _csrf 제외가 1개 있어야 합니다."
  }
  assert {
    condition     = alltrue([for r in google_compute_security_policy.armor[0].rule : length(r.preconfigured_waf_config) == 0 if contains([1100, 1200, 1300, 1400], r.priority)])
    error_message = "sqli 이외의 WAF 규칙에는 제외가 없어야 합니다."
  }
}

# IP 별 모드에서는 전체 규칙을 제거해야 동적 요청이 IP 별 규칙까지 도달함.
run "per_ip_opt_in" {
  command = plan
  variables {
    armor_per_ip_limit_enabled = true
  }
  assert {
    condition     = toset([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "throttle"]) == toset([1500, 1610])
    error_message = "IP 별 모드는 로그인·IP 별 제한만 만들고 앞선 전체 제한을 제거해야 합니다."
  }
  assert {
    condition     = one([for r in google_compute_security_policy.armor[0].rule : r.rate_limit_options[0].enforce_on_key if r.priority == 1610]) == "IP"
    error_message = "priority 1610 은 IP 별 규칙이어야 합니다."
  }
  assert {
    condition     = one([for r in google_compute_security_policy.armor[0].rule : r.match[0].config[0].src_ip_ranges if r.priority == 1610]) == toset(["*"])
    error_message = "IP 별 제한은 동적 요청을 포함한 모든 출발지에 적용되어야 합니다."
  }
}

run "per_ip_enforce" {
  command = plan
  variables {
    armor_per_ip_limit_enabled = true
    armor_rate_limit_mode      = "enforce"
    armor_rate_limit_per_ip    = 123
    armor_mode                 = "enforce"
  }
  assert {
    condition = alltrue([
      for r in google_compute_security_policy.armor[0].rule : !r.preview
      if r.action == "throttle" || r.action == "deny(403)"
    ])
    error_message = "IP 별 enforce 모드에서도 WAF·로그인·IP 별 제한이 차단 모드여야 합니다."
  }
  assert {
    condition     = toset([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "throttle"]) == toset([1500, 1610])
    error_message = "enforce 에서도 전체 제한이 IP 별 제한을 가로막으면 안 됩니다."
  }
  assert {
    condition     = one([for r in google_compute_security_policy.armor[0].rule : r.rate_limit_options[0].rate_limit_threshold[0].count if r.priority == 1610]) == 123
    error_message = "IP 별 모드는 지정한 IP 별 한도를 사용해야 합니다."
  }
  assert {
    condition     = min([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "throttle"]...) > max([for r in google_compute_security_policy.armor[0].rule : r.priority if r.action == "deny(403)"]...)
    error_message = "IP 별 모드에서도 WAF 규칙이 throttle 보다 먼저 평가되어야 합니다."
  }
}
