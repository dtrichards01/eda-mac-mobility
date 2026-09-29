#!/usr/bin/env bash
# Deploy OSS Kafka broker (eda-telemetry-lab pattern) + EDA ClusterProducer exports.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="${EDA_MAC_MOBILITY_ROOT:-${SCRIPT_DIR}/..}"
if [[ ! -d "${ROOT}/manifests/kafka" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests/kafka ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"

echo "=== Kafka broker + EDA exporter ==="
kubectl config use-context "${KUBECTL_CONTEXT}"

if ! kubectl get crd clusterproducers.kafka.eda.nokia.com >/dev/null 2>&1; then
  echo "ERROR: Kafka Exporter CRD missing — install Store app kafka.eda.nokia.com (operator: eda-kx)"
  exit 1
fi

echo ">>> Kafka-API broker (Redpanda CE, namespace eda-telemetry)"
kubectl apply -k "${ROOT}/manifests/kafka/"
kubectl -n eda-telemetry rollout status deploy/kafka --timeout=300s
kubectl -n eda-telemetry rollout status deploy/redpanda-console --timeout=180s

echo ">>> Redpanda Console HttpProxy (EDA :9443)"
kubectl apply -f "${ROOT}/manifests/kafka/httpproxy.yaml"

echo ">>> ClusterProducer (alarms, deviations, NCP, SRL MAC)"
kubectl apply -f "${ROOT}/manifests/eda/kafka-cluster-producer.yaml"

echo
kubectl -n eda-telemetry get pods,svc
kubectl -n eda-system get clusterproducer eda-oss-streams -o wide 2>/dev/null || \
  kubectl -n eda-system get clusterproducer

echo
echo "Broker: kafka.eda-telemetry.svc.cluster.local:9092"
echo "Topics: alarms, deviations, ncp-client-networks, srl-mac-table (auto-created)"
echo "UI:      https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/"
echo "         (or ./scripts/open-kafka-console.sh for port-forward fallback)"
echo "Verify:  ./scripts/kafka-verify.sh"
