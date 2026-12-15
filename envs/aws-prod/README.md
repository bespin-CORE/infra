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
| `aws-health-alerts.tf` | Tier 0 AWS Health EventBridge 규칙 3개(서울·us-east-1·시연용)와 Critical·Health SNS 주제 정책. 아래 "알림 연결" 참고 |
| `athena-ops.tf` | Amazon Athena 운영 로그 분석 체계(결과 전용 S3 버킷 14일 만료 · 1GB 스캔 상한 Workgroup · Glue DB 및 ALB/WAF/CloudTrail Partition Projection 테이블 3종 · 운영 런북 Named Queries 6종) |
| `victoria-metrics-alarm.tf` | VictoriaMetrics probe 알람 (us-east-1). 노드가 꺼져 있으면(`eks_ng_system_enabled = false`) 알림을 보내지 않음 |
| `terraform.tfvars.example` | 알림 SNS·알람 헬스체크 값 예시 (플레이스홀더만) |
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
# 0) tfvars: traffic_alarm_health_check_enabled = false → terraform apply (알람용 헬스체크 먼저 끄기)
#    앱 파드(/dr-health)는 ng-system Taint 때문에 Karpenter 노드에서 돌아서, 1)에서 노드를 비우는 순간부터 실패가 쌓임
kubectl delete nodepool --all          # 1) Karpenter 앱 노드 정리
kubectl get nodeclaims                 #    비어 있을 때까지 대기
# 2) tfvars: eks_ng_system_enabled = false → terraform apply (ng-system 0대)
kubectl get nodes                      # 3) No resources found 확인
# 4) tfvars: vpc_enable_nat = false → terraform apply (-target 금지: 가드가 평가되지 않음)

# 켤 때
# ① tfvars: vpc_enable_nat = true, eks_ng_system_enabled = true → terraform apply → NodePool 다시 적용
# ② 노드·파드 Ready, curl -s https://health-aws.<도메인>/dr-health → 200(UP) 확인
# ③ tfvars: traffic_alarm_health_check_enabled = true → terraform apply (알람 다시 켜기, 잊지 말 것)
```

`traffic_alarm_health_check_enabled = true`는 `eks_ng_system_enabled = false`와 같이 쓸 수 없습니다 (validation, #77).
노드를 끄면서 알람을 켜 둔 채 plan 하면 막힙니다 (0단계의 "노드 켜짐 + 알람 꺼짐"은 허용). 조합 4가지는 `tests/alarm_health_check_toggle.tftest.hcl`(`terraform -chdir=envs/aws-prod test`, mock provider)로 확인합니다.

## 알림 연결 (DR 알림 2단계)

SNS 주제와 Slack 연결(Amazon Q Developer in chat applications)은 콘솔에서 만든 기존 주제를 씁니다. 변수 5개 모두 기본값 `null`이라 버킷 tfvars 에 값이 없어도 plan 이 통과하고 알림만 꺼집니다.

| 변수 | 리전 | 연결 대상 |
| --- | --- | --- |
| `alerts_warning_sns_topic_arn` | ap-northeast-2 | RDS 알람 4종(`module.db`), Valkey 알람 4종(`module.cache`) |
| `alerts_critical_sns_topic_arn` | ap-northeast-2 | `alerts_health_sns_topic_arn` 이 `null` 일 때만 AWS Health 규칙 1·3 |
| `alerts_us_east_1_critical_sns_topic_arn` | us-east-1 | Route 53 `HealthCheckStatus` 알람(`module.traffic`). `alerts_us_east_1_health_sns_topic_arn` 이 `null` 이면 AWS Health 규칙 2 도 받음. `victoria_metrics_probe` 의 기존 us-east-1 주제를 그대로 써도 됨 |
| `alerts_health_sns_topic_arn` | ap-northeast-2 | AWS Health 규칙 1(EC2·ELASTICLOADBALANCING·RDS·EKS, `issue`), 시연용 규칙 3 |
| `alerts_us_east_1_health_sns_topic_arn` | us-east-1 | AWS Health 규칙 2(ROUTE53·CLOUDFRONT, `issue`) |

- **AWS Health 채널 분리**: Critical·Warning 은 우리 서비스 알림만 받고 CSP 장애(AWS Health)는 전용 채널에서 봅니다. Health 변수에 값이 있으면 그 리전 규칙은 Health 주제로만 가고, `null` 이면 같은 리전 Critical 로 갑니다(리전별로 따로 판단). 되돌릴 때는 Health 변수를 지우고 apply 하면 Critical 로 돌아갑니다. Critical 과 같은 주제를 넣으면 validation 에서 막힙니다.
- **SNS 주제 정책**: Critical·Health 변수에 값이 있으면 `aws_sns_topic_policy` 가 그 주제 정책 **전체**를 관리합니다. 콘솔 기본 정책(같은 계정 전체 권한, `AWS:SourceOwner`)을 그대로 넣고, `events.amazonaws.com` 의 `sns:Publish` 를 이 계정(`aws:SourceAccount`)·이 규칙 ARN(`aws:SourceArn`)으로만 허용합니다. 콘솔에서 정책을 따로 고쳐 두었다면 apply 때 덮어쓰므로 plan 에서 정책 diff 를 먼저 확인하세요.
- **VictoriaMetrics 알람**: `actions_enabled = victoria_metrics_probe.actions_enabled && eks_ng_system_enabled`. teardown 중에는 probe heartbeat 가 끊겨 `breaching` 으로 울리므로 노드를 끄면 알림도 같이 꺼집니다.
- **시연(DR 발표·훈련)**: 서울 Health(없으면 Critical) 주제가 연결된 상태에서 아래 명령으로 가짜 Health 이벤트를 넣으면 그 주제의 Slack 채널로 옵니다. 서울 주제만 확인하며 us-east-1 주제는 확인하지 않습니다 (`aws.*` source 는 PutEvents 로 보낼 수 없어 별도 source 사용). 이 규칙은 `input_transformer` 로 Amazon Q 사용자 지정 알림 스키마(`version 1.0`, `source custom`)로 바꿔 보내므로 "[DR 훈련]" 제목으로 표시됩니다.

```bash
aws events put-events --region ap-northeast-2 --entries '[{"Source":"vetcore.health.test","DetailType":"AWS Health Event","Detail":"{\"service\":\"EC2\",\"eventTypeCategory\":\"issue\",\"eventTypeCode\":\"AWS_EC2_DR_DRILL\"}"}]'
```

- **테스트**: `tests/dr_alerting.tftest.hcl` (null 기본값·Critical 폴백·Health 지정·한 리전만 지정·Health 만 지정·리전 오류·Critical 과 같은 주제, mock provider)
- **bring-up 확인**: `drift.yml` 을 `envs/aws-prod` · `after-bringup` 으로 돌리면 `eks_ng_system_enabled = true` 인데 `traffic_alarm_health_check_enabled = false`(그리고 `traffic_create_alarm_health_check = true`)일 때 job 이 실패합니다. 위 "켤 때" ③을 잊지 않게 하는 가드입니다.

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
## VictoriaMetrics 독립 가용성 알람 (#10)

기본값은 `victoria_metrics_probe = null`입니다. Phase 2에서 기존 관리 EC2에 SSM State Manager association을 붙이면 30분마다 EKS 프라이빗 API의 Service proxy를 통해 `monitoring/victoria-metrics`의 HTTP 8428에 `/api/v1/query?query=vector(1)`을 요청합니다. 정상 API 응답은 `1`, EKS Service proxy 쿼리 두 번이 모두 실패하면 `0`을 기록합니다. 도구 또는 kubeconfig 준비 실패는 SSM 실행 오류와 heartbeat 누락으로 확인합니다. CloudWatch 게시 오류도 SSM 실행 오류로 남습니다. 관리 EC2의 기존 SSM 및 EKS 액세스를 사용하며 추가 IAM 권한은 `us-east-1`의 이 CloudWatch 네임스페이스로 제한합니다. [State Manager 최소 주기](https://docs.aws.amazon.com/systems-manager/latest/userguide/reference-cron-and-rate-expressions.html#reference-cron-and-rate-expressions-associations)

| 항목 | 값 |
| --- | --- |
| 프로브 실행 위치 | 서울 AWS 운영 관리 EC2, `vetcore-aws-prod-pri-app-eks` |
| CloudWatch 리전과 메트릭 | `us-east-1`, `VetCore/Observability` / `VictoriaMetricsQueryReachable` |
| 차원 | `ClusterName=vetcore-aws-prod-pri-app-eks`, `Target=monitoring/victoria-metrics` |
| 알람 | `vetcore-prod-victoria-metrics-availability`, 30분 Minimum < 1, 2/3, `treat_missing_data = "breaching"` |
| 알림 | ALARM 전이 시 CloudWatch → 기존 `us-east-1` SNS → Amazon Q Developer in chat applications → Slack `#vetcore-alerts-critical`. 최초 생성 시 SNS 액션 기본 비활성 |

VictoriaMetrics 서버 또는 Service 응답이 끊어지면 Grafana, Prometheus Agent, Fluent Bit를 중지한 상태에서도 `0`으로 감지할 수 있습니다. 수집 에이전트나 Grafana만 중지되어 쿼리가 계속 성공하면 이 알람은 정상으로 유지됩니다. 상수 쿼리는 시계열 수집·쓰기·보존 및 클러스터 내부 DNS를 검사하지 않습니다. EKS API 인증과 Service proxy 경로 문제도 `0`을 만들므로 SSM 실행 기록과 함께 조사합니다.

30분은 State Manager association의 최소 주기입니다. CloudWatch는 30분 구간 3개(명목상 90분)의 이동 창을 매분 평가합니다. 정상 데이터가 나머지 두 구간에 있으면 한 구간의 실패나 누락은 허용합니다. 정상적인 실행·게시 간격에서 지속적인 쿼리 장애는 두 번째 위반 샘플이 평가에 들어갈 때 감지합니다. 장애 시작 시점에 따라 대략 30~60분에 실행·게시·평가 지연이 더해지며, 샘플이 같은 구간에 몰리거나 짧은 장애가 샘플 사이에 지나가면 결과가 달라질 수 있습니다. [CloudWatch 알람 평가](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/alarm-evaluation.html)

관리 EC2, SSM Agent, 스케줄 또는 전송 경로가 멈추면 heartbeat가 비게 됩니다. CloudWatch는 결측 시 추가 과거 구간에서 실측값을 먼저 가져오고, 실측값이 3개 미만일 때만 필요한 결측을 위반으로 채웁니다. 따라서 마지막 정상값 이후 두 주기보다 늦게 ALARM이 될 수 있고 정확한 감지 시간은 보장되지 않습니다. 초기 샘플이 오기 전에도 ALARM이 될 수 있습니다. 서울 리전 장애는 버지니아 CloudWatch와 SNS가 살아 있는 경우 결측으로 감지할 수 있습니다. 버지니아 CloudWatch·SNS 또는 Slack 전달 경로까지 장애가 나면 알림 전달은 보장되지 않습니다. [CloudWatch 결측 평가](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/alarms-and-missing-data.html)

AWS CLI는 standard 모드에서 호출당 최대 3회(최초 호출 포함) 시도하며 kubeconfig 획득과 지표 게시를 각각 60초(종료 유예 2초)로 제한합니다. 쿼리는 최대 25초(종료 유예 2초)씩 실행하며 첫 실패 후 3초 뒤 한 번 재시도합니다. 총 181초의 외부 호출·재시도 예산을 두고 SSM 실행 제한은 225초로 설정합니다.

기존 SNS 토픽 정책은 CloudWatch의 SourceArn을 `vetcore-prod-victoria-metrics-availability` 알람 ARN으로 제한합니다. 이 발행 권한을 유지하기 위해 기존 이름을 사용합니다.

**근거.** GitOps의 고정 Helm 차트 0.52.0을 렌더링하면 `monitoring/victoria-metrics`는 포트 이름 `http`, 포트 8428인 headless ClusterIP Service입니다. Prometheus Agent는 이 Service로 remote write하고 Grafana가 조회합니다. Fluent Bit 설정은 CloudWatch Logs 전송용입니다. 두 저장소의 검토 범위에 VictoriaMetrics 가용성을 생산하는 Container Insights 설정이나 지표 정의가 없었습니다. EKS와 관리 EC2 구성은 [EKS 모듈](../../modules/aws/eks/main.tf)과 [VPC 모듈](../../modules/aws/vpc/main.tf)에 있습니다. [GitOps 모니터링 경로](https://github.com/bespin-CORE/gitops/tree/d8a0227b6346c2dcdfa7aed42114875a71dbe656/platform/aws), [Kubernetes Service proxy 구현](https://github.com/kubernetes/kubernetes/blob/v1.35.0/pkg/registry/core/service/storage/storage.go)

[Route 53 알람 연계](../../modules/aws/traffic/README.md)와 [infra #67](https://github.com/bespin-CORE/infra/issues/67)은 `us-east-1` 알람의 SNS → Slack 연계 계획과 ⑤ 파트 소유권을 설명합니다. #10은 승인된 `#vetcore-alerts-critical` 경로의 기존 SNS 토픽 ARN을 사용합니다. Slack 전달은 Amazon Q Developer in chat applications가 담당하므로 Slack Incoming Webhook URL은 필요 없습니다. 실제 토픽 ARN과 연결·발행 권한은 확인이 필요합니다.

1. Amazon Q Developer in chat applications 콘솔에서 승인된 Slack 워크스페이스의 기존 `#vetcore-alerts-critical` 채널 구성을 엽니다. 채널 ID와 Amazon Q 앱의 채널 접근 권한을 확인하고, 알림 목록에 표시된 기존 `us-east-1` SNS 토픽을 확인합니다. [Slack 채널 구성](https://docs.aws.amazon.com/chatbot/latest/adminguide/slack-setup.html)
2. `us-east-1` SNS 콘솔에서 같은 표준 토픽의 ARN과 Amazon Q 구독이 확인 완료 상태인지 확인합니다. 토픽 정책이 해당 CloudWatch 알람의 `SNS:Publish`를 허용하는지 확인합니다. 고객 관리형 KMS 키를 사용하면 CloudWatch에 필요한 키 권한도 확인합니다. [SNS 토픽 정책](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Notify_Users_Alarm_Changes.html)
3. 적용 승인 후 Phase 2 tfvars의 `victoria_metrics_probe.sns_topic_arn`에 확인된 ARN을 넣고 `actions_enabled = false`로 시작합니다. 기존 EC2에서 SSM과 `aws`, `kubectl`, `python3`, `timeout`, `mktemp`가 사용 가능해야 합니다. `vpc_mgmt_install_k8s_tools`를 끈 경우에도 기존 설치로 도구를 제공할 수 있습니다. SSM 실행 기록과 위 차원의 `1` 샘플, 알람의 `OK` 상태를 확인합니다.
4. `actions_enabled = true`로 바꿉니다. 초기 부트스트랩의 ALARM에서 회복한 뒤 켜면 다음 ALARM 전이부터 전달됩니다. 수신 경로의 실제 전송 검증은 별도 승인 후 진행합니다.

### 계획된 종료와 복구

1. 노드 또는 NAT를 내리기 전에 Phase 2의 `victoria_metrics_probe.actions_enabled = false` 변경을 별도 승인·적용하고, `us-east-1` CloudWatch에서 알람 액션이 비활성 상태인지 확인합니다. 알람 상태 평가는 계속되며 종료 중에는 ALARM으로 전이할 수 있습니다.
2. NAT와 워크로드를 복구한 뒤 SSM 실행 성공, 복구 이후 연속 주기의 `1` heartbeat 및 알람 `OK`를 확인합니다. 이전에 액션을 켜 두었다면 별도 승인·적용으로 `actions_enabled = true`를 복원합니다.
3. Phase 1로 전환할 때는 액션을 끈 뒤 Phase 2를 유지한 상태에서 운영 tfvars의 `victoria_metrics_probe` 블록을 제거하거나 `null`로 설정합니다. 승인된 Phase 2 plan에서 프로브 IAM 정책·SSM association·알람 제거를 확인하고 적용한 뒤, 기존 Phase 축소 절차와 `phase_down_guard`를 따라 Phase 1을 계획합니다. 야간 노드·NAT 종료만 하는 경우 프로브 설정을 제거할 필요가 없습니다.
