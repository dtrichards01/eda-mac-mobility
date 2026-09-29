#!/usr/bin/env bash
# Open Redpanda Console — EDA HttpProxy (Windows-friendly) or kubectl port-forward fallback.
set -euo pipefail

KAFKA_NS="${KAFKA_NS:-eda-telemetry}"
PF_PORT="${PF_PORT:-8088}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
PF_LOG="${PF_LOG:-/tmp/eda-mac-mobility-kafka-console-pf.log}"
EDA_HOST="${EDA_HOST:-https://127.0.0.1:9443}"
HTTPPROXY_PATH="${HTTPPROXY_PATH:-/core/httpproxy/v1/kafka-console/}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Open Redpanda Console for EDA Kafka Exporter topics.

Options:
  -p, --port PORT       Local port-forward port (default: ${PF_PORT})
  --pf-only             Skip EDA HttpProxy; use kubectl port-forward only
  -h, --help            Show this help

Preferred (Windows + WSL): EDA HttpProxy at
  ${EDA_HOST}${HTTPPROXY_PATH}

Topics: alarms, deviations, ncp-client-networks, srl-mac-table
EOF
}

pf_only=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port) PF_PORT="$2"; shift 2 ;;
    --pf-only) pf_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

kubectl config use-context "${KUBECTL_CONTEXT}" >/dev/null

if ! kubectl -n "${KAFKA_NS}" get svc redpanda-console >/dev/null 2>&1; then
  echo "ERROR: redpanda-console service not found in ${KAFKA_NS}" >&2
  echo "Run: sed 's/\\r$//' scripts/kafka-setup.sh | bash" >&2
  exit 1
fi

kubectl -n eda-system apply -f "${EDA_MAC_MOBILITY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)}/manifests/kafka/httpproxy.yaml" >/dev/null 2>&1 || \
  kubectl apply -f "$(dirname "${BASH_SOURCE[0]:-$0}")/../manifests/kafka/httpproxy.yaml"

kubectl -n "${KAFKA_NS}" get pods -l app=redpanda-console

print_topics() {
  cat <<EOF

Topics to inspect:
  alarms, deviations, ncp-client-networks, srl-mac-table
UI: Topics → pick topic → Messages

EOF
}

if [[ "${pf_only}" -eq 0 ]]; then
  proxy_health="${EDA_HOST}${HTTPPROXY_PATH}admin/health"
  if curl -kfsS "${proxy_health}" >/dev/null 2>&1; then
    echo
    echo "=== Redpanda Console (EDA HttpProxy) ==="
    echo "URL:   ${EDA_HOST}${HTTPPROXY_PATH}"
    echo "Login: EDA session / lab trust (same as EDA UI)"
    print_topics
    exit 0
  fi
  echo "NOTE: EDA HttpProxy not reachable yet at ${proxy_health}"
  echo "      (apply HttpProxy CR or wait a few seconds, then retry)"
  echo
fi

if curl -sf "http://127.0.0.1:${PF_PORT}/admin/health" >/dev/null 2>&1; then
  echo "Console reachable via port-forward: http://127.0.0.1:${PF_PORT}"
  print_topics
  exit 0
fi

wsl_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"

echo "=== Redpanda Console (kubectl port-forward) ==="
echo "Starting port-forward on 0.0.0.0:${PF_PORT} (logs: ${PF_LOG})"
echo
echo "Try in browser (keep this terminal open):"
echo "  http://127.0.0.1:${PF_PORT}"
if [[ -n "${wsl_ip}" ]]; then
  echo "  http://${wsl_ip}:${PF_PORT}   (if Windows cannot reach 127.0.0.1 from WSL)"
fi
echo
echo "Or use EDA HttpProxy (best on Windows):"
echo "  ${EDA_HOST}${HTTPPROXY_PATH}"
print_topics
echo "Press Ctrl+C to stop port-forward."
echo

exec kubectl -n "${KAFKA_NS}" port-forward --address 0.0.0.0 "svc/redpanda-console" "${PF_PORT}:8080" 2>&1 | tee "${PF_LOG}"
