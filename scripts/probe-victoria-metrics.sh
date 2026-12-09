#!/usr/bin/env bash
set -euo pipefail

cluster_name=$1
cluster_region=$2
metric_region=$3
metric_namespace=$4
metric_name=$5
target=$6

for executable in aws kubectl python3 timeout mktemp; do
  if ! command -v "$executable" >/dev/null; then
    echo "VictoriaMetrics probe dependency missing: $executable; no heartbeat published" >&2
    exit 127
  fi
done

export AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=3
export AWS_PAGER=""
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
kubeconfig="$workdir/kubeconfig"

namespace=${target%/*}
service=${target#*/}
query_path="/api/v1/namespaces/$namespace/services/http:$service:8428/proxy/api/v1/query?query=vector%281%29"
if ! timeout --kill-after=2s 60s aws eks update-kubeconfig \
    --name "$cluster_name" --region "$cluster_region" --kubeconfig "$kubeconfig" \
    --cli-connect-timeout 5 --cli-read-timeout 10; then
  echo "VictoriaMetrics probe could not acquire EKS kubeconfig; no heartbeat published" >&2
  exit 1
fi

reachable=0
for attempt in 1 2; do
  if timeout --kill-after=2s 25s kubectl --kubeconfig "$kubeconfig" \
      --request-timeout=15s get --raw "$query_path" |
      python3 -c 'import json, sys; response = json.load(sys.stdin); sys.exit(response.get("status") != "success")'; then
    reachable=1
    break
  fi
  echo "VictoriaMetrics EKS service proxy query failed (attempt $attempt/2)" >&2
  if [[ "$attempt" == 1 ]]; then
    sleep 3
  fi
done

if ! timeout --kill-after=2s 60s aws cloudwatch put-metric-data \
    --region "$metric_region" --namespace "$metric_namespace" \
    --metric-name "$metric_name" --value "$reachable" --unit Count \
    --dimensions "ClusterName=$cluster_name,Target=$target" \
    --cli-connect-timeout 5 --cli-read-timeout 10; then
  echo "VictoriaMetrics probe could not confirm CloudWatch heartbeat publication" >&2
  exit 1
fi
