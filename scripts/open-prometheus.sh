#!/usr/bin/env bash
# Ensure Prometheus port-forward is running and print starter PromQL.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"

PF_PORT="${PF_PORT:-9090}"
SAMPLE_MAC="${SAMPLE_MAC:-auto}"
SAMPLE_IP="${SAMPLE_IP:-172.16.101.1}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Ensure kubectl port-forward to Prometheus is running (background) and print queries.

Options:
  -p, --port PORT     Local port (default: ${PF_PORT})
  -q, --query-only    Print queries only (no port-forward)
  -f, --foreground    Block on port-forward (Ctrl+C to stop)
  -h, --help          Show this help

MAC: defaults to live NCP MAC (SAMPLE_MAC=auto). Override: SAMPLE_MAC=aa:bb:...
      Or: ./scripts/run-on-wsl.sh spoof-status

Open UI: http://127.0.0.1:${PF_PORT}  (from WSL or Windows host)
EOF
}

query_only=0
foreground=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port) PF_PORT="$2"; shift 2 ;;
    -q|--query-only) query_only=1; shift ;;
    -f|--foreground) foreground=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

resolved_mac="$(lab_resolve_sample_mac || true)"
if [[ -z "${resolved_mac}" ]]; then
  resolved_mac="<run spoof-status for NCP MAC>"
fi

print_queries() {
  cat <<EOF

=== Prometheus TSDB (MAC mobility) ===
URL:      http://127.0.0.1:${PF_PORT}
Login:    none (lab)

NCP MAC:  ${resolved_mac}
          ./scripts/run-on-wsl.sh spoof-status  (authoritative — paste into Grafana)

Attachment (leaf + port): use Kafka ncp-client-networks or:
  ./scripts/run-on-wsl.sh kafka-verify attachment

Starter PromQL (Graph tab unless noted):

  NCP endpoint (MAC+IP+BD — no leaf until labels.dynamic lands):
    {__name__="ncp_client_networks", networks_mac=~"(?i)${resolved_mac}"}

  NCP when node/interface RW labels work (26.8.1 — verify first):
    {__name__="ncp_client_networks", networks_mac=~"(?i)${resolved_mac}", node="leaf-1"}

  NCP by service IP:
    {__name__="ncp_client_networks", networks_ip="${SAMPLE_IP}"}

  SRL FDB per leaf (includes EVPN copies — NOT attachment):
    {__name__="srl_mac_table", mac_address=~"(?i)${resolved_mac}", network_instance_name="bd-1"}

  SRL activity by leaf (10m changes):
    max by (node_name) (changes({__name__="srl_mac_table", mac_address=~"(?i)${resolved_mac}", network_instance_name="bd-1"}[10m]))

  If instant empty:
    last_over_time(ncp_client_networks{networks_mac=~"(?i)${resolved_mac}"}[6h])

  Grafana (Windows): scripts/open-grafana-windows.ps1

  Optional correlator only (ENABLE_CORRELATOR=1):
    mac_on_leaf{mac=~"(?i)${resolved_mac}"}

If Execute shows "NetworkError": port-forward not running — re-run this script.

EOF
}

if [[ "${query_only}" -eq 1 ]]; then
  print_queries
  exit 0
fi

export PF_PORT
"${SCRIPT_DIR}/prometheus-pf.sh" start

print_queries
echo "Port-forward PID: $(cat /tmp/eda-mac-mobility-prometheus-pf.pid 2>/dev/null || echo n/a)"
echo "Stop with: ${SCRIPT_DIR}/prometheus-pf.sh stop"

if [[ "${foreground}" -eq 1 ]]; then
  echo "Foreground mode — press Ctrl+C to stop port-forward."
  tail -f /tmp/eda-mac-mobility-prometheus-pf.log
fi
