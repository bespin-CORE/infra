# `envs/gcp-prod`

- **담당:** CI/CD (루트 골격) / 각 모듈은 파트 담당 / **리뷰(부담당):** 네트워크·DR
- **적용 단계:** 1단계 이후 — `bootstrap/gcp` apply 뒤, 사람이 수동 apply
- **역할:** GCP Pilot Light DR 본 서비스 리소스(VPC·VPN·GKE·Cloud SQL·LB 등)를 `modules/gcp/*` 로 묶어 관리하는 루트
- **현재 상태:** `registry`·`vpc`·`vpn`·`iam`·`gke`·`db`·`traffic` 모듈 연결됨. (`gke` 와 `traffic` 앱 백엔드는 Phase 2 `enable_cluster_resources = true` 에서 활성화)

---

## 1. 루트 개요 & 목적

`bootstrap/gcp` 다음의 **두 번째 GCP 루트**이자 `envs/aws-prod` 의 GCP 대응판입니다.

| 항목 | 내용 |
|---|---|
| 관리 대상 | `modules/gcp/{registry,vpc,vpn,iam,gke,db,traffic}` 호출 (연결됨) |
| 관리하지 않는 것 | state 버킷·필수 API·GitHub WIF·CI plan SA (→ `bootstrap/gcp`), AWS 리소스 (aws provider 미선언) |
| 의존 관계 | `bootstrap/gcp` 의 state 버킷(backend)·API 활성화·WIF Pool(`registry` 모듈 입력) |
| 네이밍 | `module.naming`(`cloud = "gcp"`, `dr_role = "standby"`)으로 이름·라벨 일괄 생성 |

| `bootstrap/gcp` | `envs/gcp-prod` |
|---|---|
| 프로젝트당 최초 1회 | 서비스 변경 때마다 |
| 로컬 state → 원격 이관 | 처음부터 원격 state (`prefix = "envs/gcp-prod"`) |
| 리소스를 루트 `main.tf` 에 직접 작성 | 리소스는 `modules/gcp/*` 에, 루트는 호출만 |

## 2. 파일별 상세 설명

| 파일 | 한 줄 요약 |
|---|---|
| `versions.tf` | Terraform `>= 1.11`, `hashicorp/google ~> 8.9` (lock 8.12.0, 3플랫폼 해시) |
| `.terraform.lock.hcl` | provider 버전·해시 고정 (linux_amd64·windows_amd64·darwin_arm64) |
| `backend.tf` | `backend "gcs"` partial 설정 (`prefix = "envs/gcp-prod"`, bucket 은 init 시 주입) |
| `providers.tf` | `google` 프로바이더 + `default_labels`(`module.naming.default_labels`, 9개) |
| `common_variables.tf` | 모든 루트·모듈 공통 변수 11개 (해시 동일 유지, `bootstrap/gcp` 와 바이트 동일) |
| `variables.tf` | 이 루트 전용 입력 (공통 3개 + 모듈별 입력) |
| `main.tf` | naming 모듈 + 서비스 모듈(`registry`·`vpc`·`vpn`·`iam`·`gke`·`db`·`traffic`) 호출 |
| `monitoring-dashboard.tf` | VetCore GCP DR Cloud Monitoring 대시보드(`google_monitoring_dashboard.vetcore_dr`) |
| `outputs.tf` | 이름 접두사, 공통 라벨, Phase 값, 모듈 출력(`<모듈>_<출력>`) |
| `terraform.tfvars.example` | 2단 tfvars 값 예시 (실제 `terraform.tfvars` 커밋 금지) |

### `variables.tf`
| 변수 | 기본값 | 설명 |
|---|---|---|
| `gcp_project_id` | (없음, 필수) | 대상 프로젝트 ID. 실제 값은 2단 tfvars 에만 둠 |
| `gcp_region` | `asia-northeast3` | 배포 리전 (`bootstrap/gcp` 와 같아야 함) |
| `enable_cluster_resources` | `false` | 2-Phase 스위치. `make plan-gcp PHASE=1\|2` 가 `-var` 로 넘김 |
| `wif_pool_name` | (없음, 필수) | `bootstrap/gcp` 출력 `wif_pool_name` (`projects/<GCP_PROJECT_NUMBER>/locations/global/workloadIdentityPools/<pool_id>`). 2단 tfvars 에만 둠 |
| `github_org` | `bespin-CORE` | registry ci-push SA 가장 허용 조직 |
| `app_repo_name` | `app` | registry ci-push SA 가장 허용 레포 |

#### Cloud Monitoring 알림 (`alerts_` 접두사, `traffic_enable_uptime_check`)
| 변수 | 기본값 | 설명 |
|---|---|---|
| `alerts_critical_notification_channels` | `[]` | Critical 채널 ID 목록 → VPN 전체 터널 다운·DMS 복제 지연·DR 앱 Uptime 실패 |
| `alerts_warning_notification_channels` | `[]` | Warning 채널 ID 목록 → VPN 일부 터널 다운(이중화 저하) |
| `traffic_enable_uptime_check` | `false` | `dr.<domain>/healthz` Uptime Check. Pilot Light 대기 중에는 WEB 파드 0개라 503 → DR 전환 뒤 `true` |

- 형식: `projects/<GCP_PROJECT_ID>/notificationChannels/<번호>` (validation). 채널은 콘솔·gcloud 로 사람이 먼저 만들고 ID 만 버킷 2단 tfvars 에 넣습니다. 실제 ID 는 코드·`terraform.tfvars.example` 에 적지 않습니다.
- 기본값 `[]` 이면 알림 정책을 하나도 만들지 않습니다 → 기존 버킷 tfvars 로 CI 읽기 전용 plan 이 그대로 통과합니다.
- `monitoring.googleapis.com` API 는 `bootstrap/gcp` 가 이미 켜 둡니다 (여기서 다시 켜지 않음).
- 정책별 조건은 각 모듈 README (`modules/gcp/{vpn,db,traffic}`) 참고.

### `monitoring-dashboard.tf`
VetCore GCP DR 운영 대시보드 1개. Phase 1·2 모두 항상 생성되며 새 필수 tfvars 가 없습니다.

| 섹션 | 차트 (지표) |
|---|---|
| 1. DR 핵심 상태 — HA VPN & DB 복제 | 터널 연결 수 `vpn.googleapis.com/tunnel_established` (임계선 1·터널 수), 송수신 `network/received_bytes_count`·`sent_bytes_count`, DMS 복제 지연 `cloudsql.googleapis.com/database/mysql/replication/seconds_behind_master` (임계선 60s), 연결 수 `database/network/connections` |
| 2. Cloud SQL Standby 리소스 | `database/cpu/utilization`·`memory/utilization`·`disk/utilization` (임계선 80%) |
| 3. GKE 클러스터 · 앱 워크로드 (vetcore-prod) | `kubernetes.io/container/cpu/core_usage_time`·`container/memory/used_bytes` (namespace `vetcore-prod`), `node/cpu/allocatable_utilization`·`node/memory/allocatable_utilization` (non-evictable) |
| 4. GCP External HTTPS LB 트래픽 · 오류율 | `loadbalancing.googleapis.com/https/request_count` (`response_code_class` 별), `https/backend_latencies` P95 |

- 필터 값은 `var.gcp_project_id`·`var.gcp_region`·`module.db.instance_name`·`module.gke[*].cluster_name` 에서만 가져옵니다 (하드코딩 없음).
- Phase 1 은 GKE 가 없어 GKE 차트에 클러스터 조건이 빠지고 "No data" 로 보입니다. Phase 2 는 클러스터 이름 필터가 자동으로 붙습니다.
- DMS 꺼짐·터널 없음·Pilot Light 대기(파드 0개·LB 트래픽 없음) 상태에서도 차트는 빈 상태로 정상 표시됩니다.
- 타일 좌표는 `local.dashboard_sections` 순서로 자동 계산(헤더 폭 12 + 차트 폭 6 × 2열) → 차트를 추가할 때 좌표를 직접 적지 않습니다.
- 임계선은 시각 참고용입니다. 실제 알림은 `modules/gcp/{vpn,db,traffic}/monitoring.tf`.
- 콘솔에서 직접 고친 내용은 다음 apply 때 되돌아가므로 이 파일에 반영하세요.

### `main.tf`
- **`module "naming"`**: `cloud`·`dr_role` 은 조건식으로 항상 `gcp`·`standby`. 조건식을 쓰는 이유는 `common_variables.tf` 에 `tflint-ignore` 를 달 수 없어서, 변수를 참조해 `terraform_unused_declarations` 경고를 피하기 위함입니다 (`bootstrap/gcp` 와 같은 패턴).
- **`default_labels` 범위**: `module.naming.default_labels` 에는 `project`·`env`·`cloud`·`dr_role`·`team`·`owner`·`cost_center`·`managed_by`·`part` 9개가 들어갑니다. `part` 는 루트 기본값(`network`)이고, **`tier`·`lifecycle` 은 들어가지 않습니다.**
- **child module 책임**: 각 모듈은 리소스 `labels` 에 `tier`·`lifecycle`(`module.naming.tier_tags["<tier>"]`)과 모듈 `part` 를 직접 붙여야 합니다 (4절 라벨 규칙).

### `outputs.tf`
| 출력 | 용도 |
|---|---|
| `naming_prefix` | 이름 접두사(`<project>-gcp-<env>`) 확인 |
| `naming_default_labels` | 공통 라벨 9개 확인 |
| `enable_cluster_resources` | 현재 Phase 확인 |
| `registry_repository_id` | Artifact Registry 레포지토리 ID |
| `registry_repository_url` | 이미지 경로 접두사 → `bespin-CORE/app` CI 이미지 이름 |
| `registry_ci_push_sa_email` | `bespin-CORE/app` CI 가 WIF 로 가장할 SA |
| `monitoring_dashboard_id` | DR 대시보드 리소스 ID |
| `monitoring_dashboard_console_url` | DR 대시보드 콘솔 바로가기 (프로젝트 ID 포함 → PR·이슈에 붙이지 않음) |

> 모듈을 붙이면 출력은 `<모듈>_<출력>` 형식(예: `registry_repository_url`)으로 추가합니다.

## 3. 실행 흐름 & 주의사항

### 2단 tfvars 업로드 (최초 1회, 값이 바뀔 때마다)
```bash
cd infra/envs/gcp-prod
gcloud auth login                              # gcloud CLI 활성 계정 (state 버킷 쓰기 권한)
cp terraform.tfvars.example terraform.tfvars   # 값 채우기 (커밋 금지)
# 업로드가 성공해야만 로컬 tfvars 삭제 (실패 시 파일이 남으므로 원인 해결 후 재시도)
gcloud storage cp terraform.tfvars gs://<STATE_BUCKET>/tfvars/gcp-prod/terraform.tfvars && \
  rm -f terraform.tfvars
```
- 1단 `gs://<STATE_BUCKET>/tfvars/common.tfvars` 는 `bootstrap/gcp` 에서 이미 올린 것을 같이 씁니다.

### 읽기 전용 plan
```bash
cd infra
make plan-gcp PHASE=1     # enable_cluster_resources=false (클러스터 전 기반 리소스)
make plan-gcp PHASE=2     # enable_cluster_resources=true  (GKE 생성·NEG 연결 단계, 기본값)
# 버킷 이름이 다르면: make plan-gcp PHASE=1 GCP_STATE_BUCKET=<STATE_BUCKET>
```
- Makefile 이 2단 tfvars 를 받아 `-backend-config="bucket=..."` 로 init 한 뒤 `plan -lock=false` 를 실행하고, 받은 tfvars 는 `trap` 으로 삭제합니다.
- **apply 타깃은 Makefile 에 일부러 없습니다** — apply 는 항상 사람이 직접.

### Phase 2 첫 적용 순서 (GKE 생성 → GitOps 부트스트랩 → Traffic NEG 연결)
`module "gke"` 와 `module "traffic"` 의 앱 백엔드(`enable_app_backend`)는 모두 `var.enable_cluster_resources` 를 사용합니다. GKE 내부에 `vetcore-web` NEG 가 생기기 전에 전체 `PHASE=2` plan/apply 를 돌리면 `traffic` 의 NEG data source 조회가 실패하므로, **최초 Phase 2 전환 시 AWS 와 같이 2단계로 나누어 apply** 합니다.

```bash
# 1단계: GKE 클러스터·WI 바인딩만 먼저 생성 (버킷의 1·2단 tfvars 인자 포함)
terraform -chdir=envs/gcp-prod apply -var=enable_cluster_resources=true -target=module.gke -target=module.iam

# 2단계: GCP 관리 VM 에서 gitops platform/gcp/bootstrap-gke.sh 실행 (Argo CD + vetcore-web 배포 → NEG 자동 생성)

# 3단계: 전체 PHASE=2 plan 확인 후 전체 apply (module.traffic 앱 백엔드 ↔ vetcore-web NEG 연결)
make plan-gcp PHASE=2
```

### 단위 테스트 (mock provider, GCP 호출·자격 증명 없음)
```bash
terraform -chdir=envs/gcp-prod init -backend=false && terraform -chdir=envs/gcp-prod test      # tests/gcp_alerting.tftest.hcl (VPN·DB 알림), tests/monitoring_dashboard.tftest.hcl (대시보드 Phase 1·2·타일 좌표)
terraform -chdir=modules/gcp/traffic init -backend=false && terraform -chdir=modules/gcp/traffic test  # tests/uptime_alerting.tftest.hcl
```

### ⚠️ 주의사항
- **`common_variables.tf` 해시 동기화**: 수정 시 모든 루트·모듈 파일을 같이 바꾸고 `make check-common-vars` 로 확인.
- **provider 버전**: `bootstrap/gcp` 와 같은 `~> 8.9` 를 유지. lock 갱신 시 3플랫폼 모두 포함:
  `terraform -chdir=envs/gcp-prod providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64`
- 실제 프로젝트 ID·버킷명·tfvars 는 커밋 금지 (`<GCP_PROJECT_ID>`, `<STATE_BUCKET>` 플레이스홀더 사용).

## 4. 모듈 연결 가이드

| 모듈 | `tier` | `part` | 비고 |
|---|---|---|---|
| `modules/gcp/registry` | `cmn` | `cicd` | ✅ 연결됨 (`module "registry"`). `wif_pool_name` = `bootstrap/gcp` 출력. 레포지토리 `prevent_destroy = true` |
| `modules/gcp/vpc` | `cmn` | `network` | |
| `modules/gcp/vpn` | `cmn` | `network` | `vpc` 출력 사용 |
| `modules/gcp/iam` | `cmn` | `k8s` | ✅ 연결됨 (`module "iam"`). Phase 2 에서 GKE WI 바인딩 |
| `modules/gcp/gke` | `app` | `k8s` | ✅ 연결됨 (`module "gke"`). `vpc`·`iam` 출력 사용, Phase 2 생성 |
| `modules/gcp/db` | `db` | `data` | `vpc` 출력 사용 |
| `modules/gcp/traffic` | `web` | `network` | 클러스터 의존 리소스는 `enable_cluster_resources` 로 감쌈 |

### 리소스 라벨 규칙 (`part` 비용 집계)
루트 provider `default_labels` 에는 `part = "network"`(루트 기본값)가 들어갑니다. 모듈이 리소스에 `tier_tags` 만 붙이면 `part` 키가 없으므로 provider 값이 그대로 붙어, **registry·iam·gke·db 리소스도 `cicd`·`k8s`·`data` 대신 모두 `network` 로 비용 집계**됩니다.

그래서 모듈 안 리소스는 아래처럼 `part` 를 명시합니다. 리소스 `labels` 와 provider `default_labels` 의 키가 겹치면 **리소스 `labels` 값이 우선**하므로 모듈 `part` 로 덮어써집니다.

```hcl
labels = merge(module.naming.tier_tags["<tier>"], { part = var.part })
# 예: registry → merge(module.naming.tier_tags["cmn"], { part = var.part })  # part = "cicd"
```

모듈을 붙일 때 지킬 것:
1. 모듈 폴더에도 같은 `common_variables.tf` 를 두고, 모듈 `versions.tf` 는 `google ~> 8.9`.
2. 모듈 안 naming 호출에도 `tier`·`part` 를 넘겨 tflint 미사용 변수 경고를 피하고, 리소스 `labels` 는 위 규칙(`merge(tier_tags, { part = var.part })`)을 따름.
3. 루트 호출 예시는 `main.tf` 의 [모듈 연결 위치] 주석 참고.
4. `make check` 통과 후 `make plan-gcp PHASE=1` 로 destroy·replace 가 없는지 확인.
