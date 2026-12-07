# modules/gcp/vpc

GCP DR(대기) 사이트(서울 `asia-northeast3`) 네트워크와 관리 VM. 담당 ① (`part = network`).
`envs/gcp-prod`에서 `module "vpc"`로 호출합니다 (이 폴더에서 직접 `init/apply` 하지 않음).

## 만드는 것

| 구분 | 리소스 | 이름 (`modules/naming`) |
| --- | --- | --- |
| VPC | `google_compute_network.this` (서브넷 자동 생성 끔, `REGIONAL`) | `vetcore-gcp-prod-pri-cmn-vpc` |
| 앱 서브넷 | GKE 노드 기본 대역 + 파드(·서비스) 보조 대역 | `pri-app-sub-asne3` |
| 관리 서브넷 | 관리 VM 전용 | `pri-cmn-sub-asne3` |
| PSA | 예약 대역 + Service Networking 피어링 + 커스텀 경로 내보내기·가져오기 | `sec-db-psa` |
| Cloud NAT | 전용 라우터 + NAT (VPN BGP 라우터와 분리) | `pri-cmn-router-nat`, `pri-cmn-nat-asne3` |
| 방화벽 2개 | IAP SSH(관리 VM 태그만), LB 헬스체크(Google 프로버 대역) | `pri-cmn-fw-allow-iap`, `pri-cmn-fw-allow-hc` |
| 관리 VM | 외부 IP 없음, IAP SSH·OS Login, Shielded VM | `pri-cmn-vm-mgmt` |

HA VPN·Cloud Router(BGP)는 `modules/gcp/vpn`, GKE는 `modules/gcp/gke`, Cloud SQL은 `modules/gcp/db`에서 만듭니다.

## CIDR

AWS(VPC `10.10.0.0/20`, EKS 서비스 `172.20.0.0/16`)와 겹치지 않게 잡았습니다. 기준은 결정 기록 Q3 초안이고, 값은 모두 변수라 확정안이 다르면 루트 tfvars로 바꿉니다.

| 용도 | 대역 | 비고 |
| --- | --- | --- |
| 앱 서브넷 (GKE 노드) | `10.20.0.0/22` | 노드 최대 약 1,000대 |
| 관리 서브넷 (관리 VM) | `10.20.4.0/24` | |
| GKE 파드 (보조 `pods`) | `10.21.0.0/20` | **노드 최대 16대** (아래 "파드 대역 크기") |
| GKE 서비스 (보조 `services`) | `10.22.0.0/20` | 서비스 4,096개. `null`이면 GKE 관리형 기본 대역(`34.118.224.0/20`) 사용 |
| PSA (Cloud SQL) | `10.30.0.0/20` | **AWS 쪽에도 같은 값**: RDS SG 3306 허용·VPN 라우팅 |

- `psa_cidr`를 바꾸면 `envs/aws-prod`의 GCP PSA 대역도 같이 바꿔야 합니다 (클라우드 간 값은 tfvars로만 전달, AWS 담당에게 알림).

### PSA 경로가 AWS까지 도는 조건 (DMS 복제)

AWS RDS ↔ Cloud SQL(PSA) 경로는 아래 **두 가지가 모두** 있어야 성립합니다. AWS 쪽에 PSA 대역을 넣는 것만으로는 돌지 않습니다.

| # | 설정 | 위치 | 상태 |
| --- | --- | --- | --- |
| 1 | PSA 피어링 커스텀 경로 `import`·`export` = `true` (Cloud SQL 쪽이 VPN으로 배운 AWS 대역을 받음) | 이 모듈 `google_compute_network_peering_routes_config.psa` | ✅ |
| 2 | VPN Cloud Router(BGP)가 PSA 대역 `10.30.0.0/20`을 AWS에 **커스텀 광고** (`advertise_mode = "CUSTOM"`, `advertised_groups = ["ALL_SUBNETS"]` + `advertised_ip_ranges`) | `modules/gcp/vpn`의 VPN 라우터 (`pri-cmn-router-vpn`) | vpn PR에서 추가 — 입력은 이 모듈 출력 `psa_cidr` |

**AWS에 보이게 되는 GCP 대역 (vpn 담당 참고)**

| 대역 | 광고 방식 | 비고 |
| --- | --- | --- |
| 앱 `10.20.0.0/22`, 관리 `10.20.4.0/24` | `ALL_SUBNETS` (서브넷 기본 대역) | |
| 파드 `10.21.0.0/20`, 서비스 `10.22.0.0/20` | `ALL_SUBNETS`에 포함될 가능성이 높음 ⚠️ | 서브넷 보조 대역. 공식 문서에서 명시 문장을 찾지 못함 → apply 후 확인 |
| PSA `10.30.0.0/20` | 커스텀 광고 (`advertised_ip_ranges`) | 피어링된 Google 관리 VPC 대역이라 기본 광고 대상이 아님 |

- AWS 대역(`10.10.0.0/20`, EKS 서비스 `172.20.0.0/16`)과 겹치는 대역은 없습니다.
- 실제로 광고되는 경로 확인: `gcloud compute routers get-status <pri-cmn-router-vpn> --region asia-northeast3 --format="value(result.bestRoutesForRouter)"`
  또는 BGP 피어별 `advertisedRoutes`, AWS 쪽은 VPN 라우트 전파된 라우팅 테이블에서 확인합니다.
- 파드·서비스 대역을 AWS에 보이지 않게 하려면 `ALL_SUBNETS` 대신 필요한 대역만 `advertised_ip_ranges`로 나열합니다.

- 2번을 이 모듈에 두지 않는 이유: BGP 세션은 VPN 라우터에만 있고, 이 모듈의 라우터는 Cloud NAT 전용이라 광고할 대상이 없습니다.
  PSA 대역은 피어링된 Google 관리 VPC에 있어서 `ALL_SUBNETS` 기본 광고에 포함되지 않으므로 커스텀 광고가 꼭 필요합니다.
- 서브넷 대역은 만든 뒤 줄일 수 없습니다 (넓히는 것만 가능). 보조 대역 변경은 GKE 클러스터 재생성이 필요할 수 있습니다.

### 파드 대역 크기

GKE는 노드마다 파드 대역을 통째로 떼어 줍니다. 최대 파드 110(기본)이면 노드당 `/24`(256개)라서, **파드 대역 크기가 곧 노드 수 상한**입니다.

| 파드 대역 | 노드당 110 (`/24`) | 노드당 64 (`/25`) |
| --- | --- | --- |
| `/16` | 256대 | 512대 |
| `/20` | **16대** | 32대 |
| `/21` | 8대 | 16대 |

- `/20` 근거: AWS 기준 노드 약 6대 + 오토스케일 + 업그레이드 서지(교체 중 +1~2대)가 16대 안에 들어감. `/21`(8대)은 서지 한 번에 막힘.
- **모자랄 때**: 서브넷에 보조 대역을 추가하고 클러스터에 붙일 수 있습니다 (discontiguous multi-Pod CIDR, VPC-native 필수).
  단, 추가 대역은 **새로 만드는 노드 풀에만** 쓰입니다. 기존 노드 풀의 파드 대역은 생성 때 고정이라 바꿀 수 없으므로,
  앱 노드 풀이 한도에 닿으면 추가 대역을 쓰는 노드 풀을 새로 만들어 옮겨야 합니다.
  출처: [GKE multi-Pod CIDR](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/multi-pod-cidr), [VPC-native 클러스터](https://docs.cloud.google.com/kubernetes-engine/docs/concepts/alias-ips)

## 라벨

- `envs/gcp-prod` README 4절 "리소스 라벨 규칙"을 따릅니다: 라벨을 지원하는 리소스(관리 VM·PSA 주소)에
  `merge(module.naming.tier_tags[var.tier], { part = var.part })`를 붙이고, 공통 8개는 루트 provider `default_labels`가 붙입니다. PSA 주소만 `tier = db`.
- `part`를 리소스 라벨에 넣는 이유: 루트 provider `default_labels`의 `part`는 루트 기본값이라,
  모듈 값이 비용 집계(OpsNow)에 반영되려면 리소스 라벨로 덮어써야 합니다 (같은 키는 리소스 라벨 우선).
- **부트 디스크 예외**: `boot_disk.initialize_params.labels`는 최상위 `labels`가 아니라 provider `default_labels`가 붙지 않으므로,
  `merge(module.naming.default_labels, local.labels)`로 11개를 모두 직접 넣습니다.
- VPC·서브넷·라우터·방화벽은 GCP가 라벨을 지원하지 않습니다.

## 입력

공통 변수 11개(`common_variables.tf`) + `variables.tf`

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `app_subnet_cidr`, `gke_pods_cidr`, `gke_services_cidr`, `mgmt_subnet_cidr`, `psa_cidr` | 위 CIDR 표 | |
| `enable_nat` | `true` | `false`면 NAT만 지움 (라우터 유지) |
| `lb_health_check_ports` | `["80"]` | web(nginx) 컨테이너 포트 |
| `enable_mgmt_vm` | `true` | VM만 켜고 끔 (서브넷·방화벽은 항상 만듦) |
| `mgmt_vm_machine_type`, `mgmt_vm_disk_size_gb`, `mgmt_vm_zone` | `e2-small`, `20`, `null`(= `<gcp_region>-a`) | 존은 `gcp_region` 안이어야 함 (validation) |
| `mgmt_vm_desired_status` | `null` | `null`이면 전원 상태를 Terraform이 관리하지 않음 |
| `mgmt_vm_startup_script` | `null` | kubectl·gke-gcloud-auth-plugin 설치 등 |

## 출력

`network_id`, `network_name`, `network_self_link`, `app_subnet_id`, `app_subnet_self_link`, `app_subnet_cidr`,
`gke_pods_range_name`, `gke_services_range_name`, `mgmt_subnet_cidr`, `psa_cidr`, `psa_connection_id`,
`nat_router_name`, `mgmt_vm_name`, `mgmt_vm_zone`

- `psa_connection_id`: `db` 모듈이 받으면 Cloud SQL이 PSA 피어링 뒤에 만들어지는 순서가 보장됩니다.
- `mgmt_subnet_cidr`: `gke` 모듈의 `master_authorized_networks`(관리 VM에서 kubectl)에 넣습니다.

## 운영 메모

- **관리 VM 접속**: `gcloud compute ssh <mgmt_vm_name> --zone <zone> --tunnel-through-iap`.
  VM에 서비스 계정이 없으므로 접속한 사람이 VM 안에서 `gcloud auth login`으로 자기 계정을 씁니다 (권한 추적이 사람 단위로 남음).
  IAP 접속에는 `roles/iap.tunnelResourceAccessor`, OS Login에는 `roles/compute.osLogin` 권한이 필요합니다.
- **gcloud 토큰 정리 (작업 끝날 때마다 필수)**: VM 디스크에 남은 개인 토큰은 다음 접속자나 디스크 스냅샷으로 넘어갈 수 있습니다.
  관리 VM을 중지하기 전에 VM 안에서 아래를 실행합니다.
  ```bash
  gcloud auth revoke --all                      # gcloud CLI 계정 토큰 폐기
  gcloud auth application-default revoke --quiet 2>/dev/null || true   # ADC 를 만들었다면 폐기
  rm -f ~/.kube/config                          # GKE 접속 정보(kubeconfig) 삭제
  ```
  `gcloud auth list`에 계정이 남지 않았는지 확인한 뒤 VM을 중지합니다.
- **중지 전 다른 사용자 확인**: 여러 명이 같이 쓰는 중에 VM을 중지하면 다른 사람 세션이 끊깁니다.
  중지하기 전에 VM 안에서 `who`로 내 세션 외에 접속자가 없는지 확인하고, 있으면 팀 채널에서 확인한 뒤 중지합니다.
- **관리 VM 중지**: 작업이 끝나면 바로 중지합니다 (AGENTS.md 비용 규칙).
  `desired_status = null`이라 콘솔·`gcloud compute instances stop`으로 꺼도 plan에 차이가 생기지 않습니다.
- **NAT 끄기** (`enable_nat = false`): 외부 이미지(Docker Hub 등)·패키지 설치가 막힙니다.
  Artifact Registry·Google API는 Private Google Access로 NAT 없이 접근 가능합니다.
- **LB 헬스체크 방화벽**: Google 프로버 대역(`35.191.0.0/16`, `130.211.0.0/22`) → **파드 대역(`gke_pods_cidr`)의 `lb_health_check_ports`(80)만** 허용합니다.
  - 포트 80 근거: gitops `overlays/gcp-prod/service-neg-patch.yaml`이 `vetcore-web` Service 포트 80에 독립형 NEG를 만들고,
    `targetPort`·nginx `containerPort`·`/healthz` 프로브가 모두 80입니다. NEG 엔드포인트는 파드 IP:컨테이너 포트라
    헬스체크도 파드 80으로 갑니다 (8080은 WAS이고 NEG 뒤에 있지 않음).
  - 독립형 NEG는 GKE가 헬스체크 방화벽을 만들어 주지 않아 이 규칙이 필요합니다. GCP에는 GKE Ingress가 없어 자동 규칙과 겹치지 않습니다.
  - 포트를 바꾸면 gitops NEG 어노테이션·`traffic` 헬스체크·이 변수를 같이 바꿉니다.
  - 파드 대역을 추가하면(multi-Pod CIDR) `destination_ranges`에도 추가해야 새 노드 풀 파드가 헬스체크를 통과합니다.
  - web 파드에 NetworkPolicy를 걸게 되면 프로버 대역 두 개 → web 80 인바운드를 정책에서도 허용해야 합니다 (방화벽만 열려 있어도 막힘).
    현재 gitops GCP 경로(`base` + `overlays/gcp-prod`)에는 NetworkPolicy가 없습니다.
- **default VPC**: 쓰지 않습니다. `compute` API 활성화 때 생긴 `default` VPC는 `bootstrap/gcp` README 3절에 따라 삭제합니다.
- **PSA 삭제**: Cloud SQL이 남아 있으면 피어링 연결 삭제가 실패합니다. 내릴 때는 `db` → `vpc` 순서입니다.
