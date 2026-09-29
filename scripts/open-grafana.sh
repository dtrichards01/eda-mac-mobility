#!/usr/bin/env bash
# Grafana MAC mobility — port-forward (reliable). HttpProxy + Grafana subpath is not used.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
GF_PORT="${GF_PORT:-3000}"
DASH_UID="${DASH_UID:-eda-mac-mobility}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Open Grafana MAC mobility dashboard via kubectl port-forward.

Options:
  -p, --port PORT   Local port (default: ${GF_PORT})
  -b, --background Start port-forward in background and print URLs
  -f, --foreground Block on port-forward (default)
  -h, --help       Show this help

From Windows PowerShell (keep a terminal open for -f):
  wsl -d Containerlab -u clab bash /mnt/c/Users/darrenri/Projects/eda-mac-mobility/scripts/run-on-wsl.sh grafana

From Windows PowerShell (recommended — uses Windows kubectl, not WSL):
  C:\\Users\\darrenri\\Projects\\eda-mac-mobility\\scripts\\open-grafana-windows.ps1
EOF
}

background=0
foreground=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port) GF_PORT="$2"; shift 2 ;;
    -b|--background) background=1; foreground=0; shift ;;
    -f|--foreground) foreground=1; background=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

kubectl config use-context "${KUBECTL_CONTEXT}" >/dev/null

if ! kubectl -n eda-monitoring get svc grafana >/dev/null 2>&1; then
  echo "ERROR: grafana service not found — run: ./scripts/run-on-wsl.sh setup" >&2
  exit 1
fi

wsl_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
dash_path="/d/${DASH_UID}/eda-mac-mobility"

print_urls() {
  cat <<EOF

=== Grafana MAC Mobility ===
Dashboard URLs (anonymous login — no password):
  http://127.0.0.1:${GF_PORT}${dash_path}
EOF
  if [[ -n "${wsl_ip}" ]]; then
    echo "  http://${wsl_ip}:${GF_PORT}${dash_path}   (use this from Windows if 127.0.0.1 fails)"
  fi
  cat <<EOF

Home:     http://127.0.0.1:${GF_PORT}/
Browse:   Dashboards → folder EDA → EDA MAC Mobility

MAC: paste NCP MAC from ./scripts/run-on-wsl.sh spoof-status into dashboard variable.
After spoof: time range Last 30m–3h. Attachment: Kafka panel / kafka-verify attachment.

EOF
}

if [[ "${background}" -eq 1 ]]; then
  export GF_PORT
  "${SCRIPT_DIR}/grafana-pf.sh" start
  print_urls
  echo "Stop: ${SCRIPT_DIR}/grafana-pf.sh stop"
  exit 0
fi

print_urls
echo "Starting port-forward on 0.0.0.0:${GF_PORT} — keep this terminal open (Ctrl+C to stop)."
echo

exec kubectl -n eda-monitoring port-forward --address 0.0.0.0 "svc/grafana" "${GF_PORT}:3000"
