# `modules/gcp/traffic`

- **담당:** 네트워크(①) / 연동: EKS·GKE(③)
- **적용 단계:**
  - **Phase 1 (`enable_app_backend = false`)**: 전역 고정 IP, 정적 공지 버킷·Backend Bucket, Certificate Manager DNS 인증·SSL 인증서, HTTP→HTTPS 리다이렉트 + HTTPS LB(기본 경로 = 공지 페이지)
  - **Phase 2 (`enable_app_backend = true`, GKE `vetcore-web` NEG 생성 후)**: 헬스체크(`/healthz`) + WEB NEG 백엔드 서비스(`GENERATED_COOKIE` 1800초) 생성. `dr.<domain>` 만 GKE WEB 백엔드로 보내는 host_rule 추가 (apex·www 는 공지 페이지 유지 → DR 런북 전환 전 스모크 테스트용)
  - **DR 전환 시 (`serve_app = true`)**: HTTPS LB 기본 경로를 공지 버킷 → GKE WEB NEG 백엔드 서비스로 전환
  - **앱 5xx → 공지 페이지 (Phase 2)**: URL map 의 `default_custom_error_response_policy` 로 백엔드가 5xx 를 내면 그 요청만 공지 페이지(응답 코드 503)를 보여 줌. apex·www·`dr.<domain>` 모두 적용. 4xx·429 는 그대로. 원래 응답 코드는 LB 로그에서 확인

## ① 파트(Route 53)와 값 전달

Phase 1 `apply` 직후 아래 두 출력을 확인해 Route 53(`envs/aws-prod`)에 등록합니다.

1. **`traffic_cert_dns_auth_records`**: Certificate Manager DNS 소유권 검증용 CNAME 레코드 (도메인당 1건)
   - Route 53에 등록되어야 인증서 상태가 `ACTIVE`로 전환됩니다.
2. **`traffic_lb_ip_address`**: GCP 외부 HTTPS LB 고정 IP
   - Route 53 Failover **Secondary** 레코드 대상으로 등록합니다.

## 주의사항

- `enable_app_backend = true`는 GKE 클러스터에 `gitops/overlays/gcp-prod`(`vetcore-web` Service)가 배포되어 독립형 NEG(`vetcore-gcp-prod-pri-app-neg-web`)가 만들어진 뒤 켜야 `data.google_compute_network_endpoint_group.web` 조회가 실패하지 않습니다.
- `serve_app = true`는 `enable_app_backend = true`일 때만 허용됩니다.
- `enable_app_backend = true`면 `san_prefixes`에 `dr`이 있어야 합니다(precondition). `envs/gcp-prod` 기본값은 `["dr", "www"]` → 인증서 apex·dr·www, DNS 인증 CNAME 3건.
- 인증서 도메인 목록(`managed.domains`)은 바꾸면 인증서가 교체됩니다. SAN 추가·삭제는 첫 apply 전에 정하는 것이 좋습니다.
- 백엔드 헬스체크는 `/healthz`(nginx 응답)입니다. `/dr-health`(WAS → DB 쓰기 가능 여부)는 Route 53 failover 판단용이라 LB 헬스체크에는 쓰지 않습니다. 승격 전 Cloud SQL 은 read-only 라 모든 엔드포인트가 unhealthy 가 되어 dr. 스모크 테스트가 불가능하고, DB 공통 의존을 걸면 DB 지연 시 모든 파드가 동시에 빠지기 때문입니다.
- Cloud Armor(`armor.tf`): `enable_armor = true`(기본)면 보안 정책을 만들어 앱 백엔드 서비스에 연결합니다. 공지 버킷에는 붙이지 않습니다(정적 응답).
  - 규칙: 사전 구성 WAF 5개(sqli·xss·lfi·rce·cve-canary, sensitivity 1) = AWS WAF 관리형 규칙과 짝. IP 평판은 Standard 티어에 없음.
  - `armor_mode = "preview"`(기본): 차단 없이 로그만 남깁니다(AWS `waf_mode = count`와 같음). 오탐을 확인한 뒤 `"enforce"`(403)로 바꿉니다.
  - 로그: 백엔드 서비스 `log_config`(전체 요청)로 Cloud Logging에 남습니다. preview 결과는 `jsonPayload.previewSecurityPolicy`에서 확인합니다.
  - rate limit은 부하 테스트 뒤 한도를 정해 추가합니다(priority 900 비워 둠). 넣을 때 k6 부하 발생기 IP와 상태 확인 IP는 먼저 allow로 뺍니다.
  - 외부 정책을 쓰려면 `enable_armor = false`로 두고 `cloud_armor_policy_self_link`에 `self_link`를 넘깁니다(둘을 같이 쓰면 plan에서 막힘).

## Uptime Check·알림 (`monitoring.tf`)

- 대상: `https://<uptime_check_host><uptime_check_path>` = 기본 `https://dr.<domain_name>/healthz` (60초 주기, 10초 타임아웃).
  - `dr.<domain>` 은 `serve_app` 과 무관하게 항상 GKE WEB NEG 로 가므로 앱 상태를 그대로 봅니다. apex·www 는 평소 공지 버킷(모든 경로 200)이라 쓰지 않습니다.
- **`enable_uptime_check` 기본 `false`**: Pilot Light 대기 중에는 np-app·WEB 파드가 0개라 NEG 엔드포인트가 없어 LB 가 503 을 줍니다. 켜 두면 평소에도 계속 실패하므로 DR 전환으로 WEB 파드가 뜬 뒤 `true` 로 켭니다. `enable_app_backend = false`(Phase 1)면 켜도 만들지 않습니다.
- 알림 정책: `monitoring.googleapis.com/uptime_check/check_passed` 를 `ALIGN_FRACTION_TRUE` → 리전 간 `REDUCE_MAX` 가 `< 1` 로 180초 지속 = **모든 점검 리전에서 3회 연속 실패** → `alert_notification_channels`. 채널이 비어 있으면 정책 없이 Uptime Check 만 만듭니다.
- 테스트: `terraform -chdir=modules/gcp/traffic test` (`tests/uptime_alerting.tftest.hcl`). NEG 데이터 소스 `self_link` 를 mock 이 채우지 못해 Phase 2 run 은 Uptime 리소스만 target 으로 plan 합니다.
