# modules/gcp/registry

GCP DR(대기) 사이트(서울 `asia-northeast3`)의 **컨테이너 이미지 저장소(Artifact Registry)** 와
`bespin-CORE/app` CI 가 이미지를 push 할 때 쓰는 **ci-push 서비스 계정(WIF 전용)** 을 만듭니다. CI/CD 담당 (`tier = cmn`, `part = cicd`).
`envs/gcp-prod` 에서 `module "registry"` 로 호출합니다 (이 폴더에서 직접 `init/apply` 하지 않음).

## 1. 만드는 것

| 구분 | 리소스 | 이름 (`modules/naming`) |
| --- | --- | --- |
| 이미지 저장소 | `google_artifact_registry_repository.this` (`DOCKER`, 태그 불변, 정리 정책, `prevent_destroy`) | `names.gcp_ar_repo` (`<project>-gcp-<env>-pri-cmn-ar`) |
| CI SA | `google_service_account.ci_push` (키 없음) | `names.gcp_sa_ci_push` (`<project>-<env>-ci-push`) |
| push 권한 | `google_artifact_registry_repository_iam_member.ci_push_writer` — 이 레포에만 `roles/artifactregistry.writer` | — |
| 가장 권한 | `google_service_account_iam_member.ci_push_wif` — `<github_org>/<app_repo_name>` 워크플로만 `roles/iam.workloadIdentityUser` | — |

WIF Pool·Provider 와 infra 용 ci-plan SA 는 `bootstrap/gcp`, GKE 노드의 이미지 pull 권한은 `modules/gcp/iam` 에서 다룹니다.

## 2. 파일별 설명

| 파일 | 내용 |
| --- | --- |
| `versions.tf` | Terraform `>= 1.11`, `hashicorp/google ~> 8.9`. **provider 블록 없음** (루트 `envs/gcp-prod` 소유) |
| `common_variables.tf` | 공통 라벨 변수 11개. `bootstrap/gcp/common_variables.tf` 와 바이트 동일 (`make check-common-vars`) |
| `variables.tf` | 모듈 입력 6개 (아래 표) |
| `locals.tf` | `module "naming"` 호출(`cloud`·`dr_role` 은 조건식으로 `gcp`·`standby` 고정) + `local.labels` |
| `main.tf` | 레포지토리·SA·IAM 바인딩 2개 |
| `outputs.tf` | `repository_id`·`repository_name`·`repository_url`·`ci_push_sa_email` |

### 입력 (`variables.tf`)

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `gcp_project_id` | (필수) | 대상 프로젝트 ID |
| `gcp_region` | `asia-northeast3` | 레포 위치. 이미지 URL 접두사(`<region>-docker.pkg.dev`)도 결정 |
| `wif_pool_name` | (필수) | `bootstrap/gcp` 출력 `wif_pool_name` (`projects/<GCP_PROJECT_NUMBER>/locations/global/workloadIdentityPools/<pool_id>`). 형식 검증 있음 |
| `github_org` | `bespin-CORE` | 가장 허용 조직 |
| `app_repo_name` | `app` | 가장 허용 레포 |
| `keep_image_count` | `20` | 이미지(패키지)별 보존할 최신 버전 수 (1 이상) |

### 라벨
`labels = merge(module.naming.tier_tags["cmn"], { part = var.part })` — 루트 provider `default_labels` 의 `part = "network"` 를
리소스 라벨 `part = "cicd"` 로 덮어써 OpsNow 비용이 `cicd` 로 집계되게 합니다 (PR #40 라벨 규칙, `envs/gcp-prod/README.md` 4절).
SA·IAM 바인딩은 라벨을 지원하지 않아 붙이지 않습니다.

## 3. 정리 정책 (`cleanup_policies` KEEP + DELETE)

| id | action | 조건 | 의미 |
| --- | --- | --- | --- |
| `delete-old-versions` | `DELETE` | `tag_state = "ANY"` | 태그 유무와 관계없이 모든 버전을 삭제 후보로 지정 |
| `keep-recent-versions` | `KEEP` | `most_recent_versions.keep_count = var.keep_image_count` | 패키지별 최신 N개는 항상 보존 |

- Artifact Registry 는 **KEEP 이 DELETE 보다 우선**하므로 결과적으로 "패키지별 최신 N개만 남기고 나머지 삭제" 가 됩니다.
- `cleanup_policy_dry_run = false` → 실제로 삭제합니다. 정리는 GCP 가 주기적으로(즉시 아님) 실행합니다.
- `keep_image_count` 를 줄이면 다음 정리 주기에 초과분이 지워지므로, **롤백에 쓸 수 있는 이미지 수가 줄어듭니다.** 값은 루트 `registry_keep_image_count` 로 바꿉니다.
- 처음 적용 전 동작을 확인하고 싶으면 임시로 `cleanup_policy_dry_run = true` 로 plan/apply 후 Cloud Logging 의 dry-run 로그를 확인합니다.

## 4. 삭제 보호 (`prevent_destroy = true`)

GCP Artifact Registry 에는 S3 `force_destroy = false` 처럼 "이미지가 남아 있으면 삭제 거부" 하는 옵션이 없어, destroy 하면 **저장된 이미지까지 즉시 삭제**됩니다.
DR 전환 시 GKE 가 띄울 이미지가 사라지는 것을 막기 위해 소유자 승인 하에 `lifecycle { prevent_destroy = true }` 를 걸었습니다.

- 이름 변경(`repository_id`)·`location`·`format` 변경처럼 **교체(replace)가 필요한 변경도 plan 단계에서 에러**로 막힙니다. 의도된 동작입니다.
- 정말 지워야 할 때 (안전한 제거 절차):
  1. 팀 채널에 공지하고 필요한 이미지를 다른 레포로 복사(`gcloud artifacts docker images` / `crane copy`)해 백업합니다.
  2. 별도 PR 에서 `main.tf` 의 `prevent_destroy = true` 를 `false` 로 바꾸고(이유 명시), 리뷰·추가 승인을 받습니다.
  3. `make plan-gcp` 로 destroy 대상이 레포지토리(및 의도한 리소스)뿐인지 확인한 뒤, 작성자가 수동 apply 합니다.
  4. 삭제 후 같은 PR 또는 후속 PR 에서 `prevent_destroy = true` 를 되돌리거나 모듈 호출을 제거합니다.

## 5. `bespin-CORE/app` CI 연동

| 루트 출력 (`envs/gcp-prod`) | app CI 에서 쓰는 곳 |
| --- | --- |
| `registry_ci_push_sa_email` | `google-github-actions/auth` 의 `service_account` |
| `registry_repository_url` | 이미지 이름 접두사 → `<repository_url>/<image>:<tag>` |
| (`bootstrap/gcp`) `wif_provider_name` | `google-github-actions/auth` 의 `workload_identity_provider` |

```yaml
# bespin-CORE/app .github/workflows 예시 (값은 GitHub Variables 에 저장, 코드에 직접 쓰지 않음)
permissions:
  id-token: write   # WIF OIDC 토큰 발급에 필요
  contents: read
steps:
  - uses: google-github-actions/auth@v2
    with:
      workload_identity_provider: ${{ vars.GCP_WIF_PROVIDER }}
      service_account: ${{ vars.GCP_CI_PUSH_SA }}
  - run: gcloud auth configure-docker asia-northeast3-docker.pkg.dev --quiet
  - run: docker push ${{ vars.GCP_AR_REPO_URL }}/<image>:${{ github.sha }}
```

- 태그가 불변(`immutable_tags = true`)이므로 `latest` 처럼 재사용하는 태그는 두 번째 push 부터 실패합니다 → 커밋 SHA 등 고유 태그를 씁니다.
- 가장 허용은 `attribute.repository = <github_org>/<app_repo_name>` 한 레포뿐입니다. 레포 이름이 바뀌면 루트 `app_repo_name` 을 바꿔야 합니다.
- 실제 SA 이메일·URL 에는 프로젝트 ID 가 들어가므로 PR·이슈에 붙이지 않습니다 (public 레포).
