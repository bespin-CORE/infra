# modules/aws/vpn

AWS Site-to-Site VPN ↔ GCP HA VPN (BGP). 담당 ① (`part = network`).
`envs/aws-prod`에서 `module "vpn"`으로 호출합니다. GCP 쪽·전체 적용 순서는 `modules/gcp/vpn/README.md`.

## 만드는 것

| 구분 | 리소스 | 이름 (`modules/naming`) | 언제 |
| --- | --- | --- | --- |
| 가상 프라이빗 게이트웨이 | `aws_vpn_gateway` (VPC 연결, ASN `64512`) | `pri-cmn-vgw` | 항상 (비용 없음) |
| 라우트 전파 | VGW → `propagation_route_table_ids` (루트에서 DB + app 2a·2c) | — | 항상 |
| 고객 게이트웨이 1개 | GCP HA VPN 인터페이스 0 IP, BGP ASN `65010` | `pri-cmn-cgw-gcp-a` | `gcp_interface_ips` 입력 후 |
| VPN 연결 1개 (터널 2개) | BGP, IKEv2, 터널 내부 `/30`·PSK 지정 | `pri-cmn-vpn-gcp-a` | `gcp_interface_ips` 입력 후 (시간당 과금) |

현재 설정은 `vpn_connection_count = 1`(터널 2개, 12/8 팀 결정)입니다. GCP HA VPN 인터페이스 0 만 쓰므로 GCP 쪽 99.99% SLA 구성은 아닙니다.
`2`로 바꾸면 고객 게이트웨이·연결 b(`-b`, 인터페이스 1)가 더해져 터널 4개(GCP 의 99.99% SLA 구성)가 됩니다. 이때 GCP 외부 게이트웨이가 교체되고 터널도 다시 만들어집니다.

## 루트(`envs/aws-prod`)에서 같이 바뀌는 것

- `module "db"`의 `allowed_cidr_blocks`에 `gcp_dms = vpn_gcp_psa_cidr` (GCP PSA `10.30.0.0/20` → RDS 3306). `null`이면 규칙 없음
- VGW 경로 전파 대상 3개
  - DB 라우트 테이블: RDS 가 Cloud SQL(PSA)로 응답할 경로 (DMS 연속 복제)
  - app 라우트 테이블 2a·2c: 관리 EC2(app-2a) → GCP ping·mysql 확인, 앱 → GCP. 없으면 GCP 대역이 NAT 쪽 `0.0.0.0/0` 으로 나감

## 입력 (버킷 tfvars `tfvars/aws-prod/terraform.tfvars`)

| 변수 | 값 | 비고 |
| --- | --- | --- |
| `vpn_gcp_interface_ips` | GCP 출력 `vpn_ha_vpn_interface_ips` | 비우면 VGW 만 |
| `vpn_preshared_keys` | PSK 2개 `[a1, a2]` (연결 2개면 4개 `[a1, a2, b1, b2]`) | **커밋 금지**, GCP `vpn_shared_secrets`와 같은 값 |
| `vpn_gcp_psa_cidr` | `"10.30.0.0/20"` | RDS SG 규칙 |
| `vpn_inside_cidrs` | 기본 `169.254.10.0/30`, `.10.4/30`, `.11.0/30`, `.11.4/30` (연결 1개면 앞 2개만 사용) | AWS 예약 /30(169.254.0.0/30~169.254.5.0/30, 169.254.169.252/30) 불가 |

GCP 로 넘길 값: `terraform output -json vpn_tunnels_for_gcp` → GCP 버킷 tfvars `vpn_aws_tunnels` (PSK 는 들어 있지 않음).

## 주의

- PSK 는 AWS state 에 남습니다 (`aws_vpn_connection`은 write-only 미지원). state 버킷은 비공개·암호화
- 매일 인프라를 내릴 때 VPN 연결·VGW 는 **내리지 않습니다** (DMS 연속 복제가 끊김)
- CloudWatch 터널 알람(`cw_vpn_tunnel_base`)은 후속 PR
- 경로 전파는 **이 모듈의 `aws_vpn_gateway_route_propagation` 하나로만** 합니다. `modules/aws/vpc`의 `aws_route_table`에 `propagating_vgws`를 추가하지 않음 (같이 쓰면 서로 지우는 충돌, provider 문서 주의사항)
- app 라우트 테이블은 `route`를 속성으로 관리합니다. provider 가 읽을 때 전파 경로(`EnableVgwRoutePropagation`)는 빼므로 drift 가 없어야 하지만, **첫 apply 뒤 plan 을 한 번 더 돌려 No changes 확인**
- VPN 은 `enable_cluster_resources`(PHASE)·`vpc_enable_nat` 과 묶이지 않습니다. 생성 조건은 `gcp_interface_ips` 입력 여부뿐이라 PHASE=1 로 내려도 지워지지 않음
- `vpn_preshared_keys`·모듈 `preshared_keys` 는 `sensitive = true` (plan 출력에 값이 찍히지 않음)
