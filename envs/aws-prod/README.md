# envs/aws-prod — AWS 주 사이트 루트

AWS 주 사이트(`dr_role = primary`) 인프라를 관리하는 Terraform 루트입니다.
모듈은 한 PR에 하나씩 추가합니다 (아래 로드맵).

## 파일 구성

| 파일 | 내용 |
| --- | --- |
| `versions.tf` | Terraform `>= 1.11`, provider `aws ~> 6.9` (lock `6.74.0`), `random ~> 3.6` 버전 제약 |
| `providers.tf` | 기본 AWS provider(`var.aws_region`) + `us_east_1` 별칭 provider. 둘 다 필수 태그 9개를 `default_tags`(`var.*`로 직접, tflint 검사용)로 부착 |
| `backend.tf` | S3 partial backend. `bucket`은 `init -backend-config`로 주입, `use_lockfile`로 잠금. `encrypt`는 생략 — `kms_key_id` 없이 `encrypt = true`면 `AES256` 헤더가 강제돼 버킷 기본 SSE-KMS를 덮어쓰므로, 버킷 기본 암호화(KMS 키)가 자동 적용되게 함 |
| `common_variables.tf` | 필수 태그 11개 값을 담은 공통 변수. 루트·Child Module 전체가 바이트 단위로 같은 파일 (`make check-common-vars`로 검사) |
| `.terraform.lock.hcl` | provider 버전·해시 고정 (로컬·CI 동일 버전 보장) |
| `main.tf` | `module "naming"`, `module "vpc"` 호출 |
| `variables.tf` | `aws_region`, 모듈별 입력(`<모듈명>_*`, 예: `vpc_enable_nat`) |
| `outputs.tf` | 모듈 출력을 `<모듈명>_<출력명>`으로 다시 내보냄 (예: `vpc_vpc_id`) |

`us_east_1` 별칭 provider는 아직 쓰는 리소스가 없지만 유지합니다.
CloudFront용 ACM 인증서, Route 53 헬스체크 지표처럼 us-east-1에서만 다루는 글로벌 리소스를
`modules/aws/edge`·`modules/aws/traffic` 단계에서 바로 넘겨 쓰기 위함입니다.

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

## 로드맵 (단계별 모듈 추가)

모듈은 한 PR에 하나씩 `main.tf`에 `module` 블록으로 추가하고, 필요한 변수·출력만 같은 PR에서 함께 추가합니다.

| 단계 | 추가 모듈 | 비고 |
| --- | --- | --- |
| 1 | `modules/naming` | 완료. 리소스 0개 |
| 2 | `modules/aws/vpc` → `modules/aws/vpn` | vpc 진행 중 (`modules/aws/vpc/README.md`), vpn은 GCP HA VPN 이후 |
| 3 | `modules/aws/iam`, `modules/aws/registry` | CI 역할·ECR |
| 4 | `modules/aws/db`, `modules/aws/cache` | RDS·ElastiCache |
| 5 | `modules/aws/pod-identity` | EKS 생성 후 연동 |
| 6 | `modules/aws/edge`, `modules/aws/traffic` | CloudFront·ACM·Route 53 (`us_east_1` provider 사용) |

순서는 의존 관계 기준의 제안이며, 팀 합의에 따라 바뀔 수 있습니다.
새 모듈은 이름을 모듈 안에서 `modules/naming`으로 받고, 태그 11개는 `var.*`로 직접 붙입니다 (이유는 `modules/aws/vpc/README.md`의 "태그").
아직 없는 리소스를 조회하는 `data` 소스는 그 리소스를 만드는 단계에서 함께 추가합니다.
