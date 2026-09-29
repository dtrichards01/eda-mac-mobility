#!/usr/bin/env bash
set -euo pipefail

PROM_NS="${PROM_NS:-eda-monitoring}"
PF_PORT="${PF_PORT:-9090}"
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
SAMPLE_MAC="${SAMPLE_MAC:-auto}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"

resolved_mac="$(lab_resolve_sample_mac || true)"

echo "=== EDA exports ==="
kubectl -n "${FABRIC_NS}" get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com -o wide 2>/dev/null || true
kubectl -n eda-system get clusterproducer eda-oss-streams -o wide 2>/dev/null || true

echo
echo "=== NCP MAC (Prom/Grafana queries) ==="
echo "spoof-status:  ./scripts/run-on-wsl.sh spoof-status"
echo "resolved:      ${resolved_mac:-unknown — run clients + spoof first}"

echo
echo "=== Prometheus pod ==="
kubectl -n "${PROM_NS}" get pods -l app=prometheus

export PF_PORT PROM_NS
echo
echo "=== Query series (via port-forward ${PF_PORT}) ==="
"${SCRIPT_DIR}/prometheus-pf.sh" start

for prefix in ncp_client_networks srl_mac_table mac_on_leaf; do
  echo "--- ${prefix} ---"
  curl -sG "http://127.0.0.1:${PF_PORT}/api/v1/label/__name__/values" \
    --data-urlencode "match[]={__name__=~\"${prefix}\"}" \
    --data-urlencode "match[]={__name__=~\"${prefix}_.*\"}" | python3 -m json.tool 2>/dev/null | head -20 || true
  echo
done

echo "--- sample ncp_client_networks (check node/interface labels) ---"
curl -sG "http://127.0.0.1:${PF_PORT}/api/v1/series" \
  --data-urlencode 'match[]={__name__="ncp_client_networks"}' | python3 -m json.tool 2>/dev/null | head -50 || true

if [[ -n "${resolved_mac}" ]]; then
  echo "--- sample srl_mac_table for NCP MAC ${resolved_mac} ---"
  curl -sG "http://127.0.0.1:${PF_PORT}/api/v1/series" \
    --data-urlencode "match[]={__name__=\"srl_mac_table\", mac_address=~\"(?i)${resolved_mac}\"}" | python3 -m json.tool 2>/dev/null | head -60 || true
fi

echo "--- optional mac_on_leaf (correlator — only if ENABLE_CORRELATOR=1) ---"
curl -sG "http://127.0.0.1:${PF_PORT}/api/v1/series" \
  --data-urlencode 'match[]={__name__="mac_on_leaf"}' | python3 -m json.tool 2>/dev/null | head -20 || true

echo
echo "=== Attachment (authoritative) ==="
echo "Kafka: ./scripts/run-on-wsl.sh kafka-verify attachment"
echo "NCP:   ./scripts/run-on-wsl.sh spoof-status"
echo
echo "=== Grafana ==="
kubectl -n "${PROM_NS}" get pods -l app=grafana 2>/dev/null || true
echo "Windows: scripts/open-grafana-windows.ps1"
echo "WSL: ./scripts/open-grafana.sh"
echo
echo "Open http://127.0.0.1:${PF_PORT} for PromQL"
