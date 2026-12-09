# `modules/gcp/traffic`

- **담당:** 네트워크(①) / 연동: EKS·GKE(③)
- **적용 단계:**
  - **Phase 1 (`enable_app_backend = false`)**: 전역 고정 IP, 정적 공지 버킷·Backend Bucket, Certificate Manager DNS 인증·SSL 인증서, HTTP→HTTPS 리다이렉트 + HTTPS LB(기본 경로 = 공지 페이지)
  - **Phase 2 (`enable_app_backend = true`, GKE `vetcore-web` NEG 생성 후)**: 헬스체크(`/healthz`) + WEB NEG 백엔드 서비스(`GENERATED_COOKIE` 1800초) 생성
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
- Cloud Armor 연동 시 `cloud_armor_policy_self_link`에 보안 정책 `self_link`를 넘깁니다.
