#!/usr/bin/env bash
# Start MAC history viewer (Kafka + NCP) and print URL.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# run-on-wsl.sh copies only .sh to /tmp — Python/HTML stay in the source repo.
ROOT="$(cd "${EDA_MAC_MOBILITY_ROOT:-${SCRIPT_DIR}/..}" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"
HOST="${MAC_HISTORY_HOST:-0.0.0.0}"
PORT="${MAC_HISTORY_PORT:-8765}"
PIDFILE="${MAC_HISTORY_PIDFILE:-/tmp/eda-mac-mobility-history.pid}"
LOG="${MAC_HISTORY_LOG:-/tmp/eda-mac-mobility-history.log}"
MAC="${1:-${MAC_HISTORY_MAC:-}}"
IP="${2:-${MAC_HISTORY_IP:-}}"

export KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
export FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"

if [[ -z "${MAC}" && -z "${IP}" ]]; then
  MAC="$(lab_query_ncp_mac_for_ip "${MOVE_IP}" 2>/dev/null || true)"
  IP="${MOVE_IP}"
fi

if [[ -f "${PIDFILE}" ]]; then
  old="$(cat "${PIDFILE}" 2>/dev/null || true)"
  if [[ -n "${old}" ]] && kill -0 "${old}" 2>/dev/null; then
    if curl -sf "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1; then
      echo "MAC history viewer already running (pid ${old})"
    else
      kill "${old}" 2>/dev/null || true
      rm -f "${PIDFILE}"
    fi
  fi
fi

if ! curl -sf "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1; then
  echo "Starting MAC history viewer on ${HOST}:${PORT} (log: ${LOG})"
  nohup python3 "${ROOT}/scripts/mac-history-server.py" --host "${HOST}" --port "${PORT}" \
    >>"${LOG}" 2>&1 &
  echo $! > "${PIDFILE}"
  for _ in $(seq 1 20); do
    curl -sf "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1 && break
    sleep 1
  done
fi

url="http://127.0.0.1:${PORT}/"
params=()
[[ -n "${MAC}" ]] && params+=("mac=${MAC}")
[[ -n "${IP}" ]] && params+=("ip=${IP}")
if [[ ${#params[@]} -gt 0 ]]; then
  url+="?$(IFS=\&; echo "${params[*]}")"
fi

echo ""
echo "=== MAC attachment history ==="
echo "URL: ${url}"
echo "Stop: kill \$(cat ${PIDFILE})"
echo ""
echo "Tip: MAC from ./scripts/run-on-wsl.sh spoof-status"
echo ""

if command -v powershell.exe >/dev/null 2>&1; then
  powershell.exe -NoProfile -Command "Start-Process '${url}'" >/dev/null 2>&1 || true
fi
