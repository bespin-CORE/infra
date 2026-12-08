# envs/aws-prod — AWS 주 사이트 루트

AWS 주 사이트(`dr_role = primary`) 인프라를 관리하는 Terraform 루트입니다.
모듈은 한 PR에 하나씩 추가합니다 (아래 로드맵).

## 파일 구성

| 파일 | 내용 |
| --- | --- |
| `versions.tf` | Terraform `>= 1.11`, provider `aws ~> 6.9` (lock `6.74.0`), `random ~> 3.6` 버전 제약 |
| `providers.tf` | 기본 AWS provider(`var.aws_region`) + `us_east_1` 별칭 provider. 둘 다 필수 태그 9개를 `default_tags`(`var.*`로 직접, tflint 검사용)로 부착 |
| `backend.tf` | S3 partial backend. `bucket`은 `init -backend-config`로 주입, `use_lockfile`로 잠금, `encrypt = true`로 S3 기본 암호화(SSE-S3, AES256, 무료) 적용 (CMK 미사용) |
| `common_variables.tf` | 필수 태그 11개 값을 담은 공통 변수. 루트·Child Module 전체가 바이트 단위로 같은 파일 (`make check-common-vars`로 검사) |
| `.terraform.lock.hcl` | provider 버전·해시 고정 (로컬·CI 동일 버전 보장) |
| `main.tf` | `module "naming"`, `module "vpc"`, `module "iam"`, `module "traffic"`, `module "db"`, `module "cache"`, `module "edge"` 호출. `module "eks"`·`module "pod_identity"`는 `enable_cluster_resources = true`(Phase 2)일 때만 생성 (`count`). edge 의 CloudFront 는 `edge_create_cloudfront = true`(ALB 생성 후)일 때만 생성 |
| `guards.tf` | 실수 방지 가드 2개 (`phase_down_guard`, `nat_off_guard`). 아래 "가드" 참고 |
| `variables.tf` | `aws_region`, 모듈별 입력(`<모듈명>_*`, 예: `vpc_enable_nat`) |
| `outputs.tf` | 모듈 출력을 `<모듈명>_<출력명>`으로 다시 내보냄 (예: `vpc_vpc_id`) |

`us_east_1` 별칭 provider는 us-east-1에서만 다루는 글로벌 리소스용입니다.
`modules/aws/traffic`(WAF 로그·503 공지 버킷)과 `modules/aws/edge`(CloudFront용 ACM)가 `providers`로 넘겨받아 씁니다.

## 로컬 검증

레포 루트에서 실행합니다. 자격증명 없이 동작합니다.

```bash
make check   # fmt-check → check-common-vars → validate(init -backend=false) → tflint
```

## plan

apply는 항상 사람이 직접 수동으로 실행합니다 (Makefile에 apply 타깃 없음).

```bash
make plan-aws          # 읽기 전용 plan, tfvars는 state 버킷에서 받아 사용 후 삭제
```

## 가드 (`guards.tf`)

| 가드 | 막는 상황 | 풀기 |
| --- | --- | --- |
| `phase_down_guard` | EKS 클러스터·로그 그룹·Karpenter SQS가 남아 있는데 `enable_cluster_resources=false`(PHASE=1)로 plan → EKS·Pod Identity 전체 삭제 plan. 내리기를 허용해도 클러스터 삭제 보호가 켜져 있으면 막음 (부분 삭제 방지) | `PHASE=2`로 실행. 정말 내릴 때만: ① `PHASE=2` + `eks_deletion_protection=false` apply → ② `enable_cluster_resources=false` + `eks_allow_cluster_destroy=true` |
| `nat_off_guard` | 클러스터 노드(ng-system + Karpenter)가 떠 있는데 `vpc_enable_nat=false` | 아래 순서대로 노드를 먼저 0대로 |

## NAT 끄기·켜기 순서

노드는 private 서브넷에서 NAT로 AWS API·ECR에 나갑니다. NAT가 먼저 없어지면 Karpenter가 자기 노드를 지우지 못해 EC2가 남을 수 있습니다.

```bash
# 끌 때
kubectl delete nodepool --all          # 1) Karpenter 앱 노드 정리
kubectl get nodeclaims                 #    비어 있을 때까지 대기
# 2) tfvars: eks_ng_system_enabled = false → terraform apply (ng-system 0대)
kubectl get nodes                      # 3) No resources found 확인
# 4) tfvars: vpc_enable_nat = false → terraform apply (-target 금지: 가드가 평가되지 않음)

# 켤 때: vpc_enable_nat = true, eks_ng_system_enabled = true → terraform apply → NodePool 다시 적용
```

## 로드맵 (단계별 모듈 추가)

모듈은 한 PR에 하나씩 `main.tf`에 `module` 블록으로 추가하고, 필요한 변수·출력만 같은 PR에서 함께 추가합니다.

| 단계 | 추가 모듈 | 비고 |
| --- | --- | --- |
| 1 | `modules/naming` | 완료. 리소스 0개 |
| 2 | `modules/aws/vpc` → `modules/aws/vpn` | vpc 완료. vpn 은 GCP HA VPN 과 값을 주고받는 2단계 apply (`modules/gcp/vpn/README.md`) |
| 3 | `modules/aws/iam`, `modules/aws/registry` | CI 역할·ECR |
| 4 | `modules/aws/db`, `modules/aws/cache` | RDS·ElastiCache. 사람이 값을 넣는 시크릿(db/app·db/repl·mail)은 콘솔에서 직접 생성·관리 |
| 5 | `modules/aws/pod-identity` | EKS 생성 후 연동 |
| 6 | `modules/aws/edge`, `modules/aws/traffic` | CloudFront·ACM·Route 53 (`us_east_1` provider 사용) |

순서는 의존 관계 기준의 제안이며, 팀 합의에 따라 바뀔 수 있습니다.
새 모듈은 이름을 모듈 안에서 `modules/naming`으로 받고, 태그 11개는 `var.*`로 직접 붙입니다 (이유는 `modules/aws/vpc/README.md`의 "태그").
아직 없는 리소스를 조회하는 `data` 소스는 그 리소스를 만드는 단계에서 함께 추가합니다.
