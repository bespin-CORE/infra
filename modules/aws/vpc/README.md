# modules/aws/vpc

AWS 주 사이트(서울) 네트워크와 관리 EC2. 담당 ① (`part = network`).

## 만드는 것

| 구분 | 리소스 | 이름 (`modules/naming`) |
| --- | --- | --- |
| VPC | `aws_vpc.main` | `vetcore-aws-prod-pri-cmn-vpc` |
| 서브넷 6개 | 퍼블릭·앱·DB × 2a·2c | `pub-cmn-sub-2a`, `pri-app-sub-2a`, `sec-db-sub-2a` … |
| IGW | `aws_internet_gateway.main` | `pub-cmn-igw` |
| NAT 2개 + EIP | AZ마다 1개 (한 AZ 장애 때 다른 AZ 아웃바운드 유지) | `pub-cmn-nat-2a`, `pub-cmn-eip-nat-2a` … |
| 라우팅 테이블 | 퍼블릭 → IGW, 앱 → 같은 AZ NAT, DB → VPC 내부만 | `pub-cmn-rt`, `pri-cmn-rt-2a`, `sec-db-rt` |
| 관리 EC2 | SG(인바운드 없음, SSM만), IAM 역할·프로파일, 인스턴스 | `pri-cmn-sg-mgmt`, `sec-cmn-iam-mgmt`, `pri-cmn-ec2-mgmt` |
| 장애 주입 DNS Firewall | 도메인 목록·규칙 그룹(BLOCK, NXDOMAIN)·VPC 연결. 연결은 `dns_fault_injection_enabled`일 때만 (`dns_firewall.tf`) | `pri-cmn-dnsfw-fault` |

ALB SG는 `modules/aws/edge`, RDS SG는 `modules/aws/db`에서 만듭니다.
관리 EC2에서 EKS API(443)로 가는 허용 규칙은 `modules/aws/eks`가 클러스터 SG 쪽에 추가합니다.

## CIDR

결정 기록 Q3·"CIDR 계획 확정"을 따릅니다. VPC는 `/20`, 앱 서브넷만 크게 잡고 나머지는 `/24`입니다.

| 용도 | 2a | 2c |
| --- | --- | --- |
| VPC | `10.10.0.0/20` | |
| 퍼블릭 (ALB·NAT) | `10.10.0.0/24` | `10.10.1.0/24` |
| DB (RDS) | `10.10.2.0/24` | `10.10.3.0/24` |
| 앱 (EKS 노드·파드) | `10.10.4.0/22` | `10.10.8.0/22` |
| 예비 | `10.10.12.0/22` | |

- 앱 서브넷은 `/20`으로 정했었지만 `/20` VPC 안에 `/20` 두 개는 들어가지 않아 `/22`(AZ당 사용 가능 IP 1,019개)로 잡았습니다.
- **앱 `/22`가 충분한지는 파드 IP PoC에서 확인해야 합니다.** VPC CNI는 파드마다 VPC IP를 쓰므로,
  최대 확장(노드·파드 최대) 때 서브넷에 남는 IP와 `WARM_IP_TARGET`·`MINIMUM_IP_TARGET` 설정을 함께 봅니다.
  부족하면 예비 대역 `10.10.12.0/22`를 쓰거나 VPC 보조 CIDR을 추가합니다.
- NAT 사설 IP는 `10.10.0.133`(2a), `10.10.1.186`(2c)로 고정해 NAT를 다시 만들어도 같은 IP를 씁니다.

## 태그

- 필수 11개를 모두 `local.tags`(`var.*`)로 직접 붙입니다. 서브넷·DB 라우팅 테이블은 `tier`를 리소스에 맞게 덮어씁니다.
- 공통 9개는 루트 provider `default_tags`와 값이 같아 plan 차이가 없습니다. EC2 `volume_tags`에는 `default_tags`가 적용되지 않아 이 맵이 필요합니다.
- 이유: tflint는 루트에서 검사할 때 모듈 안 `var.*` 태그를 건너뛰고, 모듈 폴더를 단독 검사할 때는 루트 `default_tags`를 보지 못합니다.
  그래서 11개를 모두 모듈에 적고 `tflint --chdir=modules/aws/vpc --config=$PWD/.tflint.hcl`로 검사합니다.
- 앱 서브넷 추가 태그: `kubernetes.io/role/internal-elb = 1`(LBC 내부 ALB 서브넷 탐색),
  `karpenter.sh/discovery = <EKS 클러스터 이름>`(Karpenter `EC2NodeClass.subnetSelectorTerms`).

## 입력

공통 변수 11개(`common_variables.tf`) + `variables.tf`

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `vpc_cidr`, `subnet_cidrs`, `nat_private_ips` | 위 CIDR 표 | |
| `enable_nat` | `true` | `false`면 NAT만 지우고 EIP는 유지 |
| `enable_mgmt_ec2` | `true` | 인스턴스만 켜고 끔 (SG·IAM은 항상 만듦) |
| `mgmt_instance_type`, `mgmt_root_volume_size_gb` | `t3.micro`, `30` | |
| `mgmt_extra_managed_policy_arns` | `[]` | 기본은 SSM 접속만. ECR 푸시 등 필요할 때 추가 |
| `mgmt_user_data` | `null` | 루트가 `scripts/setup-mgmt-ec2.sh`를 넘김 (kubectl·helm·k9s 등 설치) |
| `dns_fault_block_domains` | `[]` | 장애 주입 때 막을 도메인. 루트가 `module.db.address`를 넘김. 비면 규칙 그룹도 안 만듦 |
| `dns_fault_injection_enabled` | `false` | `true`면 규칙 그룹을 VPC에 연결 (도메인이 비어 있으면 validation이 막음) |

## 출력

`vpc_id`, `vpc_cidr`, `public_subnet_ids`, `private_app_subnet_ids`, `private_db_subnet_ids`,
`private_route_table_ids`, `db_route_table_id`, `nat_public_ips`, `mgmt_sg_id`, `mgmt_iam_role_arn`,
`mgmt_instance_profile_name`, `mgmt_instance_id`, `mgmt_private_ip`, `dns_fault_injection_active`

앱 서브넷 ID는 NAT 경로가 생긴 뒤 넘깁니다 (EKS 노드가 아웃바운드 없이 먼저 떠서 조인에 실패하는 것 방지).

## 운영 메모

- **NAT 끄기** (`enable_nat = false`): 앱 서브넷 인터넷 경로가 없어져 노드가 이미지 pull·ECR·SSM을 못 합니다.
  EKS 노드를 먼저 0대로 내린 뒤에만 끕니다 (EKS 모듈 합류 때 `guards.tf`로 강제 예정).
- **EIP**: NAT를 꺼도 지우지 않습니다. 지우면 같은 공인 IP를 다시 받을 수 없습니다 (`terraform destroy` 때는 함께 지워짐).
- **앱 라우팅 테이블 `route`**: `dynamic` 블록 대신 속성(`=`) 형식을 씁니다. 블록 형식은 0개가 될 때 기존 경로를 지우지 않아 blackhole 경로가 남습니다.
- **관리 EC2**: 앱 서브넷 2a, SSM Session Manager로만 접속(IMDSv2). EKS API가 Private Only라 kubectl·helm은 여기서 씁니다.
  `ami`·`user_data`는 `ignore_changes` — 새 AMI가 나와도 인스턴스를 다시 만들지 않습니다.
- **장애 주입 DNS Firewall** (DR 리허설): VPC 안에서 RDS 주소를 물으면 NXDOMAIN이 돌아옵니다.
  - 켜기·끄기: 루트 `vpc_dns_fault_injection_enabled = true/false` → apply. 바뀌는 건 연결 리소스 1건뿐입니다 (규칙 그룹은 늘 있음).
  - 켠 뒤 **WAS 재시작**이 필요합니다. 이미 열린 커넥션 풀(HikariCP)은 DNS를 다시 묻지 않습니다.
  - 반영 지연: CoreDNS 캐시(기본 30초)·JVM DNS 캐시 때문에 켜고 끈 효과가 최대 수십 초 늦게 보일 수 있습니다. 끈 뒤에도 NXDOMAIN 캐시가 남아 있다가 풀립니다. 리허설 때 "apply 완료 → 점검 페이지"와 "끄기 → 정상" 시간을 따로 잽니다.
  - 영향 범위: VPC 안 모든 조회(WAS, 관리 EC2, 모니터링 exporter 포함). GCP DMS는 GCP 쪽에서 이름을 조회하고 VPN으로 붙어서 영향이 없습니다. 관리 EC2에서 DB에 붙어야 하면 IP로 접속합니다.
