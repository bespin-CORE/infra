# `bootstrap/gcp`

- **담당:** CI/CD / **리뷰(부담당):** 네트워크·DR
- **적용 단계:** 0단계(①) — GCP 프로젝트당 **최초 1회**, 사람이 수동 apply
- **역할:** 필수 API 14개 활성화, Terraform 원격 state GCS 버킷, GitHub Actions Workload Identity Federation(WIF) Pool·Provider, 읽기 전용 PR plan 서비스 계정
- **참고:** 최초 1회는 로컬 state로 생성한 뒤 사람이 `backend.tf` 주석을 해제해 원격 state로 이관합니다.

---

## 1. 루트 개요 & 목적

VetCore 멀티클라우드(AWS Primary / GCP Pilot Light DR) 인프라에서 **GCP 쪽 모든 Terraform 루트가 기대는 토대**를 만드는 루트입니다. `bootstrap/aws`의 GCP 대응판입니다.

| 항목 | 내용 |
|---|---|
| 관리 대상 | 필수 API 14개, state GCS 버킷(버전 관리·균일 접근·퍼블릭 접근 차단·수명주기), GitHub WIF Pool·Provider, 읽기 전용 CI plan SA(+`roles/viewer`, state 버킷 `objectViewer`) |
| 관리하지 않는 것 | VPC·GKE·Cloud SQL 등 본 서비스 리소스 (→ `envs/gcp-prod`), `bespin-CORE/app`의 ci-push SA |
| 실행 시점 | 프로젝트 최초 세팅 시 1회. 이후에는 API 추가, 허용 레포 변경 등 드문 경우에만 재적용 |
| 의존 관계 | 이 루트의 산출물(state 버킷·API)이 있어야 `envs/gcp-prod`의 `backend "gcs"`와 리소스 생성이 동작함 |
| 네이밍 | `module.naming`(`cloud = "gcp"`, `dr_role = "standby"`)으로 이름·라벨 일괄 생성 |

| AWS (`bootstrap/aws`) | GCP (`bootstrap/gcp`) |
|---|---|
| S3 버킷 + `use_lockfile` | GCS 버킷 (네이티브 잠금) |
| SSE-S3(AES256) | Google 관리형 키 기본 암호화 |
| 퍼블릭 액세스 4종 차단 + TLS 강제 정책 | `public_access_prevention = "enforced"` + 균일 접근 (GCS API는 HTTPS 전용) |
| GitHub OIDC 공급자 | WIF Pool + Provider |
| CI plan IAM 역할 + `ReadOnlyAccess` + state 읽기 인라인 정책 | CI plan SA + `roles/viewer` + 버킷 `roles/storage.objectViewer` |

## 2. 파일별 상세 설명

| 파일 | 한 줄 요약 |
|---|---|
| `versions.tf` | Terraform `>= 1.11`, `hashicorp/google ~> 8.9` 고정 (lock 8.12.0) |
| `backend.tf` | `backend "gcs"` partial 설정 (`prefix = "bootstrap/gcp"`, bucket은 init 시 주입) |
| `providers.tf` | `google` 프로바이더 + `default_labels`(`module.naming.default_labels`, 9개) |
| `common_variables.tf` | 모든 루트·모듈 공통 변수 11개 (해시 동일 유지) |
| `variables.tf` | 이 루트 전용 입력 8개 |
| `main.tf` | naming 모듈 + API/GCS/WIF/SA/IAM 리소스 전부 (CMEK 미사용) |
| `outputs.tf` | state 버킷명, WIF Pool·Provider 이름, CI plan SA 이메일 |

> 같은 폴더의 `terraform.tfvars.example`은 `.tf`가 아니며, 값 예시(`gcp_project_id`, `gcp_region`, `state_bucket_suffix`, `github_org`, `infra_repo_name`)만 담습니다. 실제 `terraform.tfvars`는 커밋 금지.

### `versions.tf`
- **내용:** `required_version = ">= 1.11"`, `google ~> 8.9` (`.terraform.lock.hcl` 8.12.0, linux_amd64·windows_amd64·darwin_arm64 해시).
- **역할:** 팀원·CI가 같은 Terraform/프로바이더 버전을 쓰게 강제.
- **왜:** 팀 표준 1.11 이상(레포 `.terraform-version` 1.15.8). 8.9 이상 8.x 메이저로 고정(마이너 업데이트만 허용). `envs/gcp-prod`도 같은 메이저로 맞출 것.

### `backend.tf`
- **내용:** `backend "gcs"` { `prefix = "bootstrap/gcp"` }. **`bucket`은 비워 둠.**
- **역할:** 이 루트 자신의 state를 (자기가 만든) GCS 버킷의 `bootstrap/gcp/default.tfstate`에 저장.
- **왜:**
  - **Partial Backend:** 버킷 이름은 프로젝트·충돌 여부(`state_bucket_suffix`)에 따라 달라지므로 `terraform init -backend-config="bucket=<STATE_BUCKET>"`로 주입합니다.
  - **닭-달걀 문제:** 최초 1회는 `backend` 블록을 **임시 주석 처리 → 로컬 state로 apply → 주석 원복 → `-migrate-state`로 이관** 순서를 따릅니다.
  - **잠금·암호화:** GCS backend는 별도 설정 없이 잠금 파일(`default.tflock`)을 쓰고, 저장 데이터는 Google 관리형 키로 기본 암호화됩니다.

### `providers.tf`
- **내용:** `provider "google"` { `project = var.gcp_project_id`, `region = var.gcp_region`, `default_labels = module.naming.default_labels` }.
- **역할:** 라벨을 지원하는 모든 리소스에 공통 라벨 9개를 자동 부여. 나머지 `tier`·`lifecycle`은 `main.tf`에서 `module.naming.tier_tags["cmn"]`으로 붙여 11개를 채움.
- **왜:** tflint 태그 규칙(`aws_resource_missing_tags`)은 AWS 전용이라 GCP는 module 출력값을 그대로 써도 되고, naming 모듈이 라벨 규칙(소문자)에 맞게 `lower()` 처리한 값을 재사용할 수 있음.

### `common_variables.tf`
- **내용:** 필수 태그·라벨 11개의 값 — `project`, `env`, `cloud`, `dr_role`, `team`, `owner`, `cost_center`, `managed_by`, `tier`, `lifecycle_tag`, `part`.
- **왜:** 모든 루트·child module·`modules/naming`이 **바이트 단위로 동일한 파일**을 공유합니다. `make check-common-vars`가 sha256 해시를 비교하므로, **한 곳을 고치면 반드시 모든 `common_variables.tf`에 똑같이 복사**해야 합니다.
- **참고:** 이 루트는 `cloud`·`dr_role`을 항상 `gcp`·`standby`로 고정합니다(기본값은 AWS 기준 `aws`·`primary`). `main.tf`의 조건식은 tflint 미사용 변수 경고를 피하기 위한 것으로 결과는 항상 고정값입니다.

### `variables.tf`
| 변수 | 기본값 | 설명 |
|---|---|---|
| `gcp_project_id` | (없음, 필수) | 대상 프로젝트 ID. 실제 값은 2단 tfvars에만 둠 |
| `gcp_region` | `asia-northeast3` | 배포 리전·state 버킷 위치 |
| `state_bucket_suffix` | `""` | GCS 버킷명은 전역 유일 → 충돌 시에만 접미사 부여 |
| `github_org` | `bespin-CORE` | WIF 신뢰 대상 GitHub 조직 |
| `github_org_id` | `327725381` | WIF 조건용 조직 불변 숫자 ID (`gh api orgs/bespin-CORE --jq .id`) |
| `infra_repo_name` | `infra` | 읽기 전용 plan SA를 가장할 수 있는 인프라 레포 |
| `tfstate_noncurrent_retention_days` | `90` | 이전(ARCHIVED) 버전 보관 일수 |
| `abort_incomplete_multipart_days` | `7` | 미완료 멀티파트 업로드 정리 일수 |

### `main.tf`
1. **`module "naming"`** (`../../modules/naming`, `cloud = "gcp"`, `dr_role = "standby"`): `names.tfstate_gcs`, `names.gcp_wif_pool`, `names.gcp_wif_github`, `names.gcp_sa_ci_plan`, `default_labels`, `tier_tags` 제공.
2. **`locals.state_bucket_name`**: suffix가 있으면 `<기본명>-<suffix>`.
3. **`google_project_service.apis`** (14개, `disable_on_destroy = false`): `artifactregistry`, `certificatemanager`, `cloudresourcemanager`, `compute`, `container`, `datamigration`, `iam`, `iamcredentials`, `iap`, `monitoring`, `secretmanager`, `servicenetworking`, `sqladmin`, `sts`. 코드에서 지워도 API를 끄지 않아 다른 루트 장애를 막음.
4. **GCS state 버킷** `google_storage_bucket.tfstate`: 리전 버킷, `uniform_bucket_level_access`, `public_access_prevention = "enforced"`, `force_destroy = false`, **`prevent_destroy = true`**, 버전 관리, 라벨 `tier_tags["cmn"]`, 수명주기 2개(ARCHIVED 버전 `Delete` / `AbortIncompleteMultipartUpload`).
5. **WIF Pool·Provider**: 발급자 `https://token.actions.githubusercontent.com`, 매핑 `google.subject`·`attribute.repository`·`attribute.ref`·`attribute.actor`·`attribute.repository_owner_id`, 조건 `assertion.repository_owner_id == '<github_org_id>'`.
   - **이름 대신 불변 숫자 ID**: 조직 이름이 바뀌거나 옛 이름을 제3자가 재등록해도 ID는 재사용되지 않으므로 다른 조직 토큰이 Pool에 들어올 수 없음.
   - **조직 단위 조건은 의도된 설계**: `bespin-CORE/app`의 `ci-push` SA도 같은 Pool·Provider를 공유하기 위함. **레포 단위 제한은 각 SA의 `roles/iam.workloadIdentityUser` 바인딩**에서 따로 겁니다.
6. **CI plan SA** `google_service_account.ci_plan` (키 발급 없음):
   - `roles/viewer` (프로젝트): plan의 리소스 조회용, 쓰기 권한 없음
   - `roles/iam.securityReviewer` (프로젝트): `roles/viewer`에 없는 `storage.buckets.getIamPolicy` 등 IAM 정책 **읽기** 권한. `.github/workflows/plan.yml`·`drift.yml`이 이 루트의 IAM 바인딩(`ci_plan_state_read` 등)을 refresh하려면 필요. 쓰기 권한 없음
   - `roles/storage.objectViewer` (state 버킷 한정): **`roles/viewer`에는 `storage.objects.get`이 없어** 이 바인딩이 없으면 `plan.yml`/`drift.yml`이 2단 tfvars를 받거나 state를 읽지 못함. 쓰기 권한이 없으므로 사람이 잡은 잠금 파일도 건드리지 못함
   - `roles/iam.workloadIdentityUser` (SA): `principalSet://iam.googleapis.com/<pool>/attribute.repository/<org>/<repo>`만 가장 허용
- **왜:** 거버넌스 1.2·3.5 — CI는 **plan만**, apply는 사람이 수동. state 버킷은 실수로 지워지면 전체 인프라 추적이 끊기므로 `prevent_destroy`로 보호.

### `outputs.tf`
| 출력 | 용도 |
|---|---|
| `state_bucket_name` | 다른 GCP 루트 `-backend-config="bucket=..."`, Makefile `GCP_STATE_BUCKET`, 레포 변수 `GCP_STATE_BUCKET` |
| `wif_pool_name` | 다른 SA(예: app 레포 ci-push SA)의 `principalSet` 바인딩 참조 |
| `wif_provider_name` | 레포 변수 `GCP_WIF_PROVIDER` (`google-github-actions/auth`의 `workload_identity_provider`) |
| `ci_plan_sa_email` | 레포 변수 `GCP_CI_PLAN_SA_EMAIL` (`google-github-actions/auth`의 `service_account`) |

## 3. 실행 흐름 & 주의사항

### 최초 1회 (로컬 state → 원격 이관)
```bash
cd infra/bootstrap/gcp
gcloud auth application-default login       # 프로젝트 Owner 권한 계정
# 1) backend.tf 의 terraform { backend "gcs" {...} } 블록을 임시 주석 처리
cp terraform.tfvars.example terraform.tfvars  # 값 채우기 (커밋 금지)
# common.tfvars 는 1단 공통 tfvars (팀 보관본에서 복사)
terraform init
terraform plan  -var-file=common.tfvars -var-file=terraform.tfvars
terraform apply -var-file=common.tfvars -var-file=terraform.tfvars
# 2) gcloud CLI 계정 로그인 (application-default login 은 ADC 만 설정하고 gcloud CLI 활성 계정은 바꾸지 않음)
gcloud auth login
# 3) 주석 원복 후 원격 state로 이관 → 검증 → 로컬 state 정리를 한 체인(&&)으로 실행
#    - 백업·이관·state 조회·원격 객체 확인 중 하나라도 실패하면 rm 까지 도달하지 않음
#    - 실패 시 로컬 terraform.tfstate 와 /tmp/bootstrap-gcp.tfstate.bak 이 그대로 남으므로 원인 해결 후 재시도
cp terraform.tfstate /tmp/bootstrap-gcp.tfstate.bak && \
  terraform init -migrate-state -backend-config="bucket=<STATE_BUCKET>" && \
  terraform state list && \
  gcloud storage ls gs://<STATE_BUCKET>/bootstrap/gcp/default.tfstate && \
  rm -f terraform.tfstate terraform.tfstate.backup /tmp/bootstrap-gcp.tfstate.bak
# 4) 2단 tfvars를 버킷에 업로드 — 두 업로드가 모두 성공해야만 로컬 tfvars 삭제
gcloud storage cp common.tfvars    gs://<STATE_BUCKET>/tfvars/common.tfvars && \
  gcloud storage cp terraform.tfvars gs://<STATE_BUCKET>/tfvars/bootstrap-gcp/terraform.tfvars && \
  rm -f common.tfvars terraform.tfvars
```

### GitHub Repository Variables 등록 (`bespin-CORE/infra` → Settings → Variables)
| 변수 | 값 (`terraform output`) |
|---|---|
| `GCP_STATE_BUCKET` | `state_bucket_name` |
| `GCP_WIF_PROVIDER` | `wif_provider_name` |
| `GCP_CI_PLAN_SA_EMAIL` | `ci_plan_sa_email` |

> 값을 PR·이슈·커밋에 붙여 넣지 않습니다(public 레포).

### `default` VPC·방화벽 정리 (apply 직후 1회)
`compute.googleapis.com`을 처음 켜면 프로젝트에 `default` VPC와 `0.0.0.0/0` 허용 방화벽 규칙(`default-allow-ssh`, `default-allow-rdp`, `default-allow-icmp`, `default-allow-internal`)이 자동 생성될 수 있습니다. 이 루트는 해당 VPC를 관리하지 않으므로 사람이 삭제합니다.
```bash
gcloud compute firewall-rules list --filter="network=default" --project=<GCP_PROJECT_ID>
gcloud compute firewall-rules delete default-allow-ssh default-allow-rdp default-allow-icmp default-allow-internal --project=<GCP_PROJECT_ID>
gcloud compute networks delete default --project=<GCP_PROJECT_ID>
```
(조직 정책 `compute.skipDefaultNetworkCreation`이 켜져 있으면 생성되지 않으므로 건너뜁니다.)

### 이후 (읽기 전용 plan)
```bash
cd infra
make plan-bootstrap-gcp            # = make plan DIR=bootstrap/gcp
# 버킷 이름이 다르면: make plan-bootstrap-gcp GCP_STATE_BUCKET=<STATE_BUCKET>
```
- 2단 tfvars: 1단 `gs://<STATE_BUCKET>/tfvars/common.tfvars` → 2단 `gs://<STATE_BUCKET>/tfvars/bootstrap-gcp/terraform.tfvars`. Makefile이 받아와 plan 후 `trap`으로 삭제합니다.
- `make plan`은 `-lock=false`로 잠금을 잡지 않습니다. **apply 타깃은 Makefile에 일부러 없습니다** — apply는 항상 사람이 직접.

### ⚠️ 주의사항
- **`prevent_destroy`**: state 버킷은 `terraform destroy`가 실패하도록 막혀 있습니다. 해제하려면 코드 수정 + 팀 합의가 필요합니다.
- **WIF ID 재사용 불가**: Pool·Provider는 삭제 후 30일간 같은 ID로 다시 만들 수 없습니다. 이름(naming 모듈) 변경은 신중히.
- **`common_variables.tf` 해시 동기화**: 수정 시 모든 루트·모듈 파일을 같이 바꾸고 `make check-common-vars`로 확인.
- **허용 레포 변경**: 조직/레포 이름이 바뀌면 `github_org`/`infra_repo_name`을 갱신하지 않는 한 CI plan이 WIF 인증 단계에서 실패합니다.
- 실제 프로젝트 ID·버킷명·SA 이메일·tfvars는 커밋 금지 (`<GCP_PROJECT_ID>`, `<STATE_BUCKET>` 등 플레이스홀더 사용).
