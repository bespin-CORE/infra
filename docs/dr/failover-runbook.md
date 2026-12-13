## 목표: 예약 재개 T0 + 40분, RPO 1분 이내

> **기준 시나리오: AWS 서울 리전 전체 장애.** 서울의 서비스뿐 아니라 서울 AWS API(콘솔·CLI·SSM·S3)도 응답하지 않는다고 가정합니다. 그래서 이 런북의 모든 단계는 **서울 밖**(GitHub, GCP, Route 53·us-east-1)에서만 실행합니다. 리허설 방식은 4장.

## 0. 역할

전환은 **승인자 1명 + 진행자 1명**이 합니다. 사람은 리허설·장애 때마다 정함.

| 역할 | 하는 일 |
| --- | --- |
| 승인자 | 장애 판단(1장), 전환 선언·승인(2-1), AWS 상태 기록(2-3), 예약 재개 선언(2-11), 시간 기록. 진행자 보고를 받고 결정 |
| 진행자 | GCP 관리 VM에서 `dr-failover.sh`로 2-2, 2-4 ~ 2-10을 모두 실행. 판단이 필요한 상황(plan에 예상 밖 변경, 승격 실패, 서비스 체크 실패)은 실행을 멈추고 승인자에게 보고 |

### 0-1. 진행자 준비 (GCP 관리 VM)

- 접속: 노트북에서 `gcloud compute ssh vetcore-gcp-prod-pri-cmn-vm-mgmt --zone=asia-northeast3-a --tunnel-through-iap` → **`tmux new -s dr`** (연결이 끊겨도 스크립트가 계속 돎. 다시 접속 후 `tmux attach -t dr`)
- 로그인 4개 (VM에 서비스 계정이 없어 사람마다 각자): `gcloud auth login --no-launch-browser`, `gcloud auth application-default login --no-launch-browser`(terraform용), `aws login --remote`, `gh auth login`
- `~/infra`(main) 준비 후 사전 점검: `~/infra/scripts/dr-failover.sh --only 0`
- 끝나면 `aws logout` (공용 VM)

## 1. 장애 판단 (T0 ~ T0 + 20분) — 승인자

### 1-1. 알람 및 지표

| 알람 | 발송 | 조건 | 리전 장애 때 |
| --- | --- | --- | --- |
| 서비스 다운 | CloudWatch(us-east-1) → Slack | `/dr-health` 3회 연속 실패 | **옴** (판단 기준) |
| 수집 신호 끊김 | CloudWatch(us-east-1) → Slack | VictoriaMetrics probe heartbeat 결측 (30분 주기, 2/3) | 옴. 단 **1시간 이상 뒤** → 판단에는 쓰지 않고 나중 확인용 |
| 5xx 비율 | Grafana Alerting → Slack | 5xx > 20%가 1분 이어짐 | 안 옴 (Grafana가 서울 EKS) |
| 응답 지연 | 없음 (Grafana에서 확인) | p95 > 10초가 3분 이어짐 | 볼 수 없음 |
| DB 연결 오류 | 없음 (Grafana에서 확인) | 새 DB 연결 실패 급증 | 볼 수 없음 |
| DNS 실패 | 없음 (Grafana에서 확인) | CoreDNS SERVFAIL 급증 | 볼 수 없음 |
- 판단은 **서비스 다운 알람**으로 시작함. 서울 AWS API 확인과 AWS Health는 알람이 아니라 리전 장애인지 확정하는 절차 (1-3 Q2, 서울 API 확인은 스크립트 1단계가 자동 실행)
- 응답 지연 알람 하나만으로는 장애를 선언하지 않음
- Grafana 알람이 오지 않는다고 장애가 아닌 것이 아님. 서울이 통째로 죽으면 Grafana도 같이 죽음
- 장애 중 사용자는 **CloudFront 공지 페이지**를 봄 (ALB 5xx → 공지, DNS 변경 없음). Route 53은 사람이 바꾸기 전까지 AWS를 가리킴

### 1-2. 시간 규칙

| 시점 | 규칙 |
| --- | --- |
| T0 | 장애 시작 = 서비스 다운 알람이 울린 시각 (스크립트 1단계가 알람 시각으로 자동 기록) |
| T0 ~ T0 + 20분 | **전환하지 않고 지켜봄.** 짧은 장애는 이 안에 회복되는 경우가 많음. 공지 페이지만 제공. 승인자는 이 동안 아래 Q0~Q4를 확인 |
| T0 + 20분 | **결정 마감.** Q0~Q4가 모두 전환하는 쪽이면 바로 전환(2장), 아니면 공지 유지 |

### 1-3. 승인자가 확인하는 것

| 질문 | 볼 곳 | 전환하는 쪽 답 |
| --- | --- | --- |
| Q0. 실행할 사람이 있나? | 응답한 인원 | 진행자 대응 가능 (0-1 준비 완료) |
| Q1. 우리 잘못인가? | GitHub 머지 이력 (CloudTrail·AWS Argo CD는 서울이라 안 보일 수 있음) | 변경 없음 |
| Q2. AWS 리전 장애인가? | 서비스 다운 알람, **서울 AWS API 확인 (아래)**, AWS Health Dashboard | 서비스 다운 알람 계속 ALARM **+ 서울 API 확인 실패** (또는 AWS Health에 서울 이벤트), 20분 동안 개선 없음 |
| Q3. GCP로 옮길 수 있나? | GCP Cloud Monitoring 대시보드 `vetcore_dr` (DMS 복제 지연, VPN 터널), 복제 지연 알람 | **T0 직전** 지연 ≤ 60초, **T0 직전** VPN 정상 (장애 뒤 터널이 끊기는 것은 정상) |
| Q4. 인원이 충분한가? | 응답한 인원 | 승인자·진행자 2명 |

**서울 AWS API 확인 (Q2)** — 노트북**과** GCP 관리 VM 두 곳에서 실행 (스크립트 1단계가 VM 쪽을 자동 확인). AWS 관리 EC2(서울 안)에서는 하지 않음

```bash
aws ec2 describe-availability-zones --region ap-northeast-2 \
  --cli-connect-timeout 5 --cli-read-timeout 10 \
  --query 'AvailabilityZones[].State' --output text
```

| 결과 | 의미 | 판단 |
| --- | --- | --- |
| 정상 응답 (`available ...`) | 서울 API 살아 있음 | 리전 장애 아님 → 1-4 |
| timeout·연결 실패 (두 곳 모두) | 서울 API 응답 없음 | 리전 장애 |
| `ExpiredToken`·`AccessDenied`·로그인 만료 | 우리 인증 문제 | 다시 로그인 후 재확인 (장애 아님) |
| `no such host` (한 곳만) | 확인하는 쪽 DNS 문제 | 다른 곳 결과로 판단 |

### 1-4. 결정

| 상황 | 결정 |
| --- | --- |
| 최근 배포 후 장애 | 롤백 |
| 서울 API 정상 (Q2) | 리전 장애 아님 → 전환하지 않고 AWS 안에서 복구 (롤백, Multi-AZ) |
| T0 + 20분 안에 서비스 다운 알람 회복 | 기다림 |
| T0 직전 복제 지연 > 60초 또는 VPN 이상 (Q3) | 공지 유지. 리전 장애라 지연이 더 줄지 않음 → RPO 1분 초과(손실 범위)를 기록하고 전환할지 승인자가 결정 |
| 인원 1명 (Q4) | 공지 유지, 다른 인원 호출 후 대기 |
| **T0 + 20분에 Q0~Q4 모두 전환하는 쪽** | **전환 → 2장** |

---

## 2. 전환 (T0 + 20분 ~)

### 한눈에 보기

"스크립트" 칸은 `dr-failover.sh` 단계 번호 (0 사전 점검, 1 장애 판단·GKE 기동, 2 DNS 전환, 3 GKE 확인, 4 승격, 5 앱 전환).

| 순서 | 단계 | 담당 | 스크립트 | 완료 기준 |
| --- | --- | --- | --- | --- |
| 2-1 | 전환 선언·승인 | 승인자 | 1 | Slack 스레드에 "전환" + 시각 |
| 2-2 | GKE 기동 (2-1 직후) | 진행자 | 1·3 | web HEALTHY 2개 |
| 2-3 | AWS 상태 기록 (쓰기 차단 불가) | 승인자 | – | "서울 응답 없음, 차단 불가" 기록 |
| 2-4 | Route 53 전환 | 진행자 | 2 | `dig` → GCP LB IP (GCP 공지 페이지) |
| 2-5 | 복제 지연 기록 | 진행자 | 4 | T0 직전 지연 값·측정 시각 기록 (= RPO 추정) |
| 2-6 | Cloud SQL 승격 | 진행자 | 4 | `read_only = 0` (목표 5분) |
| 2-7 | 백업·PITR 켜기 | 진행자 | 4 | `True True db-custom-1-3840` |
| 2-8 | 앱 ↔ DB 연동 확인 | 진행자 | 4 | `dr.` `/dr-health` UP |
| 2-9 | 서비스 체크 | 진행자 | 5 | 체크리스트 통과 |
| 2-10 | GCP LB 앱 전환 | 진행자 | 5 | apex가 앱 응답 |
| 2-11 | 예약 재개 | 승인자 | – | GCP LB 5xx·지연 정상 (T0 + 40분 목표) |

### 2-1. 전환 선언·승인 — 승인자

- Slack 스레드에 "전환" + 시각 → 진행자에게 시작 지시

### 2-2. GKE 기동 — 진행자

스크립트가 GCP 관리 VM에서 직접 늘림 (PR 없음).

```bash
gcloud container clusters get-credentials vetcore-gcp-prod-pri-app-gke --zone=asia-northeast3-a --internal-ip
kubectl -n vetcore-prod scale deploy vetcore-web vetcore-was --replicas=2
```

- GKE에는 자동 확장(HPA·KEDA)이 없고 Argo CD 자동 동기화가 꺼져 있어 2개가 유지됨
- **Git(gitops `overlays/gcp-prod`)은 replicas 0 그대로** → Argo CD `vetcore-gcp-prod`는 OutOfSync가 정상. **전환 중·GCP 운영 중 아무도 Sync하지 않음** (Sync하면 0으로 내려가 서비스 중단). 시작 전에 팀에 공지
- 승격 전에는 Cloud SQL이 읽기 전용이라 WAS가 Ready가 아닐 수 있음 (정상). 2-8에서 다시 확인
- 완료 기준: GCP LB 백엔드 web HEALTHY 2개

### 2-3. AWS 상태 기록 (쓰기 차단 불가) — 승인자

리전 장애에서는 서울 EKS·SSM에 접속할 수 없어 **AWS 쓰기 차단(KEDA 일시정지)을 할 수 없음**. 하지 않고 기록만 남김.

- 사용자 쓰기: 서울이 응답하지 않아 쓰기가 되지 않음. 2-4 뒤에는 사용자가 GCP로 감. 단 DNS 전환은 쓰기 차단이 아님: CloudFront에 남은 연결·DNS 캐시로 일부 요청이 계속 CloudFront → AWS로 갈 수 있음 → **서울 복구 직후 AWS WAS 0(3-1) 전까지 예약 쓰기도 소량 AWS RDS에 들어갈 수 있음** (알려진 한계, TTL 60초·복구까지 시간이 길어 가능성은 낮음)
- 스케줄러 쓰기 (메일 `MailDispatcher`·`ReminderJob`, 앱의 스케줄러는 메일 관련뿐): 장애 중에는 서울이 죽어 실행되지 않음. **서울이 복구된 직후 AWS WAS 0(3-1) 전까지 짧은 시간 동안 메일이 나갈 수 있음** (중복 메일, 취소된 예약의 알림) → 알려진 한계 (팀 공지). 예약 등 다른 데이터에는 영향 없음. RDS `mail_outbox` 변경은 페일백 때 Cloud SQL 덤프로 복원하면서 덮어써짐
- 완료 기준: Slack에 "서울 응답 없음, AWS 쓰기 차단 불가 (서울 복구 시 첫 작업으로 AWS WAS 0)" + 시각

### 2-4. Route 53 전환 — 진행자

**Route 53 전환용 헬스체크를 CLI로 반전** (Route 53은 글로벌 서비스, us-east-1).

1. 전환용 헬스체크 ID 준비
    - **평소에 미리 확인해 팀 비공개 메모에 기록** (공개 레포에 넣지 않음): `terraform -chdir=envs/aws-prod output -raw traffic_health_check_failover_id`. 스크립트는 `HC_FAILOVER_ID`로 받음
    - 메모가 없으면 스크립트가 Route 53에서 찾음: `aws route53 list-health-checks --region us-east-1 --query 'HealthChecks[?HealthCheckConfig.Disabled==\`true\`].Id' --output text` (전환용은 항상 disabled)
2. 전환 (invert `false → true`)

    ```bash
    aws route53 update-health-check --region us-east-1 \
      --health-check-id <전환용 헬스체크 ID> --inverted
    aws route53 get-health-check --region us-east-1 \
      --health-check-id <전환용 헬스체크 ID> \
      --query 'HealthCheck.HealthCheckConfig.[Disabled,Inverted]' --output text   # True True
    ```

- 완료 기준: `dig +short bespin-core.cloud` → GCP LB IP (`gcloud compute addresses describe vetcore-gcp-prod-pub-web-lb-ip --global --format='value(address)'`, TTL 60초 후). 이때 사용자는 GCP LB 공지 페이지를 봄
- Terraform state와 달라짐 → 서울 복구 뒤 aws-prod plan은 반드시 전환 `-var` 두 개(`traffic_dr_failover_active=true`, `traffic_dr_failover_confirm=SWITCH-TO-GCP`)를 붙여서 실행 (빠뜨리면 AWS로 원복됨). 3장 참고

### 2-5. 복제 지연 기록 — 진행자

DMS 원본(RDS)이 응답하지 않아 복제 지연은 더 줄지 않음. **0을 기다리지 않고**, T0 직전 값을 기록한 뒤 바로 승격.

1. 스크립트가 Cloud Monitoring `replica_lag`에서 **T0 직전 마지막 값**을 읽어 기록 (T0는 타임라인 또는 `T0_AT`, 없으면 입력). 장애 뒤에는 지표가 끊기거나 값이 커질 수 있으므로 T0 직전 값을 씀
2. 이 값은 **RPO 추정**: `replica_lag`는 복제본이 받은 트랜잭션의 적용 지연이라, 원본에서 커밋됐지만 복제본에 도착하지 못한 변경은 나타나지 않음. 스크립트는 값과 **측정 시각**(T0 몇 초 전 값인지)을 같이 기록. 60초 이하면 "RPO 1분 이내 추정", 확정은 정합성 확인으로 함
- 완료 기준: "T0 직전 지연 N초" 기록

### 2-6. Cloud SQL 승격 — 진행자

```bash
gcloud database-migration migration-jobs promote vetcore-gcp-prod-sec-db-dms-job \
  --region=asia-northeast3
```

- 확인
    - `gcloud database-migration migration-jobs describe vetcore-gcp-prod-sec-db-dms-job --region=asia-northeast3 --format='value(state)'` → `COMPLETED`
    - 관리 VM에서 `SELECT @@global.read_only;` → `0`
- **확인 필요 (미검증)**: 원본(RDS)에 접속이 끊기면 DMS 작업이 `FAILED`로 바뀜 (12/12 RDS 재시작 때 확인). Google 문서(migration job 상태표)상 `FAILED`(Failed in CDC)에서도 Promote 가능. 다만 우리는 `RUNNING`(CDC)에서만 승격해 봤고 **`FAILED`에서는 직접 시험하지 않음**. 실패하면 오류 메시지를 기록하고 승인자에게 보고
- 완료 기준: `read_only = 0` 시각 기록.
- 승격 후: RDS 보안 그룹의 `gcp_dms` 규칙은 그대로 둠 (서울이 죽어 바꿀 수도 없음). DMS 재구성에도 필요

### 2-7. 백업·PITR 켜기 — 진행자

상세: `modules/gcp/db` README "승격 후"

- 사양은 올리지 않음 (`db-custom-1-3840` 유지). 검증 환경이라 사양을 줄여 적용 (2026-12 멘토링)

1. 버킷 tfvars 두 줄 변경 → 업로드 (스크립트가 바뀌는 줄을 보여 주고 확인 받음)
    - `db_enable_dms = false`, `db_backup_enabled = true`
2. `make plan DIR=envs/gcp-prod OUT=dr.tfplan EXTRA="-var=enable_cluster_resources=true -target=module.db"`
    - **삭제 4개**(DMS 작업, 연결 프로필 2개, 복제 지연 알림 정책) + **변경 1개**(`google_sql_database_instance.standby` 백업 설정)만인지 확인. Cloud SQL 교체·삭제가 보이면 중단 (스크립트가 자동 검사)
3. apply — **시작·끝 시각 기록**
4. 확인: `gcloud sql instances describe vetcore-gcp-prod-sec-db-sql-standby<접미사> --format='value(settings.backupConfiguration.enabled,settings.backupConfiguration.binaryLogEnabled,settings.tier)'` → `True True db-custom-1-3840`
5. **첫 백업이 끝나기를 기다리지 않고** 다음 단계로 감. 첫 백업은 전체 백업이라 오래 걸릴 수 있음 → 끝난 시각만 나중에 기록 (`gcloud sql backups list --instance=vetcore-gcp-prod-sec-db-sql-standby<접미사>`)

### 2-8. 앱 ↔ DB 연동 확인 — 진행자

- `curl -s https://dr.bespin-core.cloud/dr-health` → `UP` (쓰기 가능일 때만 UP)
- GKE 파드 Ready: `kubectl -n vetcore-prod get pods`
- 완료 기준: `/dr-health` UP

### 2-9. 서비스 체크 — 진행자

`https://dr.bespin-core.cloud` 에서 (목표 3분)

1. 로그인
2. 병원·일정 조회
3. 테스트 예약 생성 → 취소
4. 정원 초과 예약이 거부되는지
- 완료 기준: 체크리스트 통과. 실패하면 2-10 진행하지 않고 승인자에게 보고 (공지 유지)

### 2-10. GCP LB 앱 전환 — 진행자

1. 버킷 tfvars에 `traffic_serve_app = true` 추가 → 업로드 (2-7에서 바꾼 두 줄이 같이 들어 있는지 스크립트 화면에서 확인)
2. `make plan DIR=envs/gcp-prod OUT=app.tfplan EXTRA="-var=enable_cluster_resources=true -target=module.traffic.google_compute_url_map.https"`
    - `enable_cluster_resources` 기본값이 false → 빠뜨리면 precondition 실패
    - URL map 기본 경로 `bb-notice → bs-app` 변경만인지 확인 (스크립트가 자동 검사)
3. apply → 반영 약 3분
- 완료 기준: `curl -sI https://bespin-core.cloud` 가 앱 응답 → 승인자에게 보고

### 2-11. 예약 재개 — 승인자

- 재개 선언, 시각 기록 (T0 + 40분 목표 대비 실측), 사용자 공지 갱신
- 완료 기준: GCP Cloud Monitoring 외부 LB 지표 5xx·지연 정상 (트래픽이 GCP로 왔으므로 서울 Grafana로는 볼 수 없음)

---

## 3. 전환 후 정리

- 상태 기록: Route 53 전환용 헬스체크를 CLI로 바꿈 (2-4, aws-prod state와 다름), GKE replicas를 kubectl로 바꿈 (2-2, Git과 다름 → Sync 금지 유지), gcp-prod `-target` apply 두 번 (2-7, 2-10)
- `-target`을 쓴 두 gcp-prod apply → 장애 정리 후 `-target` 없이 전체 plan으로 남은 차이 확인
- 측정값 기록: 각 단계 시작·끝, T0 직전 복제 지연·측정 시각(RPO 추정), 승격 소요, 2-7 apply 소요, 첫 백업 소요, GKE Ready까지, 전체 RTO
- `modules/gcp/db` README "확인 필요"의 승격 후 항목 채우기

### 3-1. 서울 복구 시 첫 작업 — 진행자 (다른 어떤 작업보다 먼저)

서울이 복구되면 AWS WAS(KEDA 최소 2개)가 자동으로 다시 뜸. Cloud SQL이 이미 승격돼 있으므로 쓰기 가능한 DB가 둘이 됨 → **가장 먼저 AWS WAS 0**.

1. 서울 API 확인(1-3)이 정상으로 바뀌면 바로 AWS 관리 EC2(SSM)에서 KEDA 일시정지

    ```bash
    kubectl -n vetcore-prod annotate scaledobject vetcore-was-scaler autoscaling.keda.sh/paused-replicas=0 --overwrite
    kubectl -n vetcore-prod get rollout vetcore-was     # DESIRED·CURRENT 0
    kubectl -n vetcore-prod get pods -l app=vetcore-was # 파드 없음
    ```

    - `kubectl scale` 금지 (KEDA가 되돌림)
2. aws-prod plan은 전환 `-var` 두 개를 붙여 실행하고, Route 53 쪽이 `terraform_data.dr_switch_guard` 외에 바뀌지 않는지 확인 (2-4에서 CLI로 바꾼 값과 맞춤)
3. 복구 순간부터 WAS 0까지 나간 메일·AWS에 들어온 예약 쓰기가 있는지 기록 (알려진 한계, 2-3). RDS 쪽 변경은 페일백 복원 때 덮어써짐
- 완료 기준: AWS WAS 파드 0개, 시각 기록 (서울 복구 시각과의 차이 = 공백 시간) → 승인자에게 보고

---

## 4. 리허설 방식 (리전 장애 흉내)

실제 서울 리전을 죽일 수 없으므로 아래처럼 맞춤. 스크립트는 `--inject`(장애 주입부터) 또는 `--rehearsal --decided`(판단 이후부터).

| 실제 리전 장애 | 리허설 |
| --- | --- |
| 서울 서비스 다운 | DNS Firewall을 VPC에 연결 (RDS 주소 NXDOMAIN) + AWS WAS 파드 재시작 → AWS WAS가 RDS에 접속 못 함 (쓰기도 없음). 장애 주입만 서울 SSM 사용 |
| 서울 API 응답 없음 | 1-3 서울 API 확인을 **가짜 주소로 실행**해 실패를 확인: `aws ec2 describe-availability-zones --region ap-northeast-2 --endpoint-url https://192.0.2.1 --cli-connect-timeout 5` → timeout 이면 "리전 장애로 판단" 기록 |
| 서울 AWS를 쓸 수 없음 | 전환 중 SSM·KEDA·aws-prod Terraform을 **쓰지 않음**. Route 53은 2-4 CLI로 전환 |
| DMS 원본 응답 없음 | 원본은 살아 있음 (DNS Firewall은 GCP → RDS 복제에 영향 없음). 2-5는 T0 직전 값만 기록 |
| 서울 복구 | **DNS Firewall 해제 = 서울 복구.** 해제 **전에** 3-1(AWS WAS 0)을 먼저 실행 |

- 리허설 동안 팀에 **GKE Argo CD `vetcore-gcp-prod` Sync 금지** 공지 (2-2)
- 리허설로 검증되지 않는 것: 원본이 죽었을 때의 DMS promote(2-6), 서울 API가 실제로 죽었을 때의 로그인·CLI 동작, 서울 복구 순서에 따른 스케줄러 쓰기 공백(2-3)

---

- 페일백은 노션 "페일백 방안" 문서 참고
