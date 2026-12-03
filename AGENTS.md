# AGENTS.md (infra 레포)

AI 도구(Claude Code, Codex, Cursor, Copilot 등)가 읽는 infra 레포지토리(`bespin-CORE/infra`) 표준 규칙입니다.
각 레포지토리 루트에 `AGENTS.md`라는 이름으로 배치하여 사용하며, `CLAUDE.md`에는 `@AGENTS.md` 한 줄만 유지합니다.
- 구성: 공통 규칙(A1~A12) + infra 레포 세부 규칙(B3).
- 기준: 2026-11-30 확정안 (**4개 루트(`bootstrap/aws`, `bootstrap/gcp`, `envs/aws-prod`, `envs/gcp-prod`) + 18개 Child Module(`aws` 10·`gcp` 7·`naming` 1) + EKS(`eks`/`iam`/`pod-identity`)·GKE(`gke`) Terraform 관리 + Internal ALB HTTPS `443` 단독/VPC Origin `https-only` + AWS EKS Prometheus Agent·VictoriaMetrics·Grafana / GCP Cloud Monitoring**). DR은 **Pilot Light**(AWS 메인 운영, GCP는 Cloud SQL Enterprise + DMS CDC 복제 + GKE Standard 시스템 노드풀(Argo CD·ESO만 경량 상시)/앱 노드 0대 대기)를 채택합니다.

---

# 공통

## A1. 프로젝트 개요

- **시스템 정의**: VetCore는 Spring PetClinic 기반 동물병원 희귀질환 특화 진료 예약 및 DR 플랫폼입니다. AWS 서울 리전(`ap-northeast-2`)이 주(Primary), GCP 서울 리전(`asia-northeast3`)이 DR Standby인 멀티클라우드 액티브-스탠바이(Pilot Light) 아키텍처를 채택합니다.
- **레포지토리 3개 분리 체제**:
  - `app` (`bespin-CORE/app`): Spring Boot 소스, SQL 초기화 스크립트(`schema.sql`·`data.sql`), WEB Nginx Dockerfile, 빌드 명세. (Terraform 및 K8s 매니페스트 제외)
  - `gitops` (`bespin-CORE/gitops`): Kustomize base·overlay(`aws-prod`, `gcp-prod`), Argo CD app-of-apps, ExternalSecret, 복귀용 1회 덤프·복원 CronJob(`suspend: true`), GKE 주 1회 점검 CronJob. (인프라 리소스, 앱 코드 제외)
  - `infra` (`bespin-CORE/infra`): Terraform IaC(`bootstrap/`, `envs/`, `modules/`), tfvars 예시, `plan`/`drift` CI, Makefile. (실제 tfvars, state, plan 파일 제외)
- **문서 원본 위치 (SSOT)**:
  - 이슈 및 일정: GitHub Projects `CORE-Final`
  - 의사결정·회의록·런북·거버넌스: Notion (DR 명세·런북·거버넌스) / `app` 레포 루트 (`CONTRIBUTING.md`)
  - 코드 및 엔지니어링 규칙: 각 레포지토리의 독립된 `AGENTS.md`
- **AI 경계 제약**: AI는 작업 중인 `infra` 레포지토리 경계 밖의 파일(Java 소스, K8s 매니페스트 등)을 직접 생성하거나 수정하지 않습니다.

## A2. 인프라 규칙 – 네이밍

- **명명 형식 (AWS·GCP 공통 기본형)**:
  ```text
  vetcore-<cloud>-<env>-<zone>-<tier>-<resource>[-<role>|-<az>]
  ```
  - `cloud`: `aws` / `gcp`
  - `env`: `prod` (단일 운영 환경 `prod` 통일)
  - `zone`: `pub`(퍼블릭) / `pri`(프라이빗) / `sec`(데이터·보안: KMS, 시크릿, 감사 로그, State, DB, 캐시, 버킷, 알람)
  - `tier`: `web`(엣지·LB·인증서) / `app`(EKS/GKE·캐시) / `db`(RDS·Cloud SQL·DMS·백업) / `cmn`(네트워크·VPN·레지스트리·상태·관측·관리)
  - `resource`: 표준 약어 사용 (`vpc`, `subnet`, `nat`, `vgw`, `cgw`, `vpn`, `alb`, `tg`, `r53`, `acm`, `cf`, `vpco`, `eks`, `gke`, `rds`, `sql`, `redis`, `ecr`, `ar`, `s3`, `gcs`, `kms`, `sm`, `sg`, `ec2`, `iam`, `dnsfw`, `cw`, `sns`, `alert`, `uptime` 등)
  - `role/az`: AWS AZ `2a`, `2c`, GCP 존 `asne3a`, 역할 `primary`, `standby`, `system`, `app`, `notice`, `dump`, `session` 등 (AZ 미종속 리소스는 생략)
  - 공통 원칙: 영문 소문자, 숫자, 하이픈(`-`)만 사용. 문자로 시작하고 하이픈으로 끝내지 않음. AWS `Name` 태그 값에도 동일 문자열 적용.
- **32자 제한 리소스의 단축형 규격 및 생성 주체 분리**:
  - 기본형이 32자를 초과하는 리소스(ALB, TargetGroup)의 단축형 규격:
    ```text
    vetcore-<cloud>-<env>-pri-web-alb  # 예: vetcore-aws-prod-pri-web-alb (28자)
    ```
  - **내부(Internal) ALB 및 TG 생성 거버넌스**: 내부 ALB 리소스(`vetcore-aws-prod-pri-web-alb`)는 Terraform이 직접 프로비저닝하지 않고 `gitops` 레포지토리의 Ingress 어노테이션(`alb.ingress.kubernetes.io/load-balancer-name`, `scheme: internal`)에서 지정합니다. 이에 바인딩되는 TargetGroup 이름은 AWS Load Balancer Controller(LBC)가 자동으로 명명·생성하며, `modules/aws/traffic`에서는 `data` source로 조회만 수행합니다.
  - GCP 서비스 계정 ID (6~30자 제한):
    ```text
    vetcore-<env>-<role>               # 예: vetcore-prod-eso, vetcore-prod-ci-push
    ```
- **모듈화**: 리소스 이름은 `modules/naming`의 출력값으로 일원화하여 관리하며, 사람이 하드코딩하지 않습니다.

## A3. 인프라 규칙 – 태그/라벨

- GCP 라벨 제약(소문자·숫자·_·-만 허용) 및 OpsNow 비용 관제 호환을 위해 **키는 소문자 snake_case, 값은 소문자·숫자·_·-**를 준수합니다 (AWS 콘솔용 `Name` 태그 키만 대문자 예외, `cost_center=cc-vetcore-01` 등 하이픈 허용).
- 중간 프로젝트의 PascalCase 6개 태그는 전면 폐지합니다.
- **필수 11대 공통 태그 규격**:

| 키 | 허용 값 | 지정 위치 | 설명 |
| :--- | :--- | :--- | :--- |
| `project` | `vetcore` | `default_tags` | 프로젝트 식별자 |
| `env` | `prod` (클라우드 리소스 통일) | `default_tags` | 운영 환경 |
| `cloud` | `aws` / `gcp` | `default_tags` | 클라우드 서비스 제공자 |
| `dr_role` | `primary`(AWS) / `standby`(GCP) | `default_tags` | 재해복구 역할 (OpsNow 대기비 분리용) |
| `team` | `devops` | `default_tags` | 전담 팀명 |
| `owner` | `platform-team` (특정 개인 실명 배제) | 리소스별 (영역 기본값 가능) | 리소스 관리 책임 주체 |
| `cost_center` | `cc-vetcore-01` | `default_tags` | 비용 정산 센터 |
| `managed_by` | `terraform` / `argocd` / `manual` | `default_tags` | 프로비저닝 주체 |
| `tier` | `web` / `app` / `db` / `cmn` | 리소스별 개별 지정 | `default_tags` 제외, 모듈 변수 주입 |
| `lifecycle` | `permanent` / `test` | 리소스별 개별 지정 | 수명주기 (기본 `permanent`) |
| `part` | `network` / `k8s` / `app` / `data` / `cicd` | 폴더별 Provider 기본값 | OpsNow 파트별 비용 집계 기준 |

- **HCL 예약어 충돌 방지**: Terraform 변수 선언 시 `var.lifecycle` 대신 반드시 **`var.lifecycle_tag`**를 사용하고 태그 키 `lifecycle`에 매핑합니다.
- **미태깅 리소스 거버넌스**: 일일 점검에서 발견 시 이슈 기록 ➔ 24시간 내 미소명 시 삭제 후보 지정 ➔ 리드 승인 후 수동 삭제.

## A4. 인프라 규칙 – Terraform 모듈·코드

- **디렉터리 아키텍처 (4개 루트 + 18개 Child Module: `naming` 1 + `aws` 10 + `gcp` 7)**:
  - **AWS EKS (`modules/aws/eks`·`iam`·`pod-identity`) Terraform 관리**: `eks`는 EKS `v1.35` 클러스터 본체(`bootstrap_self_managed_addons = false`, `bootstrap_cluster_creator_admin_permissions = false`), `ng-system` MNG(Launch Template), 6대 관리형 애드온(`vpc-cni` NetworkPolicy 포함, `coredns`, `kube-proxy`, `eks-pod-identity-agent`, `metrics-server`, `ebs-csi`), Access Entries, 중단 SQS를 관리하며, Karpenter 노드 IAM 등 역할은 `modules/aws/iam`, Pod Identity 7종(`lbc`, `karpenter`, `eso`, `db_backup`, `monitoring`, `ebs_csi`, `fluent_bit`)은 `modules/aws/pod-identity`로 분리 관리합니다(`modules/aws/vpc` 합류 전 `use_existing_network_data` 브리지·`eks_manage_subnet_karpenter_tags` 가드 지원; `Private Only` EKS의 `kubectl`/Helm/K9s는 관리 EC2 SSM에서 실행).
  - **GCP GKE (`modules/gcp/gke`)도 AWS EKS와 동일 구조로 Terraform 관리**를 적용합니다.
  - 컨트롤러가 생성하는 리소스(LBC의 내부 ALB, GKE의 독립형 NEG)는 Terraform이 생성·수정하지 않고 `data` source로 조회만 수행합니다.
  - **루트(4개)**: `bootstrap/aws`, `bootstrap/gcp`, `envs/aws-prod`, `envs/gcp-prod` — 직접 `init/plan/apply` 수행 (`backend.tf`, `providers.tf`, `versions.tf`, `.terraform.lock.hcl`, `common_variables.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `terraform.tfvars.example`).
  - **Child Module(18개)**: `modules/naming`(1), `modules/aws/*`(10개), `modules/gcp/*`(7개) — `required_providers`만 선언(`provider {}` 블록 금지), 직접 `apply` 금지 (`versions.tf`, `common_variables.tf`, `variables.tf`, `locals.tf`, `main.tf`, `outputs.tf`, `README.md`).
  - `modules/aws/traffic`은 `us-east-1` 리소스를 위해 `configuration_aliases = [aws.us_east_1]`을 선언하고, `envs/aws-prod`가 `providers = { aws = aws, aws.us_east_1 = aws.us_east_1 }`로 전달합니다.
  - `envs/*-prod`의 출력값은 `<모듈명>_<출력명>` 형식으로 모든 모듈 출력을 다시 내보냅니다 (예: `vpn_tunnel_addresses`, `traffic_external_lb_ip`).
```text
infra/
├── .terraform-version                # 팀 공통 Terraform 버전 고정
├── .gitignore                        # .terraform/, *.tfstate*, *.tfvars(.json), *.tfplan(.json), crash*.log, *override.tf(.json) 차단
├── .tflint.hcl                       # tflint 규칙 (aws_resource_missing_tags 활성화)
├── Makefile                          # check, validate, plan-aws, plan-gcp (PHASE=1|2), plan-bootstrap-*
├── .github/
│   ├── pull_request_template.md      # 대상 루트·Phase, destroy/replace 경고, 부담당·추가 승인자 리뷰어 지정 체크
│   └── workflows/
│       ├── plan.yml                  # PR 정적 검사(fmt·common vars·4루트 validate) + 변경 루트만 안전 plan(-lock=false, Artifact 금지)
│       └── drift.yml                 # 수동 드리프트 점검 (4루트 선택, workflow_dispatch, -detailed-exitcode, Slack 알림, 루트별 concurrency)
├── docs/clusters/gke.md              # GKE 사양·접근 체크리스트 및 변경 기록 (EKS 가드레일 병행)
├── tfvars/common.tfvars.example      # 공통 변수 예시 (실제 값은 state 버킷 tfvars/common.tfvars 보관)
├── bootstrap/                        # [Root 1, 2]
│   ├── aws/                          # state S3(버전 관리·use_lockfile·prevent_destroy·force_destroy=false), KMS(prevent_destroy), GitHub OIDC, CI plan 역할
│   └── gcp/                          # state GCS(버전 관리·prevent_destroy·force_destroy=false), 필수 API, WIF 풀·GitHub 공급자, CI plan SA
├── envs/                             # [Root 3, 4]
│   ├── aws-prod/                     # modules/aws/* 10개 호출, backend s3 key = envs/aws-prod/terraform.tfstate (enable_cluster 토글, 트래픽 단계 enable_cloudfront·enable_failover_dns·use_vpc_origin_sg)
│   └── gcp-prod/                     # modules/gcp/* 7개 호출, backend gcs prefix = envs/gcp-prod (enable_cluster_resources 2-Phase)
└── modules/
    ├── naming/                       # [1] 네이밍·단축형·공통 태그(AWS)/라벨(GCP) 규칙 모듈
    ├── aws/                          # AWS Child Module 10개 (ap-northeast-2)
    │   ├── registry/                 # ECR(vetcore/web, vetcore/was, IMMUTABLE), 수명주기, CI 푸시 역할
    │   ├── vpc/                      # VPC, 서브넷(internal-elb, karpenter.sh/discovery 태그), NAT, IGW, VGW, 관리 EC2(SSM), DNS Firewall
    │   ├── vpn/                      # CGW, Site-to-Site VPN(2/4 터널), 라우트 전파, TunnelState 알람
    │   ├── edge/                     # 기존 Route 53 호스팅 영역 data 조회, ACM(서울·us-east-1) + DNS 검증, ALB SG(use_vpc_origin_sg 분기)
    │   ├── iam/                      # EKS 클러스터·MNG·Karpenter 노드 IAM 역할 등
    │   ├── eks/                      # EKS v1.35, ng-system MNG(LT/Taint/ignore_changes), CW Log Group(cluster·application), 6대 애드온, Access Entry, 중단 SQS
    │   ├── pod-identity/             # Pod Identity 7종 (lbc, karpenter, eso, db_backup, monitoring[CW 읽기 2리전], ebs_csi, fluent_bit[CW Logs])
    │   ├── db/                       # RDS MySQL 8.4(manage_master_user_password=true, binlog ROW·FULL), GCP PSA→RDS SG, 시크릿 항목, RDS 알람
    │   ├── cache/                    # ElastiCache Valkey(Redis 호환, engine valkey 8.0), 사용자 파라미터 그룹(`notify-keyspace-events = Egx`), 서브넷·SG, 시크릿 항목
    │   └── traffic/                  # [2단계: 내부 ALB 생성 후] CloudFront·VPC origin(`/gra*` behavior + IP 허용 CloudFront Function·KeyValueStore), Route 53 2-헬스체크(알람용/전환용), us-east-1·서울 알람, SNS→Chatbot(Slack)
    └── gcp/                          # GCP Child Module 7개 (asia-northeast3)
        ├── registry/                 # Artifact Registry, CI 푸시 SA
        ├── vpc/                      # VPC, GKE 서브넷(+보조 대역), PSA, Cloud NAT, 방화벽(IAP·LB 헬스체크), 관리 VM
        ├── vpn/                      # HA VPN, Cloud Router(BGP), 2단계 터널, 터널 상태 알람
        ├── iam/                      # GKE 노드 SA, `eso` GSA, Workload Identity (GCP 관제는 Cloud Monitoring 사용)
        ├── gke/                      # GKE Standard 클러스터, 시스템 노드풀(상시), 앱 노드풀(min 0)
        ├── db/                       # Cloud SQL MySQL 8.4, DMS, 지연 알람, Secret Manager 항목, 페일백 1회용 GCS 덤프 버킷·AWS WIF·dr-dbbackup GSA
        └── traffic/                  # [Phase 2: GKE NEG 연결] 외부 LB(default_service ignore_changes), notice/ 정적 페이지 버킷+CDN, Cert Manager, Uptime, GKE NEG(data)
```

- **모듈·클라우드 간 의존성 제어**:
  - **`terraform_remote_state` 전면 금지**: 보안 격리 및 장애 전파 방지를 위해 사용하지 않습니다.
  - **동일 클라우드 내부**: `envs/*-prod/main.tf` 안에서 `module.<name>.<output>`으로 직접 참조합니다 (수동 `tfvars` 전달 대체).
  - **클라우드 간 교차 참조(`AWS↔GCP`)**: 장애 반경 분리를 위해 받는 쪽 `tfvars` 또는 `TF_VAR_` 변수로만 전달합니다(VPN 공인 IP·PSK, GCP LB IP, Cert DNS 인증 레코드, PSA CIDR, AWS 계정 ID 등).
  - **GCP 루트(`bootstrap/gcp`, `envs/gcp-prod`) 내 `aws` provider 선언 절대 금지**: AWS 서울 리전 장애 시 GCP의 plan/apply가 AWS API 호출 장애로 블로킹되는 사태를 구조적으로 방지합니다.
- **공통 변수 거버넌스 (`common_variables.tf`)**:
  - 루트(4)·Child Module(18) 전체의 `common_variables.tf`는 바이트 단위로 동일해야 하며, CI(`make check-common-vars`)가 해시 일치 여부를 검증합니다.
- **버전 및 프로바이더 잠금**:
  - `required_version = ">= 1.11"` (팀 공통 `.terraform-version` 고정): S3 `use_lockfile = true` 지원 및 write-only 인자(`*_wo`) 필수 적용.
  - `aws ~> 6.0`, `google ~> 7.0`을 고정하고 4개 루트에 `.terraform.lock.hcl`을 필수 커밋합니다.

## A5. 인프라 규칙 – Terraform State 및 비밀값 보호

- **원격 State 및 잠금**:
  - AWS: S3 backend + S3 네이티브 잠금 (`use_lockfile = true`, DynamoDB 미사용, SSE-KMS, 버전 관리).
  - GCP: GCS backend (자체 잠금 지원, 버전 관리, 균일 버킷 수준 접근).
  - state 경로는 루트 경로와 일치 (`envs/aws-prod/terraform.tfstate`, `envs/gcp-prod`, bootstrap 각각 별도 key/prefix).
  - **Bootstrap State 수명주기**: `bootstrap/aws` 및 `bootstrap/gcp`는 최초 로컬 state로 1회 프로비저닝 후 사람이 `backend.tf` 주석을 해제해 `terraform init -migrate-state`로 원격 state에 이관합니다.
- **비밀값의 State 누출 방지**:
  - 시크릿은 **항목(메타데이터)만** Terraform으로 생성하고, 실제 값은 콘솔에서 수동 입력하며 클러스터 동기화는 ESO가 담당합니다.
  - RDS 마스터 암호: `manage_master_user_password = true` (AWS Secrets Manager 자동 관리)만 사용.
  - Cloud SQL / VPN Shared Secret: `password_wo`, `shared_secret_wo` 및 `ephemeral` 리소스 우선 적용.
  - 앱 DB 계정(`vetcore_app`) 및 시크릿: Cloud SQL 및 GCP Secret Manager에 사전 생성.
  - 첫 apply 후 `terraform state pull`을 통해 평문 비밀값 노출 여부를 사람이 검증.
- **tfvars 파일 거버넌스**:
  - `*.tfvars`, `*.tfplan`은 `.gitignore`로 커밋을 엄격히 차단하고 `terraform.tfvars.example` 및 `tfvars/common.tfvars.example` 템플릿만 관리합니다.
  - **실제 tfvars 파일 보관 위치**: 공통은 `s3://<aws-state-bucket>/tfvars/common.tfvars` · `gs://<gcp-state-bucket>/tfvars/common.tfvars`, 루트 전용은 각 버킷의 `tfvars/{bootstrap-aws,aws-prod,bootstrap-gcp,gcp-prod}/terraform.tfvars` 경로에 보관합니다.

## A6. PR 및 배포 승인 거버넌스 (1인 승인 현실화)

- **infra 레포 Ruleset 필수 1명 승인**:
  - `infra` 레포의 모든 PR은 **필수 승인 1명**으로 운영하며, PR 템플릿에서 변경 모듈·Phase(`1|2`) 및 부담당(파괴적 변경 시 추가 승인자 포함)을 직접 리뷰어로 지정합니다 (`CODEOWNERS` 미사용).
  - `Dismiss stale approvals` 활성화: 승인 완료 후 추가 커밋 푸시 시 승인이 자동 무효화됩니다.
- **파괴적 변경 경고 표기**:
  - `plan` 결과에 `destroy`나 `replace`가 포함된 경우 PR 본문 최상단에 **`[경고: 파괴적 변경 발생]`**을 명시해야 합니다.
- **Apply 실행 규격 및 권한 (`terraform apply`는 사람만 수동 실행)**:
  - apply는 승인된 PR에 대해 담당 엔지니어가 수행합니다. (동일 클라우드 내 State가 하나이므로 PR 리뷰 후 순차 적용)
  - State 되돌리기(롤백)는 **팀장(②)**만 단독 수행합니다.
  - 절차: 승인된 SHA 체크아웃 ➔ 원격 버킷에서 tfvars 다운로드 ➔ `make plan-aws` / `make plan-gcp PHASE=<1|2>`(또는 `terraform plan -out=apply.tfplan`) 검증 ➔ 팀 채널 공지 ➔ `terraform apply apply.tfplan` ➔ Squash Merge.
- **AI 도구, CI 권한 제한 및 드리프트 점검**:
  - **CI(`plan.yml`)**: `pull_request`(main) 트리거(`pull_request_target` 금지). `fmt -check`, `check-common-vars`, 4루트 `validate` 후 변경 루트만 읽기 전용 역할 + `plan -lock=false` 실행, 요약·리소스 주소/동작 목록만 출력합니다(plan Artifact 업로드 금지).
  - **수동 드리프트 점검(`drift.yml`)**: `workflow_dispatch`로 4루트 중 하나를 골라 `-detailed-exitcode` 및 루트별 `concurrency`로 실행하며, `SLACK_WEBHOOK_URL` 유무는 `run:` 안에서 검사합니다. *(단, `enable_cluster_resources = true` 상태에서 GKE가 `destroy`되어 있으면 `data` 조회가 실패하므로 클러스터 기동 상태에서 실행하거나 Phase 1(`false`)로 되돌린 후 실행해야 합니다.)*
  - AI 도구는 `apply`, `destroy`, `state` 조작, 강제 push(`--force`)를 절대 수행하지 않습니다.
- **Terraform 운영 가드레일**:
  - `lifecycle { prevent_destroy = true }` / `deletion_protection`: State 버킷, KMS, RDS, Cloud SQL, DR 덤프 버킷, VPC 등 핵심 데이터·네트워크 리소스에 필수 적용 (`force_destroy = false`; 기존 Route 53 호스팅 영역은 `data` 조회만 수행).
  - `modules/gcp/traffic` 외부 LB URL Map 등은 L7 전환과 충돌하지 않도록 `default_service`에 `ignore_changes` 적용.
  - Route 53 2-헬스체크 (`Q39`): (1) **알람용**(`health-aws.<도메인>/dr-health`)은 레코드 미부착으로 `CloudWatch Alarm ➔ SNS ➔ Slack` 경보만 전송하고, (2) **전환용**은 Primary 페일오버 레코드에 부착하되 평소 `disabled = true`(항상 정상 ➔ 자동 전환 차단, 장애 시 CloudFront S3 `503` 유지)로 두고 DR 결정 시 지휘(①)가 `invert_healthcheck = true`로 반전 전환합니다. 전환용 헬스체크에 `lifecycle { ignore_changes = [disabled, invert_healthcheck] }` 적용 필수 (장애 주입 테스트는 Route 53 Resolver DNS Firewall로 수행). `/dr-health`는 RDS Multi-AZ 페일오버(1~2분)에도 DOWN이 되므로, 알람용 CloudWatch 알람은 `HealthCheckStatus < 1`이 1분 데이터포인트 5개 연속일 때만 발송합니다.
  - **AWS 장애 시 DR 긴급 수동 조치 및 State 역반영**: DR 전환 중에는 콘솔·CLI 긴급 수동 조작을 허용하며, 유지 결정 후 24시간 이내에 변경 사항을 Terraform 코드와 State에 역반영(drift 해소)합니다. GCP DR 리소스는 GCP State 버킷(`asia-northeast3`)과 독립 tfvars로 격리해 AWS 장애와 무관하게 제어권을 유지합니다.

## A7. 공식 2-Phase 적용 순서 (EKS·GKE Terraform 관리 기준)

EKS(`modules/aws/eks`)와 GKE(`modules/gcp/gke`) 모두 Terraform Phase 1에서 클러스터·노드풀을 생성하고, 컨트롤러가 생성하는 동적 LB/NEG 연동(`traffic`)만 Phase 2 토글로 분리합니다:

```text
[0] bootstrap/aws ➔ bootstrap/gcp       (최초 로컬 state로 apply 후 backend 주석 해제, init -migrate-state)
[1] envs/gcp-prod Phase 1               (enable_cluster_resources=false, enable_tunnels=false)
    ➔ 출력 vpn_havpn_if0_ip(/if1)를 aws-prod tfvars의 gcp_havpn_interface_ips로 전달
[2] envs/aws-prod Phase 1               (트래픽 토글 false ➔ VPC/DB/Cache/Edge/IAM + module.eks/pod-identity 전체 생성)
    ➔ 수동: CI 첫 이미지 푸시 / 시크릿 값 입력·DB 계정 생성
    ➔ 출력 vpn_tunnel_addresses, vpn_tunnel_psks(sensitive), pod_identity db_backup Role ARN을 gcp-prod로 전달
[3] envs/gcp-prod 재적용                (enable_tunnels=true: VPN 터널·BGP 연결 + module.gke 클러스터 생성)
[4] GitOps(Argo CD) 동기화              (EKS 내부 ALB 생성, RDS 스키마 생성, GKE Ingress/Service가 NEG 생성 ➔ gke_neg_name 기입)
[5] envs/gcp-prod Phase 2               (enable_cluster_resources=true ➔ GKE NEG 백엔드 연결, DMS enable_dms=true 시작)
[6] envs/aws-prod Phase 2               (enable_cloudfront·enable_failover_dns·use_vpc_origin_sg=true 트래픽 연결)
```

- **클러스터를 내리기 전**에는 `traffic` 비활성화 후 `GCP enable_cluster_resources=false ➔ 양쪽 enable_cluster=false` 순서로 내리고 `deletion_protection` 해제 여부를 `plan`으로 확인한 뒤 수동 apply 합니다.

## A8. 보안 및 네트워크 원칙

- **관리 접속 통제**:
  - 인터넷 공용 22번 포트 및 Bastion 호스트 전면 배제.
  - AWS: SSM Session Manager로만 프라이빗 인스턴스 접속.
  - GCP: IAP TCP 포워딩만 허용 (방화벽 인바운드 출발지를 IAP 대역 `35.235.240.0/20`으로만 엄격히 제한하여 22번 포트 허용).
- **보안 그룹 체이닝 원칙 및 예외**:
  - 앞단 보안 그룹 ID를 인바운드 출발지로 지정하는 체이닝이 원칙.
  - 예외 1: CloudFront ➔ 내부 ALB(VPC Origins): ALB는 프라이빗 서브넷 전용(`scheme: internal`)으로 배치되어 외부 인터넷 접근을 원천 차단하며, 비밀 헤더 검증을 사용하지 않습니다. `modules/aws/edge`에서는 `use_vpc_origin_sg` 분기로 `sg-alb`를 먼저 만들고, `modules/aws/traffic`에서 `aws_cloudfront_vpc_origin` 생성 후 `use_vpc_origin_sg = true`로 재적용하여 AWS 서비스 관리형 보안그룹(`CloudFront-VPCOrigins-Service-SG`)을 인바운드로 연결합니다.
  - 예외 2: RDS 3306 ← GCP PSA 대역 (VPN 경유 DMS 복제용 CIDR 허용).
- **CloudFront 헬스체크 무결성 가드레일**:
  - `500/502/503/504 ➔ 503` S3 점검 페이지 응답은 허용하되, CloudFront 배포 전역에서 `5xx` 상태 코드를 `200` 등 `2xx`로 변환하는 Custom Error Response 설정을 전면 금지합니다.
  - `/dr-health` 경로 전용 Cache Behavior에 `Managed-CachingDisabled` 정책을 필수 적용하고, 헬스체크 대상은 `health-aws.<도메인>/dr-health`(서울·`us-east-1` ACM SAN 포함)로 분리합니다.
- **저장소 보안**:
  - 모든 S3 버킷은 Block Public Access(BPA) 100% 강제.
  - GCS 공지 버킷(`modules/gcp/traffic/notice/`)은 외부 Application LB 백엔드 버킷으로만 노출.

## A9. 비용 통제 (FinOps)

- AWS Budgets 및 GCP 결제 예산 알림을 80% 임계치로 구성 (Slack/이메일 연동).
- **GKE 앱 노드풀은 평소 0대(min 0)**로 유지하여 불필요한 컴퓨팅 과금을 방어.
- 관리 서버: 관리 EC2(`modules/aws/vpc`), 관리 VM(`modules/gcp/vpc`)은 작업 종료 즉시 중지.
- 정기 백업은 RDS·Cloud SQL 자동 백업·PITR로 운영하며(정기 `mysqldump` CronJob 미사용), DR 페일백 복귀 1회용 **GCS 덤프 버킷(`force_destroy = false`, `prevent_destroy = true`), AWS WIF 공급자·`dr-dbbackup` GSA 바인딩**은 `modules/gcp/db`에, EKS 쪽 `db_backup` Pod Identity는 `modules/aws/pod-identity`에 둡니다(GCP 루트에 `aws` provider 금지).

## A10. AI 권한 (3단계)

- **① 항상 하기**:
  - HCL 전체 블록 유지 (생략 주석 금지).
  - 변수명 `var.lifecycle_tag` 준수 및 11대 소문자 태그 필수 주입.
  - plan 결과 보고 시 AWS 계정 ID, GCP 프로젝트 ID, ARN, IP 마스킹(`***`).
- **② 먼저 묻기 (사전 승인)**:
  - 신규 루트 또는 Child Module 추가.
  - `common_variables.tf` 변수 추가/삭제.
  - Terraform 프로바이더 버전 및 모듈 인터페이스 변경.
- **③ 하지 않기 (사람만 직접 수행)**:
  - `terraform apply`, `terraform destroy` 실행.
  - `terraform state` 명령어(`rm`, `mv`, `pull`, `push`) 조작.
  - 실제 `*.tfvars` 파일 생성 및 평문 비밀번호 커밋.
  - `main` 브랜치 직접 푸시 및 강제 푸시(`--force`).

## A11. 작업 후 확인 (DoD 체크리스트)

AI는 작업 범위에 해당하는 검사를 반드시 수행하고 결과를 요약 보고합니다:
- `make check` 실행:
  - `terraform fmt -check -recursive` 통과
  - 4개 루트 `terraform init -backend=false && terraform validate` 통과
  - `tflint` 통과: `.tflint.hcl` 규칙셋(`aws_resource_missing_tags` 활성화). GCP 라벨은 provider `default_labels`로 보장.
  - 루트(4)·모듈(18) 전체 `common_variables.tf` 해시 일치 검증 (`make check-common-vars`)
- 파괴적 변경(`destroy`, `replace`) 유무 확인 및 경고 표시
- 미실행 사유 보고 (자격증명 부재 시 `plan` 미수행 명시)

## A12. 참고 문서

- `app` 레포 루트: `CONTRIBUTING.md`
- Notion: 아키텍처 결정 레코드(ADR), DR 페일오버 런북, 거버넌스 가이드라인, 네이밍·태그 규칙
- GitHub Projects: `CORE-Final`

---

# infra 레포

## B3. infra 레포 세부 엔지니어링 표준

- **Makefile 실행 강제**:
  - 개발자 및 CI는 직접 `terraform plan`을 호출하지 않고 `Makefile`을 통해 읽기 전용 `plan`만 실행합니다:
    ```bash
    # 구문 및 정적 검사 (fmt, check-common-vars, 4루트 validate, tflint)
    make check

    # 2-Phase 읽기 전용 플랜 (원격 common.tfvars + 루트 tfvars 자동 바인딩)
    make plan-aws                  # envs/aws-prod
    make plan-gcp PHASE=1          # envs/gcp-prod (enable_cluster_resources=false)
    make plan-gcp PHASE=2          # envs/gcp-prod (enable_cluster_resources=true)
    ```
- **VPN 2터널 구성 및 PoC 도출 사항**:
  - `modules/aws/vpn` 및 `modules/gcp/vpn`은 HA VPN과 Site-to-Site VPN 간 터널 2개 BGP 연동으로 구성합니다.
  - BGP 피어는 `count` 대신 `for_each`를 사용하여 터널별 독립성을 확보합니다.
  - `modules/gcp/vpn` 2단계 프로비저닝을 적용합니다 (`enable_tunnels = false` ➔ `true` 분리).
  - GCP 서브넷 대역이 AWS VPC 대역과 충돌하지 않도록 보장합니다.
  - GCP `default` VPC 방화벽 규칙은 일체 사용하지 않고 커스텀 VPC 방화벽만 정의합니다.
- **GCP DMS 복제 연동 방향 및 라우팅**:
  - DMS 연결 프로필은 AWS RDS MySQL 8.4 사설 IP를 VPN 경유로 지정합니다.
  - Cloud Router가 GCP PSA 대역을 AWS에 BGP로 광고하여 양방향 라우팅을 성립시킵니다.
  - AWS RDS 보안 그룹은 GCP PSA 대역의 3306 포트를 허용합니다 (A8 예외 2).
- **CloudFront VPC Origins & 내부 ALB 연동 표준**:
  - `modules/aws/traffic`에서 `data.aws_lb`로 GitOps가 생성한 내부 ALB(`vetcore-aws-prod-pri-web-alb`) ARN을 조회하여 `aws_cloudfront_vpc_origin`을 생성하고, `modules/aws/edge`를 `use_vpc_origin_sg = true`로 재적용하여 `sg-alb` 인바운드를 연결합니다.
  - **단일 운영 도메인 CloudFront 통합**: 개발용/사용자용 웹 환경을 분리하지 않으므로 운영 서비스 도메인만 CloudFront CNAME(및 `us-east-1` ACM SAN)과 Route 53 별칭으로 연결해 단일 내부 ALB로 라우팅합니다.
  - AWS가 자동 생성하는 서비스 관리형 보안그룹(`CloudFront-VPCOrigins-Service-SG`)은 사용자가 직접 생성·수정하지 않으며, VPC Origin 생성 후 `data` source로 조회해 `sg-alb`의 인바운드 규칙(`aws_vpc_security_group_ingress_rule`)으로 연결합니다.
  - 구간 프로토콜(`origin_protocol_policy`): 11/29 확정 운영 표준은 **`https-only` + Internal ALB HTTPS `443` 단독(서울 ACM, 서비스 도메인 `bespin-core.cloud`)**이며, CloudFront 오리진 요청 정책에서 `Host` 헤더를 전달해 ALB 인증서 검증 불일치(`502`)를 방지해야 합니다(`http-only`는 VPC 내부 평문 단순화 대안).
