#!/usr/bin/env bash
# InfluxDB OSS UI — kubectl port-forward.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
IX_PORT="${IX_PORT:-8086}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Open the InfluxDB UI via kubectl port-forward.

Options:
  -p, --port PORT    Local port (default: ${IX_PORT})
  -b, --background   Start port-forward in background and print URLs
  -f, --foreground   Block on port-forward (default)
  -h, --help         Show this help

From Windows PowerShell (recommended — uses Windows kubectl, not WSL):
  C:\\Users\\darrenri\\Projects\\eda-mac-mobility\\scripts\\open-influxdb-windows.ps1
EOF
}

background=0
foreground=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port) IX_PORT="$2"; shift 2 ;;
    -b|--background) background=1; foreground=0; shift ;;
    -f|--foreground) foreground=1; background=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

kubectl config use-context "${KUBECTL_CONTEXT}" >/dev/null

if ! kubectl -n eda-monitoring get svc influxdb >/dev/null 2>&1; then
  echo "ERROR: influxdb service not found — run: scripts/setup-influx.sh" >&2
  exit 1
fi

wsl_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"

print_urls() {
  cat <<EOF

=== InfluxDB OSS ===
UI:
  http://127.0.0.1:${IX_PORT}
EOF
  if [[ -n "${wsl_ip}" ]]; then
    echo "  http://${wsl_ip}:${IX_PORT}   (use this from Windows if 127.0.0.1 fails)"
  fi
  cat <<EOF

Sign in:  organization eda    user admin    password eda-lab-influx
Bucket:   mac-mobility
Check:    measurement namespace_clienttables_networks
          fields normalized_node and normalized_interface
          tags networks_mac and networks_ip

EOF
}

if [[ "${background}" -eq 1 ]]; then
  export IX_PORT
  "${SCRIPT_DIR}/influx-pf.sh" start
  print_urls
  echo "Stop: ${SCRIPT_DIR}/influx-pf.sh stop"
  exit 0
fi

print_urls
echo "Starting port-forward on 0.0.0.0:${IX_PORT} — keep this terminal open (Ctrl+C to stop)."
echo

exec kubectl -n eda-monitoring port-forward --address 0.0.0.0 "svc/influxdb" "${IX_PORT}:8086"
