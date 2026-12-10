# modules/gcp/vpn

GCP HA VPN ↔ AWS Site-to-Site VPN (BGP). 담당 ① (`part = network`).
`envs/gcp-prod`에서 `module "vpn"`으로 호출합니다 (이 폴더에서 직접 `init/apply` 하지 않음). AWS 쪽은 `modules/aws/vpn`.

## 만드는 것

| 구분 | 리소스 | 이름 (`modules/naming`) | 단계 |
| --- | --- | --- | --- |
| HA VPN 게이트웨이 | 공인 IP 인터페이스 2개 (0·1) | `pri-cmn-havpn` | 1 |
| Cloud Router | BGP. 광고 = 리전 서브넷 전체 + PSA 대역 (커스텀) | `pri-cmn-router-vpn` | 1 |
| 방화벽 | AWS VPC 대역 → ICMP 만 허용 (연결 확인용) | `pri-cmn-fw-allow-aws-icmp` | 1 |
| 외부 VPN 게이트웨이 | AWS 터널 외부 IP 2개 (`TWO_IPS_REDUNDANCY`) | `pri-cmn-peer-aws` | 2 |
| VPN 터널 2개 + 라우터 인터페이스·BGP 피어 | IKEv2, PSK 는 write-only | `pri-cmn-vpn-aws-{0,1}` | 2 |

1단계(게이트웨이·라우터·방화벽)는 과금 항목이 없는 것으로 알고 있고, **2단계 터널부터 터널 시간당 과금**됩니다 (연결 전 `WAITING_FOR_FULL_CONFIG` 상태도 과금).
단가와 "게이트웨이·라우터 자체 무과금"은 apply 전에 공식 요금표로 확인합니다: <https://cloud.google.com/network-connectivity/docs/vpn/pricing>, AWS <https://aws.amazon.com/vpn/pricing/> (VPN 연결 시간당, VGW 별도 항목 없음).

## 구성 (터널 2개, AWS 연결 1개 — 12/8 팀 결정)

```
GCP HA VPN 인터페이스 0 ── AWS 고객 게이트웨이 a ── VPN 연결 a ── 터널 0 (a1), 터널 1 (a2)
GCP HA VPN 인터페이스 1 ── (사용 안 함)
```

- 외부 VPN 게이트웨이 인터페이스 번호 = 터널 번호 = `aws_tunnels` 순서 `[a1, a2]`
- AWS 연결 하나는 고객 게이트웨이 IP 하나에만 붙으므로 터널 0·1 모두 HA VPN 인터페이스 0 을 씁니다
  - GCP 쪽은 인터페이스 0 이 단일 지점이라 GCP 의 99.99% SLA 구성이 아닙니다 (AWS 쪽은 터널 2개로 이중화)
  - AWS 가상 프라이빗 게이트웨이(VGW)는 터널 하나만 골라 쓰고 나머지는 대기입니다 (ECMP 는 Transit Gateway 필요)
- 터널 4개(AWS 연결 2개, `FOUR_IPS_REDUNDANCY`)로 늘리려면 AWS `vpn_connection_count = 2` + `vpn_aws_tunnels` 4개
  - **외부 게이트웨이가 교체되고 터널이 모두 다시 만들어집니다** (그동안 연결 끊김, AWS·GCP 순서대로 다시 apply)
  - 근거: GCP "Create HA VPN connections between Google Cloud and AWS" <https://docs.cloud.google.com/network-connectivity/docs/vpn/tutorials/create-ha-vpn-connections-google-cloud-aws>
- BGP: 터널마다 `/30`. AWS 쪽 `.1`, GCP 쪽 `.2`. 값은 AWS 출력(`vpn_tunnels_for_gcp`)을 그대로 받아 짝이 어긋나지 않게 함

## 광고 경로

| 방향 | 대역 | 이유 |
| --- | --- | --- |
| GCP → AWS | `ALL_SUBNETS` (앱·관리 서브넷) | |
| GCP → AWS | PSA `10.30.0.0/20` (커스텀) | PSA 는 피어링 대역이라 `ALL_SUBNETS`에 안 들어감. 빠지면 RDS 가 Cloud SQL(DMS)로 응답을 못 보냄 |
| AWS → GCP | AWS VPC `10.10.0.0/20` | VGW 가 자동 광고. Cloud SQL 쪽은 `modules/gcp/vpc`의 PSA 피어링 `export_custom_routes = true`로 받음 |

## 적용 순서 (AWS ↔ GCP 값 주고받기)

PSK 와 IP 는 PR·이슈·채팅에 붙여 넣지 않고 **각 버킷 tfvars 로만** 전달합니다.

| # | 어디서 | 할 일 | 넘기는 값 |
| --- | --- | --- | --- |
| 0 | 둘이 합의 | ASN(AWS `64512` / GCP `65010`), 내부 `/30`(앞 2개 사용), PSK 2개 생성 | PSK → AWS 버킷 tfvars `vpn_preshared_keys` (GCP 는 3단계에서 입력) |
| 1 | GCP | `envs/gcp-prod` apply (1단계: 게이트웨이·라우터) | `terraform output vpn_ha_vpn_interface_ips` → AWS 버킷 tfvars `vpn_gcp_interface_ips` |
| 2 | AWS | `envs/aws-prod` apply (고객 게이트웨이·VPN 연결 1개·DB·app 라우트 전파·RDS 3306) | `terraform output -json vpn_tunnels_for_gcp` → GCP 버킷 tfvars `vpn_aws_tunnels` |
| 3 | GCP | 버킷 tfvars 에 `vpn_aws_tunnels`·`vpn_shared_secrets` 입력 → `envs/gcp-prod` apply (2단계: 터널·BGP) | |
| 4 | 둘 다 | 확인 (아래) | |

1~3 은 **같은 날 연달아** 진행합니다 (AWS 연결은 만든 순간부터 시간당 과금).

PSK 생성 예 (AWS 규칙: 8~64자, 영문·숫자·`.`·`_`, 0 으로 시작 불가):

```bash
for i in 1 2; do LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | tr -d '0' | head -c 40; echo; done
```

GCP 버킷 tfvars (`tfvars/gcp-prod/terraform.tfvars`) 에 추가할 형식:

```hcl
vpn_aws_tunnels = [
  { outside_ip = "<a1 외부 IP>", vgw_inside_ip = "169.254.10.1", cgw_inside_ip = "169.254.10.2" },
  { outside_ip = "<a2 외부 IP>", vgw_inside_ip = "169.254.10.5", cgw_inside_ip = "169.254.10.6" },
  # AWS 출력 순서 그대로 2개
]
vpn_shared_secrets = ["<PSK a1>", "<PSK a2>"]
```

## 확인

```bash
gcloud compute vpn-tunnels list --filter="name~vpn-aws" --format="table(name,status,detailedStatus)"   # ESTABLISHED 2개
gcloud compute routers get-status <vpn_router_name> --region asia-northeast3 \
  --format="yaml(result.bgpPeerStatus,result.bestRoutes)"                                               # 피어 2개 UP, 10.10.0.0/20 수신
```

AWS 쪽:

- VPN 연결 a 의 터널 2개 `UP`
- DB·app(2a·2c) 라우트 테이블 3개에 `10.20.0.0/22`·`10.20.4.0/24`·`10.30.0.0/20` → `vgw-..` (전파) 경로
- 관리 EC2(app-2a 서브넷) → GCP 관리 VM(`10.20.4.x`) ping. **GCP 관리 VM 은 평소 중지라 확인하는 날 켜고, 끝나면 다시 중지**
- (Cloud SQL 생성 후) 관리 EC2 → Cloud SQL 사설 IP `mysql` 접속
- 첫 apply 뒤 `envs/aws-prod` plan 을 한 번 더 돌려 **No changes** 확인 (app 라우트 테이블은 `route` 를 속성으로 관리. provider 가 읽을 때 전파 경로를 빼므로 drift 가 없어야 정상)

## PSK 보관

- GCP: `shared_secret_wo`(write-only) 라 **GCP state 에 남지 않음**. PSK 를 바꿀 때는 `vpn_shared_secrets_version`을 1 올림
- AWS: `aws_vpn_connection`은 write-only 를 지원하지 않아 AWS state(S3, 암호화·비공개)에는 남음
- 양쪽 PSK 변수(`vpn_shared_secrets`·`vpn_preshared_keys`, 모듈 `shared_secrets`·`preshared_keys`)는 모두 `sensitive = true` → plan 출력에 `(sensitive value)`로만 찍힘. write-only 는 state 저장만 막고 plan 출력은 막지 않음
- write-only 속성은 Terraform 1.11 이상 필요: `required_version = ">= 1.11"`, 로컬·CI 모두 `.terraform-version`(1.15.8)

## 터널 다운 알림 (`monitoring.tf`)

| 정책 | 조건 | 채널 변수 |
|---|---|---|
| `[Critical] ... all tunnels down` | `sum(tunnel_established) < 1` 120초 지속 (모든 터널 끊김 → AWS ↔ GCP 경로·DMS 중단) | `critical_notification_channels` |
| `[Warning] ... redundancy degraded` | `sum(tunnel_established) < 터널 수` 300초 지속 (2터널 구성 = `< 2`, 일부 끊김) | `warning_notification_channels` |

- 지표 `vpn.googleapis.com/tunnel_established`(터널별 1/0)를 60초 평균 → 전체 합(`REDUCE_SUM`) = 연결된 터널 수.
- 범위: 같은 리전 + `metric.label.tunnel_name` 이 `<prefix>-pri-cmn-vpn-aws-` 로 시작하는 이 모듈 터널만.
- 1단계(`aws_tunnels = []`)이거나 채널 목록이 비어 있으면 정책을 만들지 않습니다.
