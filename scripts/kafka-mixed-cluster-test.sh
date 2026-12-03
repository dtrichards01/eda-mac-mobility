#!/usr/bin/env bash
# One EDA ClusterProducer whose broker list mixes two independent Kafka clusters:
# the three NAC brokers (47501-47503) and a separate "Umbrella" broker.
# Does each event go to NAC and Umbrella, or to only one cluster?
# Recreates the producer TRIALS times per broker order and records where each alarm lands.
# KEEP=1 leaves both clusters running.
set -euo pipefail

ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
if [[ ! -d "${ROOT}/manifests/kafka-3broker-test" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi
MAN="${ROOT}/manifests/kafka-3broker-test"
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
TOPIC=nac-test
PRODUCER=nac-mixed-test
TRIALS="${TRIALS:-4}"
KEEP="${KEEP:-0}"
NAC="nac.nac-kafka-test.svc.cluster.local"
UMB="umbrella.umbrella-kafka-test.svc.cluster.local:9092"
NAC_LIST="${NAC}:47501,${NAC}:47502,${NAC}:47503"
ALARMS=()

kubectl config use-context "${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}" >/dev/null

cleanup() {
  [[ "${KEEP}" == "1" ]] && { echo "KEEP=1: left both clusters running"; return; }
  echo "===== cleanup ====="
  kubectl -n eda-system delete clusterproducer "${PRODUCER}" --ignore-not-found
  ((${#ALARMS[@]})) && kubectl -n "${FABRIC_NS}" delete alarm "${ALARMS[@]}" --ignore-not-found >/dev/null
  kubectl delete ns nac-kafka-test umbrella-kafka-test --wait=false --ignore-not-found
}
trap cleanup EXIT

sed 's/\r$//' "${MAN}/cluster.yaml" | kubectl apply -f - >/dev/null
sed 's/\r$//' "${MAN}/umbrella.yaml" | kubectl apply -f - >/dev/null
kubectl -n nac-kafka-test rollout status deploy/nac-kafka --timeout=180s
kubectl -n umbrella-kafka-test rollout status deploy/umbrella-kafka --timeout=180s
NPOD=$(kubectl -n nac-kafka-test get pod -l app=nac-kafka -o jsonpath='{.items[0].metadata.name}')
UPOD=$(kubectl -n umbrella-kafka-test get pod -l app=umbrella-kafka -o jsonpath='{.items[0].metadata.name}')
KN="kubectl -n nac-kafka-test exec ${NPOD} -c broker-1 -- "
KU="kubectl -n umbrella-kafka-test exec ${UPOD} -c broker -- "
NBRK="-X brokers=127.0.0.1:47501,127.0.0.1:47502,127.0.0.1:47503"
UBRK="-X brokers=127.0.0.1:9092"

for _ in $(seq 1 30); do
  $KN rpk cluster health -X admin.hosts=127.0.0.1:9644 2>/dev/null | grep -q 'Healthy:.*true' && break
  sleep 2
done
$KN rpk topic create "${TOPIC}" -p 1 -r 3 ${NBRK} >/dev/null
$KU rpk topic create "${TOPIC}" -p 1 -r 1 ${UBRK} >/dev/null

echo "===== clusters ====="
echo "NAC:";      $KN rpk cluster info ${NBRK} | sed -n '/BROKERS/,/^$/p'
echo "Umbrella:"; $KU rpk cluster info ${UBRK} | sed -n '/BROKERS/,/^$/p'

hwm() { $1 rpk topic describe "${TOPIC}" -p $2 | awk 'NR==2 {print $NF}'; }

# raised <exec> <brokers> <alarm>: number of "raised" records for that alarm on the topic
raised() {
  local n; n=$(hwm "$1" "$2")
  [[ "${n}" == "0" ]] && { echo 0; return; }
  $1 timeout 15 rpk topic consume "${TOPIC}" -o start -n "${n}" $2 -f '%v\n' | python3 -c '
import sys, json
n = 0
for line in sys.stdin:
    d = json.loads(line)
    for e in d.get("entries", []):
        if e["keys"].get("alarm_name") == sys.argv[1] and not e["fields"].get("cleared"):
            n += 1
print(n)
' "$3"
}

producer() {
  kubectl apply -f - >/dev/null <<EOF
apiVersion: kafka.eda.nokia.com/v1
kind: ClusterProducer
metadata: {name: ${PRODUCER}, namespace: eda-system}
spec:
  brokers: $1
  requiredAcks: waitForAll
  maxRetry: 3
  timeout: 10s
  compressionCodec: none
  exports:
    - topic: ${TOPIC}
      path: .namespace.alarms.v1.alarm
      mode: onChange
      where: (.namespace.name = "${FABRIC_NS}" and type = "NacBrokerProbe")
EOF
}

alarm() {
  ALARMS+=("$1")
  kubectl apply -f - >/dev/null <<EOF
apiVersion: core.eda.nokia.com/v1
kind: Alarm
metadata: {name: $1, namespace: ${FABRIC_NS}}
spec:
  name: $1
  description: mixed-cluster probe $1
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

RUN=$(date +%H%M%S)
printf "\n%-15s %-6s %-22s %-5s %s\n" "ORDER" "TRIAL" "ALARM" "NAC" "UMBRELLA"
for order in umbrella-last umbrella-first; do
  if [[ "${order}" == umbrella-last ]]; then list="${NAC_LIST},${UMB}"; tag=ul; else list="${UMB},${NAC_LIST}"; tag=uf; fi
  for t in $(seq 1 "${TRIALS}"); do
    producer "${list}"
    sleep 8
    name="mix-${RUN}-${tag}-${t}"
    alarm "${name}"
    sleep 10
    printf "%-15s %-6s %-22s %-5s %s\n" "${order}" "${t}" "${name}" \
      "$(raised "${KN}" "${NBRK}" "${name}")" "$(raised "${KU}" "${UBRK}" "${name}")"
    kubectl -n eda-system delete clusterproducer "${PRODUCER}" >/dev/null
    sleep 4
  done
done

echo
echo "===== exporter log for ${PRODUCER} (creation and broker monitor) ====="
kubectl -n eda-system logs deploy/eda-kx --since=15m | grep "${PRODUCER}" \
  | grep -o -E '"msg":"[^"]*"|"broker":"[^"]*"' | sort | uniq -c || echo " none"
