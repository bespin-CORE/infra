# modules/aws/registry

컨테이너 이미지 레지스트리(ECR)와 GitHub Actions가 이미지를 push할 때 쓰는 IAM 역할을 만드는 모듈입니다. 담당은 ⑤ CI/CD이고, 태그는 `tier = cmn`, `part = cicd`입니다.

## 만드는 것

| 리소스 | 이름 | 설명 |
| --- | --- | --- |
| `aws_ecr_repository.this["web"]` | `vetcore/web` | 프론트엔드 이미지. IMMUTABLE, push 때 스캔, AES256 |
| `aws_ecr_repository.this["was"]` | `vetcore/was` | 백엔드 API 이미지. 설정은 web과 같음 |
| `aws_ecr_lifecycle_policy.this[*]` | - | 태그 없는 이미지는 7일 뒤 삭제, 태그 이미지는 최신 20개만 보관 |
| `aws_iam_role.ci_push` | `vetcore-aws-prod-sec-cmn-iam-ci-push` | `bespin-CORE/app`의 `main` 브랜치 워크플로만 OIDC로 맡을 수 있는 역할 |
| `aws_iam_role_policy.ci_push` | `...-ci-push-ecr` | `ecr:GetAuthorizationToken`(리소스 `*`, AWS 제약) + 레포 2개 ARN에만 push/pull |

## 왜 이렇게 했나

- **keyless(OIDC)**: 장기 액세스 키를 GitHub 시크릿에 두지 않습니다. 계정당 1개인 OIDC 공급자는 `bootstrap/aws`가 만들고, 이 모듈은 `data "aws_iam_openid_connect_provider"`로 URL을 조회해서 씁니다. `terraform_remote_state`를 쓰지 않으므로 bootstrap state에 의존하지 않습니다. 필요하면 `github_oidc_provider_arn` 변수로 ARN을 직접 넘길 수 있습니다.
- **main 브랜치만 허용**: PR, 포크, 다른 브랜치가 운영 레지스트리에 이미지를 올리지 못하게 막습니다. 레포 설정에서 불변(immutable) OIDC subject를 켠 경우의 형식(`repo:<org>@<id>/<repo>@<id>:...`)도 함께 허용합니다(`bootstrap/aws` ci_plan과 같은 방식).
- **IMMUTABLE 태그**: 한 번 배포한 태그가 가리키는 이미지가 바뀌지 않아야 GitOps 롤백을 재현할 수 있습니다. 그래서 CI는 `latest` 대신 커밋 SHA 같은 고유 태그를 써야 합니다.
- **force_delete = false**: 이미지가 남아 있는 레포는 삭제가 거부됩니다. 운영 이미지를 실수로 지우는 일을 막기 위해서입니다.
- **삭제 권한 없음**: CI 역할에는 `BatchDeleteImage`가 없습니다. 이미지 정리는 수명주기 정책이 맡습니다.

## 입력 변수 (모두 기본값이 있음)

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `github_oidc_provider_arn` | `null` | null이면 URL로 공급자를 조회 |
| `github_org` / `app_repo_name` / `allowed_branch` | `bespin-CORE` / `app` / `main` | 신뢰할 OIDC sub |
| `keep_tagged_images` | `20` | 보관할 태그 이미지 수 |
| `untagged_expire_days` | `7` | 태그 없는 이미지를 지우기까지의 일수 |

공통 태그 11개는 `common_variables.tf`로 받습니다.

## 출력

`repository_urls`, `repository_arns`, `repository_names`(키는 `web`·`was`), `ci_push_role_arn`, `ci_push_role_name`. 루트(`envs/aws-prod`)에서는 `registry_*`로 다시 내보냅니다.

앱 레포 CI에서는 `ci_push_role_arn`을 GitHub 변수(예: `AWS_CI_PUSH_ROLE_ARN`)로 두고 `aws-actions/configure-aws-credentials`의 `role-to-assume`으로 씁니다. 워크플로에는 `permissions: id-token: write`가 필요합니다.

## 파일 구성

| 파일 | 역할 |
| --- | --- |
| `versions.tf` | Terraform·aws provider 버전 제약 (provider 블록 없음) |
| `common_variables.tf` | 공통 태그 11개 변수. 다른 루트·모듈과 바이트 단위로 같아야 함 (`make check-common-vars`) |
| `variables.tf` | 모듈 전용 입력 (OIDC 공급자, 신뢰 레포·브랜치, 수명주기 값) |
| `locals.tf` | naming 모듈 호출, 레포 이름 맵, OIDC sub 목록, 공통 태그 |
| `main.tf` | ECR 레포·수명주기 정책, OIDC 조회, ci_push 역할·신뢰 정책·최소 권한 정책 |
| `outputs.tf` | 레포 URL·ARN·이름, ci_push 역할 ARN·이름 |
| `README.md` | 이 문서 |

## 주의

- 처음 apply하기 전에 `bootstrap/aws`가 적용되어 OIDC 공급자가 계정에 있어야 합니다. 없으면 plan 단계의 data 조회가 실패합니다.
- 이 모듈은 Phase 1에서도 항상 생성됩니다. 클러스터와 관계없이 이미지를 먼저 올려 둘 수 있게 하기 위해서입니다.
