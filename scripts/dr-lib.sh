#!/usr/bin/env bash
# dr-lib.sh — linux/dr-failover.sh 공통 (설정·인자·기록·terraform 검사·상태 조회·화면 확인)
# 직접 실행하지 않음. 부르는 쪽에서 SCRIPT_TAG 를 정한 뒤 source
#
# 실행 위치 = GCP 관리 VM (Ubuntu, GNU sed·date). 특징:
#   - 기준 시나리오 = 서울 리전 전체 장애 (런북 맨 위). 전환 단계에서 서울 AWS(SSM·KEDA·aws-prod Terraform)를 쓰지 않음
#   - Route 53 전환용 헬스체크 ID 는 terraform output 대신 HC_FAILOVER_ID(팀 비공개 메모) 또는 Route 53 API 로 찾음
#   - AWS 기본 리전 us-east-1 (Route 53·CloudWatch 알람). 서울 API 는 --region 으로 따로 지정
#   - 시간대 Asia/Seoul 고정 (VM 기본 UTC)
#   - SSM 은 리허설 장애 주입(--inject)에서만 씀

export TZ="${TZ_OVERRIDE:-Asia/Seoul}"

# ---------- 설정 (환경 변수로 바꿀 수 있음) ----------
INFRA="${INFRA:-$HOME/infra}"
[ -n "${AWS_PROFILE:-}" ] && export AWS_PROFILE
export AWS_REGION="${AWS_REGION_OVERRIDE:-us-east-1}"
export AWS_PAGER=""
SEOUL="ap-northeast-2"

# 프로젝트 ID·버킷·인스턴스 ID 는 레포에 적지 않음: gcloud 설정(관리 VM 은 자기 프로젝트)·infra Makefile·환경 변수에서 읽음
GCP_PROJECT="${GCP_PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
[ -n "$GCP_PROJECT" ] || { echo "GCP_PROJECT 없음 → gcloud config set project <ID> 또는 GCP_PROJECT=<ID>"; exit 1; }
GCP_REGION="asia-northeast3"
DMS_JOB="${DMS_JOB:-vetcore-gcp-prod-sec-db-dms-job}"
MGMT_ID="${MGMT_ID:-}"   # 서울 관리 EC2 인스턴스 ID (팀 비공개 메모): 리허설 장애 주입(--inject)에서만 SSM 으로 사용
GCP_STATE_BUCKET="${GCP_STATE_BUCKET:-$(sed -nE 's/^GCP_STATE_BUCKET[[:space:]]*\?=[[:space:]]*//p' "$INFRA/Makefile" 2>/dev/null)}"
[ -n "$GCP_STATE_BUCKET" ] || { echo "GCP_STATE_BUCKET 없음 → $INFRA/Makefile 확인 또는 GCP_STATE_BUCKET=<버킷>"; exit 1; }
GCP_TFVARS="gs://$GCP_STATE_BUCKET/tfvars/gcp-prod/terraform.tfvars"
# Cloud SQL 이름: 지정하지 않으면 버킷 tfvars 의 db_cloudsql_name_suffix 로 맞춤 (재구성 뒤 -r2, -r3 …)
if [ -z "${SQL_INSTANCE:-}" ]; then
  _sfx=$(gcloud storage cat "$GCP_TFVARS" 2>/dev/null | tr -d '\r' | sed -nE 's/^[[:space:]]*db_cloudsql_name_suffix[[:space:]]*=[[:space:]]*"([^"]*)".*/\1/p')
  SQL_INSTANCE="vetcore-gcp-prod-sec-db-sql-standby${_sfx}"
fi
GITOPS_REPO="bespin-CORE/gitops"
GITOPS_FILE="overlays/gcp-prod/kustomization.yaml"
DOMAIN="bespin-core.cloud"
HC_ALARM="vetcore-aws-prod-pub-web-r53-hc-alarm-status"
LB_BS="vetcore-gcp-prod-pub-web-lb-bs-app"
LB_IP_NAME="vetcore-gcp-prod-pub-web-lb-ip"
URL_MAP="vetcore-gcp-prod-pub-web-lb"
K8S_NS="vetcore-prod"

BASE="-var=enable_cluster_resources=true"

# ---------- 인자 ----------
FROM=0; ONLY=""; DRY=0; NO_DATA=0; INJECT=0; DECIDED=0; REHEARSAL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --decided) DECIDED=1; shift ;;
    --rehearsal) REHEARSAL=1; shift ;;
    --from) FROM="$2"; shift 2 ;;
    --only) ONLY="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --no-data) NO_DATA=1; shift ;;
    --inject) INJECT=1; REHEARSAL=1; shift ;;
    -h|--help) sed -n '2,/^# ====*$/p' "$0" | tail -n +2; exit 0 ;;
    *) echo "알 수 없는 인자: $1"; exit 1 ;;
  esac
done
# --decided: 알람·지표 확인과 전환 판단은 스크립트 밖에서 끝난 상태로 시작. 사전 점검(0)은 미리 --only 0 으로
[ "$DECIDED" = 1 ] && [ "$INJECT" = 1 ] && { echo "--decided 와 --inject 는 같이 쓸 수 없음"; exit 1; }
[ "$DECIDED" = 1 ] && [ "$FROM" = 0 ] && [ -z "$ONLY" ] && FROM=1

# ---------- 기록 ----------
TS=$(date +%m%d-%H%M)
mkdir -p "$HOME/dr-logs" "$HOME/apply-logs"
LOG="$HOME/dr-logs/$SCRIPT_TAG-$TS.log"
TIMELINE="$HOME/dr-logs/$SCRIPT_TAG-$TS-timeline.txt"
exec > >(tee -a "$LOG") 2>&1

C_B=$'\e[1m'; C_R=$'\e[31m'; C_G=$'\e[32m'; C_Y=$'\e[33m'; C_0=$'\e[0m'
say()  { echo "$(date +%T) $*"; }
ok()   { echo "$(date +%T) ${C_G}✔${C_0} $*"; }
warn() { echo "$(date +%T) ${C_Y}⚠${C_0} $*"; }
die()  { echo "$(date +%T) ${C_R}✘ $*${C_0}"; echo "중단. 원인을 고친 뒤 --from $CUR 로 이어서 실행"; exit 1; }
mark() { if [ "${DRY:-0}" = 1 ]; then say "(dry-run) 기록 안 함: $1 $2"; return 0; fi; echo "$1 $(date '+%F %T') $2" >> "$TIMELINE"; say "${C_B}[기록] $1 = $(date +%T)${C_0} $2"; }
header() { CUR="$1"; echo; echo "${C_B}==================== $1. $2 ====================${C_0}"; }

# 일반 확인: y 만 통과
confirm() {
  local a=""
  [ "${DRY:-0}" = 1 ] && { say "(dry-run) 질문 생략: $1"; return 0; }
  read -r -p "$(date +%T) ❓ $1 [y/N] " a </dev/tty
  [ "$a" = "y" ] || [ "$a" = "Y" ] || die "사용자가 진행하지 않음"
}
# 강한 확인: 정해진 단어를 그대로 입력
confirm_word() {
  local a=""
  [ "${DRY:-0}" = 1 ] && { say "(dry-run) 질문 생략: $1 ($2)"; return 0; }
  read -r -p "$(date +%T) ❗ $1 — 진행하려면 ${C_B}$2${C_0} 입력: " a </dev/tty
  [ "$a" = "$2" ] || die "입력이 '$2' 가 아님"
}
dry() { [ "$DRY" = 1 ]; }

# 사람이 브라우저·콘솔에서 눈으로 확인할 것을 띄우고, 확인했다고 답해야 다음으로
web_check() {
  local title=$1; shift
  echo
  echo "${C_Y}  ╔══ 직접 확인해 주세요: $title${C_0}"
  for line in "$@"; do echo "${C_Y}  ║${C_0}  • $line"; done
  echo "${C_Y}  ╚══${C_0}"
  if dry; then say "(dry-run) 확인 질문 생략"; return 0; fi
  local a=""
  read -r -p "$(date +%T) ❓ 위 내용을 확인했습니까? [y=확인 / n=문제 있음, 중단] " a </dev/tty
  [ "$a" = "y" ] || [ "$a" = "Y" ] || die "화면 확인에서 문제가 있어 중단"
  say "화면 확인 완료: $title"
}
run_step() { [ -n "$ONLY" ] && { [ "$1" = "$ONLY" ]; return; }; [ "$1" -ge "$FROM" ]; }

# 시간 제한 있는 대기: wait_until <초> <간격> <설명> <조건 함수>
wait_until() {
  local limit=$1 every=$2 what=$3; shift 3
  local start=$SECONDS
  while ! "$@"; do
    [ $((SECONDS - start)) -ge "$limit" ] && return 1
    say "  … $what 대기 중 ($((SECONDS - start))초)"
    sleep "$every"
  done
  return 0
}

# ---------- 서울 관리 EC2 에서 명령 실행 (SSM) — 리허설 장애 주입(--inject) 전용 ----------
ssm_run() {
  [ -n "$MGMT_ID" ] || { echo "MGMT_ID 없음 → MGMT_ID=<서울 관리 EC2 인스턴스 ID> 로 실행"; return 1; }
  local cmd="export HOME=/root PATH=/usr/local/bin:/usr/bin:/root/bin:\$PATH; unset AWS_PROFILE; $1"
  local params cid st inv out err
  params=$(jq -nc --arg c "$cmd" '{commands:[$c]}')
  cid=$(aws ssm send-command --region "$SEOUL" --instance-ids "$MGMT_ID" --document-name AWS-RunShellScript \
        --parameters "$params" --query Command.CommandId --output text) || return 1
  for _ in $(seq 1 40); do
    sleep 3
    st=$(aws ssm get-command-invocation --region "$SEOUL" --command-id "$cid" --instance-id "$MGMT_ID" --query Status --output text 2>/dev/null) || continue
    case "$st" in
      Success|Failed|Cancelled|TimedOut)
        inv=$(aws ssm get-command-invocation --region "$SEOUL" --command-id "$cid" --instance-id "$MGMT_ID" --output json)
        out=$(echo "$inv" | jq -r '.StandardOutputContent // ""')
        err=$(echo "$inv" | jq -r '.StandardErrorContent // ""')
        [ -n "$out" ] && echo "$out"
        [ -n "$err" ] && echo "$err" >&2
        [ "$st" = Success ]; return ;;
    esac
  done
  echo "SSM 응답 시간 초과 ($cid)"; return 1
}

# ---------- terraform (gcp-prod 만. state 는 GCS) ----------
# tf_plan <envs/gcp-prod> <plan파일> <EXTRA>
tf_plan() {
  local dir=$1 out=$2 extra=$3 plog
  plog="$HOME/dr-logs/plan-$(basename "$dir")-$out-$TS.txt"
  say "plan: $dir  EXTRA=$extra"
  # 네트워크 오류일 때만 10초 뒤 최대 2번 재시도 (12/11 노트북 DNS 사례)
  local try=1
  until ( cd "$INFRA" && make plan DIR="$dir" OUT="$out" EXTRA="$extra" ) >"$plog" 2>&1; do
    if [ $try -lt 3 ] && grep -qE "no such host|dial tcp|i/o timeout|TLS handshake timeout|connection reset" "$plog"; then
      warn "plan 네트워크 오류 (재시도 $try/2, 10초 뒤): $(grep -oE "lookup [^ ]+: no such host|i/o timeout|TLS handshake timeout|connection reset" "$plog" | head -1)"
      try=$((try + 1)); sleep 10
    else
      tail -20 "$plog"; die "plan 실패 (전체: $plog)"
    fi
  done
  terraform -chdir="$INFRA/$dir" show -no-color "$out" | grep -E "will be|must be|Plan:" | sed 's/^/    /'
}
# 바뀌는 리소스 목록: "주소 동작" 한 줄씩
tf_changes() {
  terraform -chdir="$INFRA/$1" show -json "$2" \
    | jq -r '.resource_changes[] | select(.change.actions != ["no-op"] and .change.actions != ["read"]) | "\(.address) \(.change.actions|join(","))"'
}
# tf_check <dir> <plan> <허용 정규식> <필수 정규식(없으면 "")>
#   검사한 변경 목록은 TF_CH 에 남김 (부르는 쪽이 다시 terraform show 하지 않도록)
tf_check() {
  local dir=$1 plan=$2 allow=$3 need=$4 ch bad
  TF_CH=""
  ch=$(tf_changes "$dir" "$plan") || { rm -f "$INFRA/$dir/$plan"; die "plan 검사 실패 (terraform show·jq) → 변경 없음으로 보지 않고 중단"; }
  TF_CH="$ch"
  bad=$(echo "$ch" | grep -vE "$allow" | grep -v '^$' || true)
  if [ -n "$bad" ]; then
    echo "${C_R}예상 밖 변경:${C_0}"; echo "$bad" | sed 's/^/    /'
    rm -f "$INFRA/$dir/$plan"; die "plan 에 예상 밖 변경이 있어 apply 하지 않음"
  fi
  if [ -n "$need" ] && ! echo "$ch" | grep -qE "$need"; then
    rm -f "$INFRA/$dir/$plan"; die "plan 에 필요한 변경($need)이 없음 → 이미 적용됐는지 확인"
  fi
  ok "plan 검사 통과"
}
tf_apply() {
  local dir=$1 plan=$2 label=$3 alog
  alog="$HOME/apply-logs/$(date +%m%d-%H%M)-$(basename "$dir")-$label.log"
  if dry; then say "(dry-run) apply 생략: $dir $plan"; rm -f "$INFRA/$dir/$plan"; return 0; fi
  terraform -chdir="$INFRA/$dir" apply "$plan" 2>&1 | tee "$alog" | grep -E "Modif|Destr|Creat|Apply complete|Error" | sed 's/^/    /'
  local rc=${PIPESTATUS[0]}
  rm -f "$INFRA/$dir/$plan"
  [ "$rc" = 0 ] || die "apply 실패 (로그: $alog)"
  ok "apply 완료"
}

# ---------- 서울 AWS API 확인 (런북 1-3 Q2) ----------
# seoul_api_check → "OK" / "DOWN" / "AUTH" / "DNS" 중 하나 + 원문 한 줄
#   리허설(REHEARSAL=1)은 응답 없는 주소(192.0.2.1)로 보내 '서울 응답 없음'을 흉내 냄 (런북 4장)
seoul_api_check() {
  local out rc ep=()
  [ "$REHEARSAL" = 1 ] && ep=(--endpoint-url https://192.0.2.1)
  out=$(aws ec2 describe-availability-zones --region "$SEOUL" "${ep[@]}" \
        --cli-connect-timeout 5 --cli-read-timeout 10 --query 'AvailabilityZones[].State' --output text 2>&1); rc=$?
  if [ $rc = 0 ]; then echo "OK $out"
  elif echo "$out" | grep -qiE "ExpiredToken|AccessDenied|UnauthorizedOperation|InvalidClientTokenId|login|credentials"; then echo "AUTH $(echo "$out" | tail -1)"
  elif echo "$out" | grep -qiE "Could not resolve|Name or service not known|no such host"; then echo "DNS $(echo "$out" | tail -1)"
  else echo "DOWN $(echo "$out" | tail -1)"; fi
}

# ---------- 상태 조회 ----------
# 리허설 장애 주입 규칙 그룹(…-dnsfw-fault)·VPC 연결 (서울 API, --inject 에서만)
fault_group_id() {
  aws route53resolver list-firewall-rule-groups --region "$SEOUL" \
    --query "FirewallRuleGroups[?ends_with(Name,'-dnsfw-fault')].Id | [0]" --output text 2>/dev/null
}
fault_active() {
  local gid n
  gid=$(fault_group_id)
  { [ -n "$gid" ] && [ "$gid" != None ]; } || return 1
  n=$(aws route53resolver list-firewall-rule-group-associations --region "$SEOUL" --firewall-rule-group-id "$gid" \
      --query "length(FirewallRuleGroupAssociations[?Status!='DELETING'])" --output text 2>/dev/null)
  [ "${n:-0}" != 0 ]
}
# 장애 주입 도메인 목록에 있는 RDS 주소 (terraform output 대신)
fault_rds_domain() {
  local lid
  lid=$(aws route53resolver list-firewall-domain-lists --region "$SEOUL" \
        --query "FirewallDomainLists[?ends_with(Name,'-dnsfw-fault')].Id | [0]" --output text 2>/dev/null)
  { [ -n "$lid" ] && [ "$lid" != None ]; } || return 1
  aws route53resolver list-firewall-domains --region "$SEOUL" --firewall-domain-list-id "$lid" \
    --query 'Domains[0]' --output text 2>/dev/null | sed 's/\.$//'
}

# Route 53 전환용 헬스체크 ID: HC_FAILOVER_ID(팀 비공개 메모) → 없으면 Route 53 API 에서 'disabled 인 헬스체크'(전환용은 항상 disabled)
hc_failover_id() {
  if [ -n "${HC_FAILOVER_ID:-}" ]; then echo "$HC_FAILOVER_ID"; return 0; fi
  local ids
  ids=$(aws route53 list-health-checks --query 'HealthChecks[?HealthCheckConfig.Disabled==`true`].Id' --output text 2>/dev/null)
  [ "$(echo "$ids" | wc -w)" = 1 ] && echo "$ids"
}
# ID 를 못 읽으면 "조회실패"
hc_inverted() {
  local id; id=$(hc_failover_id)
  [ -n "$id" ] || { echo "조회실패"; return 1; }
  aws route53 get-health-check --health-check-id "$id" --query HealthCheck.HealthCheckConfig.Inverted --output text 2>/dev/null || echo "조회실패"
}
alarm_state() { aws cloudwatch describe-alarms --region us-east-1 --alarm-names "$HC_ALARM" --query "MetricAlarms[0].[StateValue,StateUpdatedTimestamp]" --output text; }
auth_ns() { dig +short NS "$DOMAIN" @8.8.8.8 2>/dev/null | head -1 | sed 's/\.$//'; }
apex_ips() { dig +short A "$DOMAIN" @"$1" 2>/dev/null | grep -oE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; }
lb_ip() { gcloud compute addresses describe "$LB_IP_NAME" --global --project="$GCP_PROJECT" --format='value(address)'; }
dms_state() { gcloud database-migration migration-jobs describe "$DMS_JOB" --region=$GCP_REGION --project="$GCP_PROJECT" --format='value(state,phase)' 2>/dev/null; }
sql_type() { gcloud sql instances describe "$SQL_INSTANCE" --project="$GCP_PROJECT" --format='value(instanceType)' 2>/dev/null; }
neg_healthy_count() {
  gcloud compute backend-services get-health "$LB_BS" --global --project="$GCP_PROJECT" \
    --format="value(status.healthStatus[].healthState)" 2>/dev/null | tr ';' '\n' | grep -c '^HEALTHY$'
}
url_map_target() { gcloud compute url-maps describe "$URL_MAP" --global --project="$GCP_PROJECT" --format='value(defaultService.basename())'; }
code() { curl -s -o /dev/null -m 10 -w '%{http_code}' "$1"; }
apex_server() { curl -s -D - -o /dev/null -m 10 "https://$DOMAIN/?t=$RANDOM" | tr -d '\r' | awk -F': ' 'tolower($1)=="server"{print $2}'; }
gitops_replicas() {
  gh api "repos/$GITOPS_REPO/contents/$GITOPS_FILE" --jq .content | base64 -d | grep -A1 "/spec/replicas" | awk '/value:/{print $2}' | sort -u | tr '\n' ' '
}

CUR=0
cleanup() { rm -f "$INFRA"/envs/gcp-prod/{dr,app,notice,rebuild,run,check}.tfplan; }
trap cleanup EXIT
