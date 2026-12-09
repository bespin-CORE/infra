# `modules/gcp/traffic`

- **담당:** 네트워크(①) / 연동: EKS·GKE(③)
- **적용 단계:**
  - **Phase 1 (`enable_app_backend = false`)**: 전역 고정 IP, 정적 공지 버킷·Backend Bucket, Certificate Manager DNS 인증·SSL 인증서, HTTP→HTTPS 리다이렉트 + HTTPS LB(기본 경로 = 공지 페이지)
  - **Phase 2 (`enable_app_backend = true`, GKE `vetcore-web` NEG 생성 후)**: 헬스체크(`/healthz`) + WEB NEG 백엔드 서비스(`GENERATED_COOKIE` 1800초) 생성. `dr.<domain>` 만 GKE WEB 백엔드로 보내는 host_rule 추가 (apex·www 는 공지 페이지 유지 → DR 런북 전환 전 스모크 테스트용)
  - **DR 전환 시 (`serve_app = true`)**: HTTPS LB 기본 경로를 공지 버킷 → GKE WEB NEG 백엔드 서비스로 전환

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
- Cloud Armor 연동 시 `cloud_armor_policy_self_link`에 보안 정책 `self_link`를 넘깁니다.
