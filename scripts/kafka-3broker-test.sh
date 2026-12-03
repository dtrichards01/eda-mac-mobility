#!/usr/bin/env bash
# Does one EDA Kafka producer with three brokers send each record once, or once per broker?
# Builds a three-broker Redpanda cluster (one host, ports 47501-47503), points one
# ClusterProducer at all three, then sends one alarm per partition leader (0, 1, 2).
# KEEP=1 leaves the cluster and producer running.
set -euo pipefail

ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
if [[ ! -d "${ROOT}/manifests/kafka-3broker-test" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi
MAN="${ROOT}/manifests/kafka-3broker-test"
KNS=nac-kafka-test
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
TOPIC=nac-test
BRK="-X brokers=127.0.0.1:47501,127.0.0.1:47502,127.0.0.1:47503"
KEEP="${KEEP:-0}"

kubectl config use-context "${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}" >/dev/null

cleanup() {
  [[ "${KEEP}" == "1" ]] && { echo "KEEP=1: left ${KNS} and ClusterProducer nac-3broker-test running"; return; }
  echo "===== cleanup ====="
  kubectl -n "${FABRIC_NS}" delete alarm nac-probe-0 nac-probe-1 nac-probe-2 --ignore-not-found >/dev/null
  sleep 5
  kubectl -n eda-system delete clusterproducer nac-3broker-test --ignore-not-found
  kubectl delete ns "${KNS}" --wait=false --ignore-not-found
}
trap cleanup EXIT

sed 's/\r$//' "${MAN}/cluster.yaml" | kubectl apply -f -
kubectl -n "${KNS}" rollout status deploy/nac-kafka --timeout=180s
POD=$(kubectl -n "${KNS}" get pod -l app=nac-kafka -o jsonpath='{.items[0].metadata.name}')
K="kubectl -n ${KNS} exec ${POD} -c broker-1 --"

for _ in $(seq 1 30); do
  $K rpk cluster health -X admin.hosts=127.0.0.1:9644 2>/dev/null | grep -q 'Healthy:.*true' && break
  sleep 2
done

produce_counts() {
  local line="" p v
  for p in 9644 9645 9646; do
    v=$($K curl -s "http://127.0.0.1:${p}/public_metrics" \
      | awk '/^redpanda_kafka_request_latency_seconds_count/ && /redpanda_request="produce"/ {s+=$NF} END {print s+0}')
    line+="broker$((p - 9644))=${v} "
  done
  echo "${line}"
}

leader() { $K rpk topic describe "${TOPIC}" -p ${BRK} | awk 'NR==2 {print $2}'; }
hwm() { $K rpk topic describe "${TOPIC}" -p ${BRK} | awk 'NR==2 {print $NF}'; }

alarm() {
  kubectl apply -f - >/dev/null <<EOF
apiVersion: core.eda.nokia.com/v1
kind: Alarm
metadata:
  name: $1
  namespace: ${FABRIC_NS}
spec:
  name: $1
  description: three-broker probe $1
  group: core.eda.nokia.com
  kind: ConfigMap
  resource: $1
  severity: warning
  sourceGroup: core.eda.nokia.com
  sourceKind: ConfigEngine
  sourceResource: eda-ce
  type: NacBrokerProbe
EOF
}

echo "===== cluster ====="
$K rpk cluster info ${BRK} | sed -n '/BROKERS/,/^$/p'
$K rpk topic create "${TOPIC}" -p 1 -r 3 ${BRK}

echo "===== producer ====="
sed 's/\r$//' "${MAN}/producer.yaml" | kubectl apply -f -
sleep 8
kubectl -n eda-system logs deploy/eda-kx --since=1m | grep nac-3broker-test \
  | grep -o '"msg":"Creating async producer".*"brokers":"[^"]*"' || true

printf "\n%-8s %-7s %-34s %s\n" "STEP" "LEADER" "PRODUCE REQUESTS (cumulative)" "HWM"
printf "%-8s %-7s %-34s %s\n" "start" "$(leader)" "$(produce_counts)" "$(hwm)"
for target in 0 1 2; do
  if [[ "$(leader)" != "${target}" ]]; then
    $K rpk cluster partitions transfer-leadership --partition "${TOPIC}/0:${target}" ${BRK} \
      -X admin.hosts=127.0.0.1:9644,127.0.0.1:9645,127.0.0.1:9646 >/dev/null
    sleep 5
  fi
  alarm "nac-probe-${target}"
  sleep 10
  printf "%-8s %-7s %-34s %s\n" "alarm${target}" "$(leader)" "$(produce_counts)" "$(hwm)"
done

echo
echo "===== records on ${TOPIC} (rows before the sync marker are the producer's initial sync) ====="
$K timeout 15 rpk topic consume "${TOPIC}" -o start -n "$(hwm)" ${BRK} -f '%o %v\n' | python3 -c '
import sys, json
for line in sys.stdin:
    off, _, val = line.partition(" ")
    d = json.loads(val)
    if d.get("sync"):
        print(" offset", off, "producer sync marker")
        continue
    for e in d.get("entries", []):
        state = "cleared" if e["fields"].get("cleared") else "raised"
        print(" offset", off, e["keys"]["alarm_name"], state)
'

echo "===== replication ====="
$K rpk cluster health -X admin.hosts=127.0.0.1:9644 | grep -E 'Healthy|Under-replicated'
for p in 9644 9645 9646; do
  $K curl -s "http://127.0.0.1:${p}/v1/partitions/kafka/${TOPIC}/0" | python3 -c '
import sys, json
d = json.load(sys.stdin)
print(" broker", sys.argv[1], "leader", d.get("leader_id"), "replicas", sorted(r["node_id"] for r in d.get("replicas", [])), d.get("status"))
' "$((p - 9644))"
done

echo "===== exporter broker monitor (last 2m) ====="
kubectl -n eda-system logs deploy/eda-kx --since=2m | grep nac-3broker-test | grep 'Broker connection failed' \
  | grep -o '"broker":"[^"]*"' | sort | uniq -c || echo " none"
