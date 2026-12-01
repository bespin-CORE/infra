# `bootstrap/aws`

- **담당:** CI/CD / **리뷰(부담당):** 네트워크·DR
- **적용 단계:** 0단계(①) — AWS 계정당 **최초 1회**, 사람이 수동 apply
- **역할:** Terraform 원격 state S3 버킷(`use_lockfile`), KMS 키, GitHub OIDC 공급자, 읽기 전용 PR plan IAM 역할
- **참고:** 최초 1회는 로컬 state로 생성한 뒤 사람이 `backend.tf` 주석을 해제해 원격 state로 이관합니다.

---

## 1. 루트 개요 & 목적

VetCore 멀티클라우드(AWS Primary / GCP Pilot Light DR) 인프라에서 **AWS 쪽 모든 Terraform 루트가 기대는 토대**를 만드는 루트입니다.

| 항목 | 내용 |
|---|---|
| 관리 대상 | state S3 버킷(버전 관리·KMS 암호화·퍼블릭 차단·TLS 강제), state 전용 KMS 키/별칭, GitHub Actions OIDC 공급자, 읽기 전용 CI plan IAM 역할 |
| 관리하지 않는 것 | VPC·EKS·RDS 등 본 서비스 리소스 (→ `envs/aws-prod`) |
| 실행 시점 | 계정 최초 세팅 시 1회. 이후에는 OIDC thumbprint 갱신, 허용 레포 변경 등 드문 경우에만 재적용 |
| 의존 관계 | 이 루트의 산출물(state 버킷)이 있어야 `envs/aws-prod`의 `backend "s3"`가 동작함 |
| 네이밍 | `module.naming`(`cloud = "aws"`, `dr_role = "primary"`)으로 이름·태그 일괄 생성 |

## 2. 파일별 상세 설명

| 파일 | 한 줄 요약 |
|---|---|
| `versions.tf` | Terraform `>= 1.11`, `hashicorp/aws ~> 6.9` 고정 (lock 6.74.0) |
| `backend.tf` | `backend "s3"` partial 설정 (key/region/`use_lockfile`, `encrypt` 생략 → 버킷 기본 SSE-KMS) |
| `providers.tf` | `aws` 프로바이더 + `default_tags`(var.* 기반 9개) |
| `common_variables.tf` | 모든 루트·모듈 공통 변수 11개 (해시 동일 유지) |
| `variables.tf` | 이 루트 전용 입력 5개 |
| `main.tf` | naming 모듈 + KMS/S3/OIDC/IAM 리소스 전부 |
| `outputs.tf` | state 버킷명, KMS ARN, OIDC 공급자 ARN, CI plan 역할 ARN |

> 같은 폴더의 `terraform.tfvars.example`은 `.tf`가 아니며, 값 예시(`aws_region`, `state_bucket_suffix`, `github_org`, `infra_repo_name`)만 담습니다. 실제 `terraform.tfvars`는 커밋 금지.

### `versions.tf`
- **내용:** `required_version = ">= 1.11"`, `aws ~> 6.9` (`.terraform.lock.hcl` 6.74.0, linux_amd64 해시).
- **역할:** 팀원·CI가 같은 Terraform/프로바이더 버전을 쓰게 강제.
- **왜:** S3 backend `use_lockfile`은 1.10+ 기능이고 팀 표준은 1.11 이상(레포 `.terraform-version` 1.15.8). `envs/aws-prod`와 같은 `~> 6.9`로 맞춰 루트 간 스키마 차이를 없앰.

### `backend.tf`
- **내용:** `backend "s3"` { `key = "bootstrap/aws/terraform.tfstate"`, `region = "ap-northeast-2"`, `use_lockfile = true` }. **`bucket`은 비워 둠.** `encrypt`는 일부러 넣지 않음.
- **역할:** 이 루트 자신의 state를 (자기가 만든) S3 버킷에 저장.
- **왜:**
  - **Partial Backend:** 버킷 이름은 계정·충돌 여부(`state_bucket_suffix`)에 따라 달라지므로 코드에 하드코딩하지 않고 `terraform init -backend-config="bucket=<STATE_BUCKET>"`로 주입합니다.
  - **닭-달걀 문제:** 버킷이 아직 없으니 최초 1회는 이 `backend` 블록을 **임시 주석 처리 → 로컬 state로 apply → 주석 원복 → `-migrate-state`로 이관** 순서를 따릅니다(파일 상단 주석에 절차 명시).
  - **`encrypt` 생략(SSE-KMS 유지):** `kms_key_id` 없이 `encrypt = true`를 넣으면 Terraform이 업로드 시 `AES256` 헤더를 강제해 버킷 기본 SSE-KMS 암호화를 덮어씁니다. 생략하면 S3 버킷 기본 암호화(우리가 만든 KMS 키)가 state·`.tflock`에 자동 적용됩니다.

### `providers.tf`
- **내용:** `provider "aws"` { `region = var.aws_region`, `default_tags { tags = local.default_tags }` } — `local.default_tags`는 `var.*` 9개(project/env/cloud/dr_role/team/owner/cost_center/managed_by/part).
- **역할:** 모든 리소스에 공통 태그를 자동 부여. 나머지 `tier`·`lifecycle`(+`part = "cicd"` 덮어쓰기)은 `main.tf`의 `local.resource_tags`로 리소스마다 붙여 필수 태그 11개를 채움.
- **왜:** tflint는 module 출력값을 평가하지 못해 `module.naming.default_tags`를 쓰면 `aws_resource_missing_tags` 검사가 동작하지 않음 → `envs/aws-prod`와 같은 방식으로 `var.*` 직접 사용.

### `common_variables.tf`
- **내용:** 필수 태그 11개의 값 — `project`, `env`, `cloud`, `dr_role`, `team`, `owner`, `cost_center`, `managed_by`, `tier`, `lifecycle_tag`, `part`.
- **왜:** 모든 루트·child module·`modules/naming`이 **바이트 단위로 동일한 파일**을 공유합니다. `make check-common-vars`가 sha256 해시를 비교하므로, **한 곳을 고치면 반드시 모든 `common_variables.tf`에 똑같이 복사**해야 합니다.

### `variables.tf`
| 변수 | 기본값 | 설명 |
|---|---|---|
| `aws_region` | `ap-northeast-2` | 배포 리전 |
| `state_bucket_suffix` | `""` | S3 버킷명은 전역 유일 → 충돌 시에만 접미사 부여 |
| `github_org` | `bespin-CORE` | OIDC 신뢰 대상 GitHub 조직 |
| `infra_repo_name` | `infra` | 읽기 전용 plan을 허용할 인프라 레포 |
| `github_oidc_thumbprints` | GitHub 공개 thumbprint 2개 | OIDC 공급자 TLS thumbprint |

- **왜:** 조직/레포를 변수로 빼서 포크·이관 시 코드 수정 없이 tfvars만 바꾸도록 함.

### `main.tf`
1. **`module "naming"`** (`../../modules/naming`, 공통 변수 11개 전달): `names.tfstate_s3`, `names.tfstate_kms_alias`, `names.ci_plan_role`, `prefix` 제공.
2. **`locals`**: `state_bucket_name`(suffix가 있으면 `<기본명>-<suffix>`), `resource_tags`(`tier`, `lifecycle`, `part = "cicd"`).
3. **KMS:** `aws_kms_key.tfstate`(삭제 대기 30일, 키 자동 교체, **`prevent_destroy = true`**) + `aws_kms_alias.tfstate`.
4. **S3 state 버킷:** `aws_s3_bucket.tfstate`(`force_destroy = false`, **`prevent_destroy = true`**), 버전 관리 Enabled, SSE-KMS(`bucket_key_enabled`로 KMS 호출 비용 절감), 퍼블릭 액세스 4종 전부 차단, 버킷 정책으로 `aws:SecureTransport = false` 요청 **Deny(TLS 강제)**.
5. **GitHub OIDC:** `aws_iam_openid_connect_provider.github`(`token.actions.githubusercontent.com`, audience `sts.amazonaws.com`) — **장기 IAM 액세스 키 없이** CI 인증.
6. **CI plan 역할 신뢰 정책(`ci_plan_assume`)**: `aud = sts.amazonaws.com` 및 `sub`가 다음 중 하나일 때만 AssumeRole 허용:
   - `repo:<org>/<repo>:pull_request` — PR plan
   - `repo:<org>/<repo>:ref:refs/heads/main` — `drift.yml`(workflow_dispatch)이 기본 브랜치에서 실행
   - `repo:<org>@*/<repo>@*:pull_request`, `...:ref:refs/heads/main` — GitHub **immutable OIDC subject**(`repo:<org>@<id>/<repo>@<id>:...`) 형식 대응
7. **`aws_iam_role.ci_plan`** + AWS 관리형 `ReadOnlyAccess` 연결 + 인라인 정책 `ci_plan_state_lock`:
   - state/tfvars **읽기**(`ListBucket`, `GetObject`)
   - state KMS 키에 `Decrypt`/`DescribeKey` (복호화만)
   - **`.tflock` 쓰기·삭제(`PutObject`/`DeleteObject`) 권한 없음** — CI plan은 `-lock=false`로 읽기 전용 실행하므로, 사람이 apply 중인 잠금 파일을 CI가 건드리지 못하게 원천 차단
- **왜:** 거버넌스 1.2·3.5 — CI는 **plan만**, apply는 사람이 수동. CI 역할은 state 버킷에 쓰기 권한이 전혀 없음. state·키는 실수로 지워지면 전체 인프라 추적이 끊기므로 `prevent_destroy`로 보호.

### `outputs.tf`
| 출력 | 용도 |
|---|---|
| `state_bucket_name` | 다른 루트 `-backend-config="bucket=..."`, Makefile `AWS_STATE_BUCKET` |
| `state_kms_key_arn` | state 암호화 키 확인 |
| `github_oidc_provider_arn` | 다른 역할(예: `modules/aws/registry` CI push 역할) 신뢰 정책 참조 |
| `ci_plan_role_arn` | GitHub Actions `role-to-assume` 값 (GitHub Secret/Variable로 등록) |

## 3. 실행 흐름 & 주의사항

### 최초 1회 (로컬 state → 원격 이관)
```bash
cd infra/bootstrap/aws
# 1) backend.tf 의 terraform { backend "s3" {...} } 블록을 임시 주석 처리
terraform init
terraform plan  -var-file=../../tfvars/common.tfvars -var-file=aws-common.tfvars -var-file=terraform.tfvars
terraform apply -var-file=../../tfvars/common.tfvars -var-file=aws-common.tfvars -var-file=terraform.tfvars
# 2) 주석 원복 후 원격 state로 이관
terraform init -migrate-state -backend-config="bucket=<STATE_BUCKET>"
# 이관 후 `terraform state list`로 리소스 11개 확인 후 로컬 state 삭제
#   (resource 11개 기준. data.aws_iam_policy_document 3개도 목록에 보이지만 개수에서 제외)
terraform state list
rm -f terraform.tfstate terraform.tfstate.backup
# 3) 3단 tfvars 중 Tier 2/3을 버킷에 업로드
aws s3 cp aws-common.tfvars s3://<STATE_BUCKET>/tfvars/aws-common.tfvars
aws s3 cp terraform.tfvars  s3://<STATE_BUCKET>/tfvars/bootstrap-aws/terraform.tfvars
```

### 이후 (읽기 전용 plan)
```bash
cd infra
make plan-bootstrap-aws            # = make plan DIR=bootstrap/aws
# 버킷 이름이 다르면: make plan-bootstrap-aws AWS_STATE_BUCKET=<STATE_BUCKET>
```
- 3단 tfvars: Tier 1 `tfvars/common.tfvars`(레포, 공개 태그만) → Tier 2 `s3://<STATE_BUCKET>/tfvars/aws-common.tfvars` → Tier 3 `s3://<STATE_BUCKET>/tfvars/bootstrap-aws/terraform.tfvars`. Makefile이 Tier 2·3을 받아와 plan 후 `trap`으로 삭제합니다.
- `make plan`은 `-lock=false`로 잠금을 잡지 않습니다. **apply 타깃은 Makefile에 일부러 없습니다** — apply는 항상 사람이 직접.

### ⚠️ 주의사항
- **`prevent_destroy`**: KMS 키와 state 버킷은 `terraform destroy`가 실패하도록 막혀 있습니다. 해제하려면 코드 수정 + 팀 합의가 필요하며, 키 삭제 시 **state 복호화 불가**가 됩니다.
- **`common_variables.tf` 해시 동기화**: 수정 시 모든 루트·모듈 파일을 같이 바꾸고 `make check-common-vars`로 확인.
- **OIDC `sub` 패턴**: 레포 이름/조직을 바꾸면 `github_org`/`infra_repo_name`을 갱신하지 않는 한 CI plan이 `AccessDenied`로 실패합니다.
- **thumbprint**: GitHub 인증서 체인 변경 시 `github_oidc_thumbprints` 갱신 필요.
- 실제 계정 ID·버킷명·tfvars는 커밋 금지 (`<AWS_ACCOUNT_ID>`, `<STATE_BUCKET>` 등 플레이스홀더 사용).
