#!/usr/bin/env bash
# =============================================================================
# dr-failover.sh (공통 함수: dr-lib.sh) — AWS(서울) → GCP DR 전환 반자동 스크립트
#
# "사람이 판단하고, 실행은 스크립트가": 단계마다 상태를 확인하고 plan 을 검사한 뒤
# 사람이 y(또는 정해진 단어)를 입력해야 바뀌는 작업을 한다. 되돌릴 수 없는 승격은 PROMOTE 입력.
#
# 실행 위치: GCP 관리 VM (vetcore-gcp-prod-pri-cmn-vm-mgmt). 런북 기준 = 서울 리전 전체 장애
#   → 전환 단계에서 서울 AWS(SSM·KEDA·aws-prod Terraform)를 쓰지 않음. Route 53 은 CLI, Terraform 은 gcp-prod 만
#   GKE 기동: kubectl scale 로 직접 2개. Git 은 replicas 0 그대로 → Argo vetcore-gcp-prod Sync 금지. GKE_MODE=pr 이면 gitops PR
#   준비: gcloud auth login / gcloud auth application-default login / aws login --remote / gh auth login / ~/infra (main)
#         HC_FAILOVER_ID=<전환용 헬스체크 ID> (팀 비공개 메모. 없으면 Route 53 API 에서 찾음)
#         MGMT_ID=<서울 관리 EC2 인스턴스 ID> (팀 비공개 메모. --inject 리허설에서만)
#         GCP_PROJECT·GCP_STATE_BUCKET 은 gcloud 설정·infra Makefile 에서 읽음 (환경 변수로 바꿀 수 있음)
#
# 사용법
#   ./dr-failover.sh --only 0                 # 사전 점검만
#   ./dr-failover.sh                          # 실제 장애: 0단계부터
#   ./dr-failover.sh --inject                 # 리허설: 장애 주입 → 감지 → 판단 (서울 API 확인은 가짜 실패, 런북 4장)
#   ./dr-failover.sh --rehearsal --decided    # 리허설: 판단이 끝난 뒤부터
#   ./dr-failover.sh --from 4                 # 4단계부터 (중간에 멈췄을 때)
#   ./dr-failover.sh --dry-run                # 조회·plan 만. 헬스체크 반전·승격·PR·tfvars 업로드·apply 는 하지 않음
#
# 단계 (런북 2장)
#   0 사전 점검   1 장애 판단·T0 기록·전환 선언(T2) + GKE 기동   2 DNS 전환(T3, Route 53 CLI)
#   3 GKE HEALTHY 확인   4 승격
#   5 앱 전환 serve_app (T5)
#
# 기록: ~/dr-logs/failover-<시각>.log, ~/dr-logs/failover-<시각>-timeline.txt / apply 로그: ~/apply-logs/
# =============================================================================
set -uo pipefail

SCRIPT_TAG=failover
source "$(cd "$(dirname "$0")" && pwd)/dr-lib.sh"

# GKE 기동 PR 을 1단계(전환 선언) 직후에 만들어, 승인·머지가 2단계와 동시에 진행되게 함 ("표준 변경": replicas 두 줄)
GKE_PR_TITLE="chore(gcp-prod): DR 기동을 위해 web·was replicas 0 → 2 상향"
gke_pr_find() {
  gh pr list -R "$GITOPS_REPO" --state open --json number,title \
    --jq '[.[] | select((.title|contains("gcp-prod")) and (.title|contains("0 → 2")))][0] | select(.) | .number' 2>/dev/null
}
gke_pr_request() {
  local n BR MAIN_SHA FILE_JSON FILE_SHA NEW_B64
  if [ "$(gitops_replicas)" = "2 " ]; then ok "gitops main replicas 이미 2"; return 0; fi
  n=$(gke_pr_find)
  if [ -n "$n" ]; then
    say "열린 GKE 기동 PR: #$n"
  elif dry; then
    say "(dry-run) gitops PR 생성 생략"; return 0
  else
    echo "  열린 PR 이 없음. 팀 레포에 브랜치와 PR 을 만듭니다: $GITOPS_FILE web·was replicas 0 → 2"
    confirm_word "팀 gitops 레포에 GKE 기동 PR 생성" "PR"
    BR="dr/gcp-replicas-up-$TS"
    MAIN_SHA=$(gh api "repos/$GITOPS_REPO/git/ref/heads/main" --jq .object.sha)
    FILE_JSON=$(gh api "repos/$GITOPS_REPO/contents/$GITOPS_FILE")
    FILE_SHA=$(echo "$FILE_JSON" | jq -r .sha)
    NEW_B64=$(echo "$FILE_JSON" | jq -r .content | base64 -d \
      | awk '/path: \/spec\/replicas/{print; getline; sub(/value: 0/,"value: 2")} {print}' | base64 -w0)
    gh api -X POST "repos/$GITOPS_REPO/git/refs" -f ref="refs/heads/$BR" -f sha="$MAIN_SHA" >/dev/null || die "브랜치 생성 실패"
    gh api -X PUT "repos/$GITOPS_REPO/contents/$GITOPS_FILE" -f branch="$BR" -f sha="$FILE_SHA" -f content="$NEW_B64" \
      -f message="$GKE_PR_TITLE" >/dev/null || die "파일 변경 실패"
    gh pr create -R "$GITOPS_REPO" --base main --head "$BR" --title "$GKE_PR_TITLE" \
      --body "DR 전환 GKE 기동 (표준 변경). overlays/gcp-prod web·was replicas 0 → 2 두 줄만 변경. 승인자는 diff 가 이 두 줄인지만 확인 후 승인. 머지 후 Argo vetcore-gcp-prod Refresh·Sync." \
      || die "PR 생성 실패"
    n=$(gke_pr_find)
  fi
  local dec=""
  [ -n "$n" ] && dec=$(gh pr view "$n" -R "$GITOPS_REPO" --json reviewDecision --jq '.reviewDecision // "없음"' 2>/dev/null)
  say "PR #$n 승인 상태: ${dec:-?}"
  if [ "$dec" = APPROVED ]; then
    echo "  → 이미 승인됨. 지금 바로 squash 머지:"
  else
    echo "  → Slack 진행 공유 채널에 'GKE 기동 PR #$n 승인 부탁' 남기기. 승인되면 squash 머지:"
  fi
  echo "     gh pr merge $n -R $GITOPS_REPO --squash"
  if [ -z "$(grep -s '^P4_START ' "$TIMELINE")" ]; then mark P4_START "GKE 기동 PR #$n 승인 요청"; fi
}

# [영상용, 12/12] GKE 기동 방식. 기본 direct = PR 없이 관리 VM 에서 kubectl scale 로 web·was 2개
#   GKE Argo 자동 동기화가 꺼져 있어 되돌리지 않음. 단 Git(replicas 0)과 달라 OutOfSync → 팀원은 Sync 금지 (Sync 하면 0 으로 내려감)
#   GKE_MODE=pr 이면 예전처럼 gitops PR(0 → 2)
GKE_MODE="${GKE_MODE:-direct}"
gke_creds() { gcloud container clusters get-credentials "$GKE_CLUSTER" --zone="$GCP_ZONE" --project="$GCP_PROJECT" --internal-ip >/dev/null 2>&1; }
gke_live_replicas() { kubectl -n "$K8S_NS" get deploy vetcore-web vetcore-was -o jsonpath='{.items[*].spec.replicas}' 2>/dev/null; }
gke_scale_up() {
  gke_creds || die "GKE 접속 정보(get-credentials) 실패"
  local r; r=$(gke_live_replicas)
  if [ "$r" = "2 2" ]; then ok "이미 2개씩"; return 0; fi
  if dry; then say "(dry-run) kubectl scale 생략"; return 0; fi
  confirm "GKE web·was 를 2개로 늘릴까요?"
  kubectl -n "$K8S_NS" scale deploy vetcore-web vetcore-was --replicas=2 | sed 's/^/    /' || die "kubectl scale 실패"
  mark P4_START "GKE web·was replicas 2"
}
gke_start() { if [ "$GKE_MODE" = pr ]; then gke_pr_request; else gke_scale_up; fi; }

# 버킷 tfvars 를 "키=값" 들로 고쳐 올림 (바뀐 줄을 보여 주고 확인 받은 뒤 업로드)
tfvars_set_kv() {
  local TMPD TF kv k v
  TMPD=$(mktemp -d); TF="$TMPD/terraform.tfvars"
  gcloud storage cp "$GCP_TFVARS" "$TF" --quiet >/dev/null 2>&1 || { rm -rf "$TMPD"; die "버킷 tfvars 받기 실패"; }
  cp "$TF" "$TF.orig"
  for kv in "$@"; do
    k=${kv%%=*}; v=${kv#*=}
    if grep -qE "^[[:space:]]*$k[[:space:]]*=" "$TF"; then sed -i -E "s|^[[:space:]]*$k[[:space:]]*=.*|$k = $v|" "$TF"; else printf '%s = %s\n' "$k" "$v" >> "$TF"; fi
  done
  echo "  바뀌는 줄:"; diff "$TF.orig" "$TF" | grep -E '^[<>]' | sed -E 's/(rds_source_host *= *).*/\1"…"/; s/^/    /'
  if diff -q "$TF.orig" "$TF" >/dev/null; then ok "버킷 tfvars 이미 반영됨"
  elif dry; then say "(dry-run) tfvars 업로드 생략"
  else
    confirm "버킷 tfvars 를 이 내용으로 올릴까요?"
    gcloud storage cp "$TF" "$GCP_TFVARS" --quiet >/dev/null 2>&1 || { rm -rf "$TMPD"; die "업로드 실패"; }
    ok "버킷 tfvars 업로드"
  fi
  rm -rf "$TMPD"
}

# Cloud Monitoring replica_lag: <시작> <끝> (date -d 가 읽는 시각, KST) → "시각 초" 줄들 (최신 먼저)
replica_lag_series() {
  local s e
  # -u 로 바로 읽으면 입력도 UTC 로 해석됨 → KST(TZ)로 epoch 를 구한 뒤 UTC 로 표시
  s=$(date -u -d "@$(date -d "$1" +%s)" +%FT%TZ); e=$(date -u -d "@$(date -d "$2" +%s)" +%FT%TZ)
  curl -s -G -m 15 -H "Authorization: Bearer $(gcloud auth print-access-token)" \
    "https://monitoring.googleapis.com/v3/projects/$GCP_PROJECT/timeSeries" \
    --data-urlencode "filter=metric.type=\"cloudsql.googleapis.com/database/replication/replica_lag\" AND resource.labels.database_id=\"$GCP_PROJECT:$SQL_INSTANCE\"" \
    --data-urlencode "interval.startTime=$s" --data-urlencode "interval.endTime=$e" \
    | jq -r '.timeSeries[0].points[]? | "\(.interval.endTime) \(.value.doubleValue // (.value.int64Value // "" | tonumber? // ""))"'
}
# T0 시각: T0_AT(예: "2026-12-13 10:05:00", 1단계가 알람 시각으로 채움) → 없으면 가장 최근 타임라인 파일의 T0
#   --from 으로 이어서 실행할 때도 찾도록 날짜로 거르지 않음 (자정을 넘겨도 됨)
#   이번 실행이 아닌 파일의 T0 는 다른 리허설 것일 수 있어 시각·파일을 보여 주고 확인 받음 (아니면 빈 값 → 직접 입력)
t0_at() {
  if [ -n "${T0_AT:-}" ]; then echo "$T0_AT"; return; fi
  local f t a
  for f in $(ls -t "$HOME"/dr-logs/failover-*-timeline.txt 2>/dev/null); do
    t=$(grep -m1 '^T0 ' "$f" | awk '{print $2" "$3}')
    [ -n "$t" ] || continue
    if [ "$f" != "$TIMELINE" ] && [ "${DRY:-0}" != 1 ]; then
      read -r -p "$(date +%T) ❓ 이전 기록의 T0 를 씁니까? $t ($(basename "$f")) [y/N] " a </dev/tty
      [ "$a" = y ] || return 0
    fi
    echo "$t"; return
  done
}

# 알람 구성 상태. 1(기본) = 서비스 다운 알람(us-east-1) 사용. 0 = 알람 대기 없이 AWS /dr-health 실패 감지로 T1 기록
ALARMS_READY="${ALARMS_READY:-1}"

GCP_ZONE="asia-northeast3-a"
GKE_CLUSTER="vetcore-gcp-prod-pri-app-gke"

echo "${C_B}DR 전환 스크립트 시작 $(date '+%F %T')${C_0}  dry-run=$DRY  rehearsal=$REHEARSAL  from=$FROM  only=${ONLY:--}"
echo "로그: $LOG"
echo "기록: $TIMELINE"

# =============================================================================
if run_step 0; then
header 0 "사전 점검"
  fails=0
  for t in terraform make aws gcloud gh jq curl dig base64 kubectl; do
    command -v "$t" >/dev/null || { warn "$t 없음"; fails=$((fails+1)); }
  done
  [ -d "$INFRA/.git" ] || die "INFRA 경로가 레포가 아님: $INFRA (git clone 후 INFRA=… 로 지정)"
  br=$(git -C "$INFRA" branch --show-current)
  [ "$br" = main ] || die "infra 가 main 이 아님 ($br). main 에서 실행해야 함"
  git -C "$INFRA" pull -q --ff-only && ok "infra main 최신" || { warn "git pull 실패"; fails=$((fails+1)); }

  aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1 && ok "AWS 인증" || { warn "AWS 인증 실패 (aws login --remote)"; fails=$((fails+1)); }
  gcloud auth print-access-token >/dev/null 2>&1 && ok "GCP 인증" || { warn "GCP 인증 실패 (gcloud auth login --no-launch-browser)"; fails=$((fails+1)); }
  # terraform(google provider·GCS state)은 gcloud 로그인이 아니라 ADC 를 씀. VM 에 서비스 계정이 없어 따로 로그인 필요
  gcloud auth application-default print-access-token >/dev/null 2>&1 && ok "GCP ADC" || { warn "ADC 없음 → gcloud auth application-default login --no-launch-browser"; fails=$((fails+1)); }
  gh auth status >/dev/null 2>&1 && ok "GitHub 인증" || { warn "gh 인증 실패 (gh auth login)"; fails=$((fails+1)); }

  hid=$(hc_failover_id)
  if [ -n "$hid" ]; then ok "전환용 헬스체크 ID 확인"
  else warn "전환용 헬스체크 ID 를 못 찾음 → HC_FAILOVER_ID 지정"; fails=$((fails+1)); fi
  inv=$(hc_inverted)
  [ "$inv" = "False" ] || { warn "이미 전환 상태로 보임 → --from 3 이후로 이어서 실행할지 판단"; fails=$((fails+1)); }
  if [ "$INJECT" = 1 ]; then
    r=$(ssm_run "kubectl get rollout vetcore-was -n $K8S_NS --no-headers" 2>&1) \
      && ok "SSM → 서울 관리 EC2 kubectl: $r" || { warn "SSM kubectl 실패: $r"; fails=$((fails+1)); }
  fi

  ds=$(dms_state); st=$(sql_type)
  case "$ds" in
    RUNNING*CDC*) ;;
    FAILED*) warn "DMS FAILED → 원본(RDS) 접속 끊김. 리전 장애 중이면 예상된 상태" ;;
    *) warn "DMS 가 RUNNING/CDC 아님: ${ds:-조회 실패}"; fails=$((fails+1)) ;;
  esac
  [ "$st" = READ_REPLICA_INSTANCE ] || { warn "Cloud SQL 이 복제본이 아님"; fails=$((fails+1)); }

  if [ "$fails" -gt 0 ]; then
    warn "사전 점검 실패 $fails건"
    dry || confirm "실패가 있지만 계속할까요?"
  else
    ok "사전 점검 통과"
  fi
  [ -n "$ONLY" ] && exit 0
fi

# =============================================================================
# --inject: 리허설용 장애 주입(T0) → 감지(T1). 실제 장애에는 쓰지 않음 (이 단계만 서울 SSM 사용)
if [ "$INJECT" = 1 ] && run_step 1; then
header 1 "장애 주입 → 감지"
  inv=$(hc_inverted)
  [ "$inv" != "조회실패" ] || die "전환 스위치(헬스체크) 상태를 못 읽음 → aws login·HC_FAILOVER_ID 확인"
  [ "$inv" = False ] || die "이미 GCP 로 전환된 상태(Inverted=$inv) → 주입하지 않음"
  RDS_EP=$(fault_rds_domain)
  [ -n "$RDS_EP" ] || die "장애 주입 도메인 목록(…-dnsfw-fault)에서 RDS 주소를 못 읽음"
  rds_blocked() { local r; r=$(ssm_run "getent hosts $RDS_EP >/dev/null && echo OK || echo BLOCKED" 2>/dev/null | head -1); [ "$r" = BLOCKED ]; }
  if fault_active; then
    ok "장애 주입이 이미 켜져 있음"
  else
    [ -n "$(fault_group_id | grep -v None)" ] || die "장애 주입 규칙 그룹(…-dnsfw-fault)이 없음 → infra main 적용 상태 확인"
    dry || confirm_word "리허설 장애 주입" "INJECT"
    cat <<EOF

${C_Y}  ╔══ 🟧 AWS 콘솔(서울)에서 직접 연결${C_0}
  ║  Route 53 → Resolver → DNS 방화벽 → 규칙 그룹 → …-pri-cmn-dnsfw-fault
  ║  → '연결된 VPC' 탭 → VPC 연결 → vetcore-aws-prod-pri-cmn-vpc, 우선순위 101 → 연결
${C_Y}  ╚══${C_0}
EOF
    if ! dry; then
      wait_until 300 10 "콘솔 VPC 연결 감지" fault_active && mark FAULT_ON "DNS 장애 주입 연결" || die "5분 안에 연결이 보이지 않음 → 콘솔 확인"
      wait_until 180 15 "서울 관리 EC2 에서 RDS 이름 조회 차단" rds_blocked && ok "RDS 이름 조회 차단됨 (NXDOMAIN)" || die "3분 안에 차단되지 않음 → DNS Firewall 연결 확인"
    fi
  fi
  confirm "WAS 파드를 재시작할까요?"
  if dry; then say "(dry-run) 파드 재시작 생략"; else
    ssm_run "kubectl delete pod -n $K8S_NS -l app=vetcore-was --wait=false" | sed 's/^/    /' || die "파드 재시작 실패"
    mark T0 "WAS 파드 재시작"
    aws_down() { [ "$(code https://health-aws.$DOMAIN/dr-health)" != 200 ]; }
    wait_until 300 10 "AWS /dr-health 가 200 아님" aws_down && mark DR503 "AWS dr-health 실패 시작" || warn "5분 안에 실패가 안 보임 → 파드 상태 확인"
    ssm_run "kubectl get pods -n $K8S_NS -l app=vetcore-was; kubectl get rollout vetcore-was -n $K8S_NS" | sed 's/^/    /'
    if [ "$ALARMS_READY" = 1 ]; then
      alarmed() { [[ "$(alarm_state)" == ALARM* ]]; }
      wait_until 900 20 "헬스체크 알람 ALARM" alarmed && mark T1 "알람 ALARM" || warn "15분 안에 ALARM 이 안 됨 → 헬스체크 확인"
    else
      say "알람 구성 중(ALARMS_READY=0) → 알람 대기 생략"
      mark T1 "AWS dr-health 실패 감지로 대신 기록"
    fi
  fi
  web_check "장애 주입·감지" \
    "위 파드 출력: 새 파드 READY 0/1" \
    "Slack 에 서비스 다운 알람이 왔는지 → 받은 시각 = T1" \
    "GCP DMS 는 RUNNING/CDC 유지" \
    "이제부터 SSM·KEDA·aws-prod Terraform 은 쓰지 않음"
fi

# =============================================================================
if [ "$DECIDED" = 1 ] && run_step 1; then
header 1 "전환 시작"
  mark T2 "DR 전환 시작"
  gke_start
elif run_step 1; then
header 1 "장애 판단"
  read -r AL AL_TS <<<"$(alarm_state 2>/dev/null)"
  if [ "$AL" = ALARM ]; then
    AL_KST=$(date -d "$AL_TS" '+%F %T' 2>/dev/null)
    ok "서비스 다운 알람 ALARM, 울린 시각 ${AL_KST:-?}"
    # 런북 1-2: T0 = 첫 알람 시각. 이번 실행에서 이미 T0 를 기록했으면(--inject) 그대로 둠
    if [ -n "$AL_KST" ] && ! grep -qs '^T0 ' "$TIMELINE"; then
      if dry; then say "(dry-run) 기록 안 함: T0 $AL_KST"
      else echo "T0 $AL_KST 서비스 다운 알람 ALARM" >> "$TIMELINE"; say "${C_B}[기록] T0 = $AL_KST${C_0} 서비스 다운 알람 ALARM"; fi
      T0_AT="$AL_KST"
    fi
  else
    warn "서비스 다운 알람이 ${AL:-조회 실패} → ALARM 아님, 서비스가 정상일 수 있음"
  fi
  # Q2: 서울 AWS API 확인 (리허설은 가짜 주소로 실패를 흉내 냄)
  read -r SAPI SAPI_MSG <<<"$(seoul_api_check)"
  case "$SAPI" in
    OK)   die "서울 API 정상 → 리전 장애 아님. 런북 1-4: 전환하지 않고 AWS 안에서 복구" ;;
    AUTH) die "인증 문제 → aws login --remote 후 다시 실행: $SAPI_MSG" ;;
    DNS)  warn "이 VM 의 DNS 문제일 수 있음 → 노트북 결과로 판단: $SAPI_MSG" ;;
    DOWN) ok "서울 API 응답 없음 → 리전 장애" ;;
  esac
  mark Q2_SEOUL_API "서울 API 확인 $SAPI"
  web_check "장애 판단 Q0~Q4" \
    "Q0: 진행자가 대응 가능한지" \
    "Q1: GitHub 최근 머지 이력에 원인이 될 변경이 없는지" \
    "Q2: 노트북에서도 서울 API 확인이 실패하는지, AWS Health Dashboard 서울 이벤트" \
    "Q3: GCP Cloud Monitoring vetcore_dr 에서 T0 직전 복제 지연 ≤ 60초, T0 직전 VPN 정상" \
    "Q4: 승인자·진행자 2명이 모였는지"
  confirm "승인자가 DR 전환을 선언했습니까?"
  mark T2 "DR 전환 선언"
  gke_start
fi

# =============================================================================
if run_step 2; then
header 2 "DNS 전환 — Route 53 전환용 헬스체크 반전"
  HID=$(hc_failover_id)
  [ -n "$HID" ] || die "전환용 헬스체크 ID 를 못 찾음 → HC_FAILOVER_ID=<팀 메모 값> 으로 다시 실행"
  inv=$(hc_inverted)
  if [ "$inv" = True ]; then
    ok "이미 반전됨"
  else
    [ "$inv" = False ] || die "헬스체크 상태를 못 읽음 ($inv) → aws login --remote 확인"
    confirm "DNS 를 GCP 로 전환할까요?"
    if dry; then say "(dry-run) 헬스체크 반전 생략"; else
      aws route53 update-health-check --health-check-id "$HID" --inverted --query 'HealthCheck.HealthCheckConfig.[Disabled,Inverted]' --output text \
        | sed 's/^/    Disabled·Inverted = /' || die "헬스체크 반전 실패"
      [ "$(hc_inverted)" = True ] && ok "Inverted=True" || die "헬스체크 Inverted 가 True 가 아님"
    fi
  fi
  if ! dry; then
    NS=$(auth_ns); LBIP=$(lb_ip)
    to_gcp() { [ "$(apex_ips "$NS" | sort -u | tr '\n' ' ')" = "$LBIP " ]; }
    wait_until 300 15 "권한 NS 응답이 GCP LB" to_gcp && ok "권한 NS 응답 = GCP LB" || warn "5분 안에 권한 NS 응답이 바뀌지 않음 → 콘솔 확인"
    from_outside() { [ "$(code https://$DOMAIN/)" = 200 ] && [ "$(apex_server)" != "AmazonS3" ] && curl -s -m 10 -o /dev/null -w '%{remote_ip}' "https://$DOMAIN/" | grep -q "^$LBIP$"; }
    wait_until 300 10 "이 VM 에서 apex 가 GCP 로" from_outside && mark T3 "apex 응답 GCP" || warn "DNS 캐시 때문일 수 있음. 브라우저로 T3 확정"
  fi
  web_check "DNS 전환" \
    "브라우저 새 시크릿 창 https://$DOMAIN → GCP '시스템 점검 중' 페이지가 뜨는지"
fi

# =============================================================================
if run_step 3; then
header 3 "GKE 기동"
  if [ "$GKE_MODE" = pr ]; then
    rep=$(gitops_replicas)
    if [ "$rep" = "2 " ]; then
      ok "이미 머지됨"
    else
      gke_pr_request
      merged() { [ "$(gitops_replicas)" = "2 " ]; }
      dry || { wait_until 1800 20 "gitops PR 머지" merged && mark P4_MERGE "gitops replicas 2 머지" || die "30분 안에 머지되지 않음"; }
    fi
  else
    gke_scale_up   # 1단계에서 했으면 '이미 2개씩'
  fi
  if dry; then say "(dry-run) HEALTHY 대기 생략"; else
    healthy2() { [ "$(neg_healthy_count)" -ge 2 ]; }
    if wait_until 180 20 "GKE web HEALTHY 2개" healthy2; then
      mark P4 "GKE web HEALTHY 2"
    else
      warn "3분 안에 HEALTHY 2개가 안 됨 → 파드 상태 확인"
      gke_creds && kubectl -n "$K8S_NS" get deploy,pod -l 'app in (vetcore-web,vetcore-was)' 2>&1 | sed 's/^/    /'
      echo "    Pending 이면 노드 기동 대기, CrashLoopBackOff 이면 kubectl -n $K8S_NS logs <파드> 확인"
      [ "$GKE_MODE" = pr ] || echo "    Argo vetcore-gcp-prod 는 Sync 하지 않음. Sync 하면 replicas 0 으로 내려감"
      wait_until 720 20 "GKE web HEALTHY 2개" healthy2 && mark P4 "GKE web HEALTHY 2" || warn "15분 안에 HEALTHY 2개가 안 됨 → 4단계는 진행 가능, 5단계 전에 다시 확인"
    fi
  fi
  web_check "GKE 기동" \
    "GCP 콘솔 Kubernetes Engine → 워크로드 → vetcore-prod 의 vetcore-web·vetcore-was 가 '정상' 2/2 인지" \
    "Argo CD vetcore-gcp-prod: $([ "$GKE_MODE" = pr ] && echo 'Synced·Healthy 인지' || echo 'OutOfSync 가 정상')" \
    "브라우저 https://dr.$DOMAIN → 앱 첫 화면이 뜨는지. 조회·쓰기는 승격 뒤 확인" \
    "https://$DOMAIN 은 아직 GCP 점검 페이지여야 함"
fi

# =============================================================================
if run_step 4; then
header 4 "승격"
  ds=$(dms_state); st=$(sql_type)
  if [ "$st" = CLOUD_SQL_INSTANCE ]; then
    ok "이미 승격됨"
  else
    case "$ds" in
      RUNNING*CDC*) ok "DMS RUNNING/CDC" ;;
      FAILED*) warn "DMS FAILED: 원본 접속 끊김. FAILED 에서 promote 는 미검증" ;;
      *) die "DMS 상태가 승격 가능한 상태가 아님 ($ds)" ;;
    esac
    # 런북 2-5: 0 을 기다리지 않음. T0 직전 마지막 지연 값과 그 측정 시각을 기록 (= RPO 추정, 확정은 정합성 확인)
    T0=$(t0_at)
    if [ -z "$T0" ] && ! dry; then
      read -r -p "$(date +%T) ❓ T0 시각을 입력 (예: $(date '+%F %H:%M')): " T0 </dev/tty
    fi
    if [ -n "$T0" ]; then
      LAG_LINE=$(replica_lag_series "$T0 15 minutes ago" "$T0" | head -1)
      say "T0=$T0  T0 직전 replica_lag: ${LAG_LINE:-값 없음}"
      LAG=${LAG_LINE##* }; LAG_TS=""; LAG_AGE=""
      if [ -n "$LAG_LINE" ]; then
        LAG_TS=$(date -d "${LAG_LINE%% *}" '+%F %T')
        LAG_AGE=$(( $(date -d "$T0" +%s) - $(date -d "$LAG_TS" +%s) ))
      fi
      if [ -n "$LAG" ] && awk -v l="$LAG" 'BEGIN{exit !(l<=60)}'; then ok "T0 직전 지연 ${LAG}초 ≤ 60초 (측정 $LAG_TS, T0 ${LAG_AGE}초 전) → RPO 1분 이내 추정"
      elif [ -n "$LAG" ]; then warn "T0 직전 지연 ${LAG}초 > 60초 (측정 $LAG_TS) → RPO 1분 초과 추정, 승인자 결정"; fi
      mark LAG_T0 "T0 직전 복제 지연 ${LAG:-없음}초 (측정 ${LAG_TS:-없음}, T0 ${LAG_AGE:-?}초 전, RPO 추정)"
    else
      warn "T0 없음 → RPO 를 기록하지 못함. 나중에 T0_AT=… 로 replica_lag 를 다시 조회"
    fi
    confirm_word "Cloud SQL 승격" "PROMOTE"
    if dry; then say "(dry-run) 승격 생략"; else
      mark PROMOTE_CMD "승격 명령 (DMS $ds)"
      gcloud database-migration migration-jobs promote "$DMS_JOB" --region=$GCP_REGION --project="$GCP_PROJECT" 2>&1 | sed 's/^/    /' \
        || die "승격 명령 실패 → 오류 메시지 기록 후 승인자에게 보고"
      promoted() { [ "$(sql_type)" = CLOUD_SQL_INSTANCE ]; }
      wait_until 1200 20 "Cloud SQL 승격" promoted || die "20분 안에 승격이 끝나지 않음 → 콘솔 SQL 작업 확인"
      mark T4 "Cloud SQL CLOUD_SQL_INSTANCE"
      gcloud sql operations list --instance="$SQL_INSTANCE" --project="$GCP_PROJECT" --limit=2 \
        --format="table(operationType,status,startTime.date('%H:%M:%S',tz='Asia/Seoul'),endTime.date('%H:%M:%S',tz='Asia/Seoul'))" | sed 's/^/    /'
    fi
  fi
  tfvars_set_kv "db_enable_dms=false" "db_backup_enabled=true"
  if dry; then say "(dry-run) tfvars 를 안 바꿨으므로 module.db plan 은 실제 값과 다를 수 있음"; fi
  tf_plan envs/gcp-prod dr.tfplan "$BASE -target=module.db"
  tf_check envs/gcp-prod dr.tfplan \
    '^(module\.db\.google_database_migration_service_(migration_job\.this|connection_profile\.(rds_source|cloudsql_dest))\[0\] delete|module\.db\.google_monitoring_alert_policy\.replication_lag\[0\] delete|module\.db\.google_sql_database_instance\.standby update)$' \
    ''
  if [ -n "$TF_CH" ]; then
    confirm "DMS 작업·연결 프로필 정리를 apply 할까요? Cloud SQL 은 교체·삭제 없음"
    tf_apply envs/gcp-prod dr.tfplan db
  else
    rm -f "$INFRA/envs/gcp-prod/dr.tfplan"; ok "module.db 변경 없음"
  fi
  mark DB_TFVARS "승격 후 db 정리"
  web_check "승격" \
    "GCP 콘솔 SQL → $SQL_INSTANCE → '복제본' 표시가 없어지고 기본 인스턴스가 됐는지" \
    "같은 화면 백업 탭에서 자동 백업이 '사용'인지" \
    "브라우저 https://dr.$DOMAIN/dr-health 가 UP 인지"
fi

# =============================================================================
if run_step 5; then
header 5 "앱 전환 serve_app"
  h=$(neg_healthy_count)
  [ "$h" -ge 2 ] || { dry || die "GKE web 이 HEALTHY 2개가 아님 → 3단계 확인"; }
  web_check "dr. 서비스 체크" \
    "브라우저 새 시크릿 창 https://dr.$DOMAIN → 로그인" \
    "병원·일정 조회" \
    "테스트 예약 생성 → 취소" \
    "정원 초과 예약이 거부되는지"
  tfvars_set_kv "traffic_serve_app=true"
  if dry; then say "(dry-run) tfvars 를 안 바꿨으므로 url_map plan 에 변경이 없을 수 있음"; fi
  tf_plan envs/gcp-prod app.tfplan "$BASE -target=module.traffic.google_compute_url_map.https"
  # apply 뒤 확인 전에 멈췄다가 --from 5 로 다시 오면 변경이 없음 → URL map 이 이미 앱이면 통과
  APP_DONE=0; [ "$(url_map_target 2>/dev/null)" = "$LB_BS" ] && APP_DONE=1
  need='url_map\.https update'; { dry || [ "$APP_DONE" = 1 ]; } && need=''
  tf_check envs/gcp-prod app.tfplan '^module\.traffic\.google_compute_url_map\.https update$' "$need"
  if [ "$APP_DONE" = 1 ] && [ -z "$TF_CH" ]; then
    rm -f "$INFRA/envs/gcp-prod/app.tfplan"; ok "URL map 이 이미 앱($LB_BS)을 가리킴"
  else
    confirm "apex 를 GKE 앱으로 전환할까요?"
    tf_apply envs/gcp-prod app.tfplan serve-app
  fi
  if ! dry; then
    app_up() { local s; s=$(apex_server); [[ "$s" == nginx* ]]; }
    wait_until 600 10 "apex 가 앱(nginx) 응답" app_up && mark T5 "apex 앱 서비스" || warn "10분 안에 바뀌지 않음 (url-map: $(url_map_target))"
  fi
  web_check "GCP 서비스 재개" \
    "브라우저 새 시크릿 창 https://$DOMAIN → 앱 화면이 뜨는지" \
    "GCP Cloud Monitoring 외부 LB 5xx·지연이 정상인지"
fi

# =============================================================================
echo
echo "${C_B}==================== 끝 ====================${C_0}"
[ -f "$TIMELINE" ] && { echo "기록 ($TIMELINE):"; sed 's/^/    /' "$TIMELINE"; }
exit 0
