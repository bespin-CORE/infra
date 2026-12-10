# modules/gcp/db

GCP DR 대기 DB: Cloud SQL MySQL 8.4 (Enterprise, 단일 존, 사설 IP만) + GCP DMS 연속 복제 (RDS → VPN → Cloud SQL).
기준: `docs/DB 규칙.md` 1·2·3·7·8·9장.

## 만드는 것

| 리소스 | 조건 | 비고 |
|---|---|---|
| Cloud SQL `vetcore-gcp-prod-sec-db-sql-standby` | 항상 | 사설 IP(PSA 대역)만, 삭제 보호 2중, 백업은 `backup_enabled` |
| Secret Manager `vetcore-prod-db-app` | 항상 | 빈 항목만. 값은 사람이 등록 |
| Secret Manager `vetcore-prod-db-repl` + CI plan SA 읽기 권한 | 항상 | RDS 복제 계정 비밀번호. 값은 사람이 등록, DMS 원본 프로필이 읽음 |
| DMS 원본·대상 연결 프로필, 연속 이전 작업 | `enable_dms = true` | 대상은 위 Cloud SQL (비어 있어야 함) |

만들지 않는 것: PSA 대역·비공개 서비스 연결·VPN (`modules/gcp/vpc`, `modules/gcp/vpn`), 페일백 덤프 GCS 버킷·AWS WIF (GCS 업로드 인증 결정 보류 중), 복제 지연 알람 (알람 작업 때 추가), 비밀번호.

## 선행 조건

- GCP: 팀 코드가 만듦
  - API 사용 설정: `bootstrap/gcp`
  - PSA 대역·비공개 서비스 연결·커스텀 경로 내보내기: `modules/gcp/vpc`
  - Cloud Router PSA 대역 광고: `modules/gcp/vpn` (`envs/gcp-prod` 의 `extra_advertised_ranges`)
- AWS: VPN 터널·BGP UP, envs/aws-prod tfvars에 vpn_gcp_psa_cidr = "10.30.0.0/20"
- RDS (관리 EC2에서 사람이 실행): binlog 보존 24시간 (VPN·복제 크리티컬 알람으로 즉시 대응 전제, 근거는 `docs/DB 규칙.md` 8장), 복제 계정 `vetcore_repl`

```sql
CALL mysql.rds_set_configuration('binlog retention hours', 24);
CREATE USER 'vetcore_repl'@'%' IDENTIFIED BY '<비밀번호>';
GRANT REPLICATION SLAVE, REPLICATION CLIENT, SELECT, SHOW VIEW, EXECUTE, TRIGGER, LOCK TABLES, RELOAD ON *.* TO 'vetcore_repl'@'%';
```

- `LOCK TABLES`: DMS 가 전체 덤프를 직접 뜨는 managed dump(`dump_path` 없음)에 필요 (DMS 문서 Amazon RDS 원본)
- `RELOAD`: 필요함. 문서에는 `GTID_MODE = ON` 일 때만이라고 되어 있으나, 이 구성(연속 복제, RDS `gtid-mode = OFF_PERMISSIVE`)에서 verify 가 `missing 'RELOAD'` 로 실패함 (2026-12-08 실측)
- 비밀번호 32자 이하, 계정에 `BACKUP_ADMIN` 권한이 없어야 함 (`SHOW GRANTS FOR 'vetcore_repl'@'%';` 로 확인)

## 사용

```hcl
module "db" {
  source = "../../modules/gcp/db"

  # common_variables (cloud·dr_role 은 GCP 값으로)
  project       = var.project
  env           = var.env
  cloud         = module.naming.default_labels["cloud"]
  dr_role       = module.naming.default_labels["dr_role"]
  team          = var.team
  owner         = var.owner
  cost_center   = var.cost_center
  managed_by    = var.managed_by
  tier          = "db"
  lifecycle_tag = var.lifecycle_tag
  part          = "data"

  region            = var.gcp_region
  network_id        = module.vpc.network_id
  psa_connection_id = module.vpc.psa_connection_id # PSA 연결 → Cloud SQL 순서 보장

  cloudsql_tier               = var.db_cloudsql_tier
  cloudsql_name_suffix        = var.db_cloudsql_name_suffix # DMS 재구성 때만 (예: -r2)
  enable_dms                  = var.db_enable_dms
  rds_source_host             = var.db_rds_source_host     # tfvars (AWS state 를 읽지 않음)
  migration_job_desired_state = var.db_dms_desired_state
  backup_enabled              = var.db_backup_enabled      # 승격 후 true
  deletion_protection         = var.db_deletion_protection # 기본 true
}
```

PSA 대역 이름은 입력으로 받지 않고 naming 값(`vetcore-gcp-prod-sec-db-psa`)을 씀. `modules/gcp/vpc` 와 같은 값.

## 구축 순서

변수 이름은 `envs/gcp-prod` 루트 기준 (버킷 tfvars 에 적는 이름). 모듈 입력 이름(`enable_dms` 등)을 tfvars 에 적으면 경고만 나고 무시됨.

1. `db_enable_dms = false` 로 apply → Cloud SQL 생성
2. root 계정 생성 (Terraform state 에 남기지 않음). Terraform 이 인스턴스를 만들 때 비밀번호 없는 기본 `'root'@'%'` 를 지우므로 먼저 `create`
   - `users create` 에는 `--prompt-for-password` 가 없음 (`--password=값` 은 셸 히스토리에 남음) → 계정만 만들고 바로 `set-password` 로 프롬프트 입력

   ```bash
   gcloud sql users create root --host=% --instance=<instance_name>
   gcloud sql users set-password root --host=% --instance=<instance_name> --prompt-for-password
   ```
3. 복제 계정(`vetcore_repl`) 비밀번호를 Secret Manager `vetcore-prod-db-repl` 에 등록 (콘솔 → 새 버전). Terraform·tfvars·`TF_VAR_` 로 넘기지 않음
   - 비밀번호 문자열만 넣음 (AWS 시크릿이 JSON 이어도 `password` 값만). 앞뒤 공백·줄바꿈 없이
   - 버킷 tfvars 에 `db_enable_dms = true`, `db_rds_source_host = "<RDS 엔드포인트>"` → plan(3 to add) → apply (작업은 `NOT_STARTED`). 시크릿 값이 없으면 plan 이 시크릿 읽기에서 실패함
   - plan 파일에 복제 계정 비밀번호가 평문으로 들어감 → apply 후 바로 삭제 (`apply gcp.tfplan && rm -f gcp.tfplan`)
4. **대상 강등 (verify·시작 전에 필수)**. 기존 Cloud SQL 을 대상으로 쓰면 DMS 가 먼저 복제본으로 바꿔야 함. 안 하면 verify 가 `FAILED_PRECONDITION: Destination has to be demoted` 로 실패
   `gcloud database-migration migration-jobs demote-destination <job> --region=asia-northeast3`
   - 비동기(`done: false` 로 바로 돌아옴). 약 100초 후 Cloud SQL 이 `READ_REPLICA_INSTANCE` 가 됨. root 계정은 남음
   - 강등 후 `terraform plan` = 변경 없음 확인 (2026-12-08 확인)
5. 작업 검증: `gcloud database-migration migration-jobs verify <job> --region=asia-northeast3`
   - 비동기. 결과는 `gcloud database-migration operations describe <operation> --region=asia-northeast3` 의 `error` 로 확인 (없으면 통과, 약 30초)
   - 연결(VPN·SG·비밀번호)·복제 계정 권한·binlog 설정을 검사함. 권한 누락은 `AUTHENTICATION_FAILURE ... missing '<권한>'` 으로 나옴
6. 버킷 tfvars 에 `db_dms_desired_state = "RUNNING"` → plan(1 change) → apply → **상태가 실제로 바뀌었는지 조회로 확인** (DMS 가 요청을 조용히 무시한 적 있음, PoC)
   `gcloud database-migration migration-jobs describe <job> --region=asia-northeast3 --format='value(state,phase)'`
   - `STARTING` → `RUNNING / FULL_DUMP` → `RUNNING / CDC`. 전체 적재 동안 RDS 부하가 생기므로 성능 테스트와 겹치지 않게
   - RDS 원본은 시작 시점에 쓰기가 없어야 함 (DMS 문서: 1분 미만 쓰기 중단, 쓰기가 계속되면 `Timeout waiting for no write traffic on the source`)
7. CDC 진입 후 앱 계정 생성 (복제 시작 중에는 409). 2번과 같이 만들고 바로 프롬프트로 비밀번호 설정 → GCP Secret Manager `vetcore-prod-db-app` 값 등록
   `gcloud sql users create vetcore_app --host=% --instance=<instance_name>` → `gcloud sql users set-password vetcore_app --host=% --instance=<instance_name> --prompt-for-password`
   - CDC 중(`READ_REPLICA_INSTANCE`)에도 생성·비밀번호 설정 됨 (2026-12-09 확인). DMS 상태 영향 없음
   - 시크릿 값은 JSON: `MYSQL_URL`(AWS 값에서 호스트만 Cloud SQL 사설 IP 로), `MYSQL_USER`, `MYSQL_PASS`(AWS 와 같음)
8. **CDC 중 `terraform plan` = 변경 없음** 확인

## 승격 후 (DR 전환, DB 규칙 9장 5번)

승격은 런북대로 `gcloud database-migration migration-jobs promote` (Terraform 이 아님). 승격이 끝나면 **LB 를 앱으로 돌리기 전에** 아래를 apply.

1. 버킷 tfvars(`gs://<STATE_BUCKET>/tfvars/gcp-prod/terraform.tfvars`) 두 줄 변경 → 업로드 (`envs/gcp-prod` README "2단 tfvars 업로드")

   ```hcl
   db_enable_dms     = false              # 끝난 DMS 작업·연결 프로필 정리 (이유는 아래)
   db_backup_enabled = true               # 자동 백업 + PITR 7일
   ```

   - **사양(`db_cloudsql_tier`)은 올리지 않음** (`db-custom-1-3840` 유지, 2026-12 멘토링). 검증 환경이라 사양을 줄여 적용. 사양 변경 재시작이 없어 RTO 가 짧아짐
   - 사양 변경 재시작이 없으므로, 앱 계정 재생성 뒤 기존 세션은 WAS 파드 재시작으로 끊음 (`DROP USER` 는 기존 세션을 끊지 않음, DB 규칙 9장 4번)
   - **코드 기본값 수정이나 `-var` 로 바꾸지 않음**. 버킷 tfvars 가 그대로면 다음 사람의 apply 가 백업 끄기로 되돌림. 코드 수정은 PR 이 필요해 RTO 안에 못 끝냄

2. `module.db` 만 대상으로 plan (다른 모듈의 apply 안 된 변경이 섞이지 않게)

   ```bash
   make plan DIR=envs/gcp-prod OUT=dr.tfplan EXTRA="-target=module.db"
   ```

   plan 이 아래와 같은지 확인. 이 밖의 변경(특히 Cloud SQL 교체·삭제)이 보이면 apply 하지 않음
   - 삭제 3개: `google_database_migration_service_migration_job.this[0]`, `google_database_migration_service_connection_profile.rds_source[0]`, `google_database_migration_service_connection_profile.cloudsql_dest[0]`
   - 변경 1개: `google_sql_database_instance.standby` 의 `backup_configuration` (백업·binlog 켜기, 보존 7일)
3. `terraform -chdir=envs/gcp-prod apply dr.tfplan` (plan 파일에 변수 값이 들어 있어 tfvars 없이 적용됨)
4. 켜졌는지 확인 → `True True db-custom-1-3840`
   `gcloud sql instances describe <instance_name> --format='value(settings.backupConfiguration.enabled,settings.backupConfiguration.binaryLogEnabled,settings.tier)'`
   - 첫 백업은 전체 백업이라 오래 걸릴 수 있음 → 끝나기를 기다리지 않고 전환을 이어 감. 끝난 시각만 기록 (`gcloud sql backups list --instance=<instance_name>`)
5. 장애가 정리되면 `-target` 없이 전체 plan → 남은 차이가 없는지 확인 (`-target` 은 예외 상황용)

- `db_enable_dms = false` 를 같이 바꾸는 이유
  - 승격으로 작업 상태는 `COMPLETED` 인데 코드에는 `desired_state = "RUNNING"` 이 남아 차이가 생김
  - 원본 프로필이 장애 난 RDS 를 계속 가리킴
- 연결 프로필을 지워도 Cloud SQL 은 지워지지 않음 (삭제 보호 2중)
- 전제: GCP state 가 GCS 에 있어야 함 (AWS 장애 중에도 state 읽기·잠금). 장애 중 apply 할 사람·환경은 런북에 미리 정함
- 페일백 뒤 DMS 재구성은 **새 Cloud SQL** 대상으로 함 (승격된 인스턴스 재사용 안 함) → 아래 "DMS 재구성"

## DMS 재구성 (승격 후 다시 복제를 걸 때)

승격한 인스턴스는 DMS 대상으로 다시 쓸 수 없음 (대상은 빈 인스턴스여야 함). 지운 Cloud SQL 이름은 약 1주일 재사용할 수 없으므로, 승격된 인스턴스는 **state 에서 분리해 보관**하고 **접미사를 붙인 새 이름**으로 만듦.

전제: 페일백이 끝나 RDS 가 다시 원본(AWS 로 트래픽 복귀). RDS 보안 그룹의 GCP PSA 대역 규칙이 남아 있음.

0. 팀 채널에 "gcp-prod apply 금지 (DMS 재구성 중)" 공지. 3번 apply 가 끝날 때까지 유지
1. 승격된 인스턴스 이름을 확인해 팀 채널·진행 기록에 남기고, state 를 백업한 뒤 분리 (인스턴스는 그대로 남음. 삭제 보호도 그대로)
   - 5번은 CDC 안정 뒤라 1번과 시간 차이가 큼. 재구성할 때마다 이름이 달라지므로(원래 이름 → `-r2` → `-r3`) 여기서 기록한 이름을 5번에 씀
   - 백업 파일에는 DMS 원본 프로필 비밀번호가 평문으로 들어 있음 ("주의" 첫 항목) → 레포 밖 비공개 위치에 두고 3번 apply 성공 후 삭제. state 버킷은 버전 관리가 켜져 있어 이전 버전으로도 되돌릴 수 있음

   ```bash
   terraform -chdir=envs/gcp-prod output -raw db_instance_name   # 이 이름을 기록
   terraform -chdir=envs/gcp-prod state pull > ~/gcp-prod-before-rm.tfstate
   terraform -chdir=envs/gcp-prod state rm 'module.db.google_sql_database_instance.standby'
   ```

2. 버킷 tfvars 변경 → 업로드

   ```hcl
   db_cloudsql_name_suffix = "-r2"         # 다음 재구성 때는 -r3. 한 번 정한 뒤 되돌리지 않음 (바꾸면 인스턴스 교체)
   db_enable_dms           = true
   db_backup_enabled       = false         # 복제본은 백업을 켤 수 없음
   db_dms_desired_state    = "NOT_STARTED"
   ```

3. `module.db` plan → **추가 4개만**(Cloud SQL 1, 연결 프로필 2, 이전 작업 1)인지 확인. 삭제·교체가 보이면 apply 하지 않음

   ```bash
   make plan DIR=envs/gcp-prod OUT=gcp.tfplan EXTRA="-target=module.db"
   terraform -chdir=envs/gcp-prod apply gcp.tfplan && rm -f envs/gcp-prod/gcp.tfplan
   ```

4. 이후는 "구축 순서" 2번(root)·4번(대상 강등)·5번(검증)·6번(RUNNING)·7번(앱 계정)·8번(plan 변경 없음)과 같음. `<instance_name>` 은 새 이름
   - 6번 시작 시점에 RDS 쓰기가 없어야 함 (1분 미만). AWS 가 서비스 중이므로 시작 시각을 팀에 공지
   - 7번 시크릿 `vetcore-prod-db-app` 은 **새 사설 IP** 로 `MYSQL_URL` 을 바꿔 새 버전 등록 → 바로 GKE 에 반영 (ExternalSecret `refreshInterval` 이 1h 라 그대로 두면 최대 1시간 늦음)

     ```bash
     kubectl annotate externalsecret vetcore-db-app -n vetcore-prod force-sync=$(date +%s) --overwrite
     kubectl delete pod -n vetcore-prod -l app=vetcore-was   # WAS 파드가 떠 있을 때만 (평소 replicas 0 이면 할 일 없음)
     ```
   - 새 Cloud SQL 이 `READ_REPLICA_INSTANCE` 이고 RDS 에 쓴 행이 넘어오는지 확인 (건수만으로는 전체 적재와 구분 안 됨)
5. CDC 가 안정되면 승격됐던 인스턴스 삭제 (Terraform 밖이므로 팀 채널에 공지 후 진행)

   ```bash
   # 1번에서 기록한 이름. CLOUD_SQL_INSTANCE(승격됨)여야 함. READ_REPLICA_INSTANCE 면 지금 쓰는 복제본이니 멈춤
   gcloud sql instances describe <1번에서 기록한 이름> --format='value(name,instanceType)'
   gcloud sql instances patch <1번에서 기록한 이름> --no-deletion-protection
   gcloud sql instances delete <1번에서 기록한 이름>
   ```

- 인스턴스 이름이 바뀌므로 모니터링 대시보드·알림에서 인스턴스 이름을 쓰는 곳이 있으면 담당(⑤)에게 알림

## 주의

- **DMS 원본 프로필 비밀번호가 state 에 평문으로 남음** (provider 에 write-only 필드 없음). state 버킷 접근 권한을 좁게 유지
- `envs/gcp-prod` 를 plan·apply 하는 사람·CI 는 `vetcore-prod-db-repl` 을 읽을 수 있어야 함 (`db_enable_dms = true` 동안). CI plan SA 는 이 모듈이 권한을 줌, 사람은 Owner 또는 `roles/secretmanager.secretAccessor`
- **CDC 중에는 복제 계정(`vetcore_repl`) 비밀번호를 바꾸지 않음**. provider 에서 `mysql.password` 가 ForceNew 라 Secret Manager 에 새 버전만 추가해도(최신 버전을 읽음) 다음 apply 에서 원본 프로필이 삭제 후 재생성됨 (작업이 쓰는 중이라 apply 실패 또는 복제 중단). 꼭 바꿔야 하면 작업 중지 → 프로필·작업 재생성 절차로 진행 (이전 작업 대상은 비어 있어야 하므로 새 Cloud SQL 필요)
- `ignore_changes` 의 복제 관련 항목(`master_instance_name`, `replica_configuration`, `instance_type`, DMS 가 붙이는 라벨 `goog-dms-instance`)은 DMS 강등·승격 때문에 둠. 다른 팀원이 `envs/gcp-prod` 를 apply 해도 복제본을 건드리지 않게 하기 위함
- 백업 설정은 `backup_enabled = true` 일 때만 코드에 들어감. DMS 가 복제 중 대상의 백업·PITR 을 기본값으로 바꾸는데(DMS 문서 "Terraform configuration drift"), 블록이 없으면 Terraform 이 이를 되돌리지 않음. 복제 중인 Cloud SQL 은 replica 라 자동 백업을 켤 수 없음 (Cloud SQL 문서)
- 복제 중에는 이 인스턴스의 `cloudsql_tier` 등 사양을 바꾸지 않음 (재시작). 평소 사양은 DMS 시작 전에 확정 (승격 후에도 유지)
- Cloud SQL 이름은 삭제 후 약 1주일 재사용할 수 없음 → 재구성 때는 `db_cloudsql_name_suffix` 로 새 이름 ("DMS 재구성")

## 확인 필요 (팀 프로젝트 첫 DMS 실행에서 채움)

- [x] `desired_state = "RUNNING"` 만으로 대상 강등까지 되는지 → **안 됨**. `demote-destination` 을 먼저 실행해야 verify·시작 가능 (구축 순서 4번, 2026-12-08)
- [ ] 강등 후·승격 후 plan 에 남는 차이 → `ignore_changes` 목록 확정 (DMS 가 바꾼 백업 설정이 차이로 안 나오는지 포함)
  - 강등 후: **변경 없음** (2026-12-08)
  - CDC 중: DMS 가 `user_labels` 에 `goog-dms-instance = "true"` 를 붙여 차이 1건 → `ignore_changes` 에 이 키 추가 후 **변경 없음**
  - 승격 후: 미확인
- [ ] 승격 후 두 줄 변경 plan 이 "삭제 3개 + 변경 1개" 뿐인지, apply 소요 시간 (DMS 삭제·백업 켜기, RTO 40분 안에 드는지), 백업 켜기로 재시작이 생기는지, 첫 백업 소요 시간
- [ ] 평소 사양(1 vCPU)으로 부하 중 CDC 지연이 RPO 60초 안인지 (넘으면 평소 사양을 올림)
- [x] VPN 경유 실측값 (전체 적재, CDC 진입, DML·DDL 지연)
  - 2026-12-08: `start` 요청 08:58:07 → `STARTING` → `FULL_DUMP` 09:00:12 (약 2분) → **CDC 09:09:34 (시작부터 약 11분 30초, 전체 적재 약 9분 20초)**. 유휴 상태 `replica_lag` 0초
  - 2026-12-09 (AWS 관리 EC2에서 RDS에 쓰고 Cloud SQL 조회, 유휴 상태): **DML 86~90ms (5회), DDL(`ADD COLUMN`) 80ms**. 측정값에 mysql 접속 시간 포함 → 실제 지연은 이보다 작음. 새로 만든 DB·`DROP DATABASE`도 넘어감
  - 2026-12-09 쓰기 부하 (같은 방식, 동시 50연결로 INSERT 1000건 = 약 15.8초, 초당 약 63건): **쓰기 끝 직후 81ms 안에 1000건 전부 반영**, 구간 내 `replica_lag`·`seconds_behind_master` 0초. 쓰기 속도는 EC2가 건마다 새로 접속하는 비용 때문이고 RDS CPU는 약 5%

## 복제 지연 알림 (`monitoring.tf`)

- 이 모듈은 Cloud SQL 읽기 복제본(`master_instance_name`)이 아니라 **DMS 연속 이전 작업 → Cloud SQL(대상, 복제본으로 강등)** 구조입니다. 그래서 Cloud SQL 복제본 지표를 씁니다.
- 지표: `cloudsql.googleapis.com/database/replication/replica_lag` (초, `resource.label.database_id = "<프로젝트 ID>:<인스턴스 이름>"`).
- 조건: 60초 평균 `> replication_lag_threshold_sec`(기본 60초) 가 300초 지속 → `critical_notification_channels` (Critical, RPO 영향).
- `enable_dms = false` 이거나 채널 목록이 비어 있으면 만들지 않습니다. 승격 뒤에는 복제본이 아니라 값이 나오지 않아 울리지 않고, 승격 절차에서 `db_enable_dms = false` 로 바꾸면 정책도 같이 지워집니다.
