#!/usr/bin/env bash
set -euo pipefail

cluster_name=$1
cluster_region=$2
metric_region=$3
metric_namespace=$4
metric_name=$5
target=$6

export AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=1
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
kubeconfig="$workdir/kubeconfig"

namespace=${target%/*}
service=${target#*/}
query_path="/api/v1/namespaces/$namespace/services/http:$service:8428/proxy/api/v1/query?query=vector%281%29"
reachable=0
if aws eks update-kubeconfig --name "$cluster_name" --region "$cluster_region" \
    --kubeconfig "$kubeconfig" --cli-connect-timeout 5 --cli-read-timeout 10 &&
    timeout 25 kubectl --kubeconfig "$kubeconfig" --request-timeout=15s get --raw "$query_path" |
      python3 -c 'import json, sys; response = json.load(sys.stdin); sys.exit(response.get("status") != "success")'; then
  reachable=1
else
  echo "VictoriaMetrics query through the EKS service proxy failed" >&2
fi

aws cloudwatch put-metric-data --region "$metric_region" --namespace "$metric_namespace" \
  --metric-name "$metric_name" --value "$reachable" --unit Count \
  --dimensions "ClusterName=$cluster_name,Target=$target" \
  --cli-connect-timeout 5 --cli-read-timeout 10
