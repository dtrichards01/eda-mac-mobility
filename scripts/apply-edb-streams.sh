#!/usr/bin/env bash
# Apply Remote Write + Kafka export rules for NCP / SRL MAC mobility.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="${EDA_MAC_MOBILITY_ROOT:-${SCRIPT_DIR}/..}"
if [[ ! -d "${ROOT}/manifests/eda" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests/eda ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi

FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
PROM_URL="${PROMETHEUS_URL:-http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write}"
CLIENT_TABLE_PATH="${CLIENT_TABLE_PATH:-}"

echo "=== EDB streams: Remote Write + Kafka ==="
echo "Fabric NS: ${FABRIC_NS}"
kubectl config use-context "${KUBECTL_CONTEXT}"

if ! kubectl get crd destinations.remotewrite.eda.nokia.com >/dev/null 2>&1; then
  echo "ERROR: remotewrite CRD missing"
  exit 1
fi
if ! kubectl get crd clusterproducers.kafka.eda.nokia.com >/dev/null 2>&1; then
  echo "ERROR: kafka exporter CRD missing (install kafka.eda.nokia.com)"
  exit 1
fi

tmp="$(mktemp)"
sed "s|namespace: clab-3-tier-leaf-spine-dcgw|namespace: ${FABRIC_NS}|g" \
  "${ROOT}/manifests/eda/destination.yaml" > "${tmp}.dest"
sed -i "s|url: http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write|url: ${PROM_URL}|g" "${tmp}.dest"
kubectl apply -f "${tmp}.dest"

for f in export-ncp-client-networks.yaml export-srl-mac-table.yaml; do
  sed "s|namespace: clab-3-tier-leaf-spine-dcgw|namespace: ${FABRIC_NS}|g" \
    "${ROOT}/manifests/eda/${f}" > "${tmp}.${f}"
  if [[ -n "${CLIENT_TABLE_PATH}" && "${f}" == "export-ncp-client-networks.yaml" ]]; then
    sed -i "s|path: \\.namespace\\.clienttables\\.networks|path: ${CLIENT_TABLE_PATH}|g" "${tmp}.${f}"
  fi
  sed -i "s|clab-3-tier-leaf-spine-dcgw|${FABRIC_NS}|g" "${tmp}.${f}"
  kubectl apply -f "${tmp}.${f}"
done

sed "s|clab-3-tier-leaf-spine-dcgw|${FABRIC_NS}|g" \
  "${ROOT}/manifests/eda/kafka-cluster-producer.yaml" > "${tmp}.kafka"
kubectl apply -f "${tmp}.kafka"
rm -f "${tmp}" "${tmp}.dest" "${tmp}.export-ncp-client-networks.yaml" "${tmp}.export-srl-mac-table.yaml" "${tmp}.kafka"

echo
kubectl -n "${FABRIC_NS}" get destination,export -o wide
kubectl -n eda-system get clusterproducer eda-oss-streams -o wide
echo
echo "Prometheus: ncp_client_networks, srl_mac_table (MAC+node+BD labels; learnt filter via Kafka)"
echo "Kafka:      ncp-client-networks, srl-mac-table (+ alarms, deviations)"
echo "            NCP messages include provider-networks.node + interface"
echo "Console:    https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/"
