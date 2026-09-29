#!/usr/bin/env bash
# Keep the active client sending traffic after a MAC move so NCP/SRL do not age out the learnt MAC.
set -euo pipefail

CLIENT="${KEEPALIVE_CLIENT:-}"
if [[ -z "${CLIENT}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
  if [[ -f "${SCRIPT_DIR}/lab-client-lib.sh" ]]; then
    # shellcheck disable=SC1091
    source "${SCRIPT_DIR}/source-lab-lib.sh"
    CLIENT="$(lab_detect_active_client)"
  else
    CLIENT=client4
  fi
fi
MOVE_IP="${MOVE_IP:-172.16.101.1}"
GW="${CLIENT_GW:-172.16.101.254}"
KEEPALIVE_SECS="${KEEPALIVE_SECS:-600}"
PING_INTERVAL="${PING_INTERVAL:-5}"
BACKGROUND="${KEEPALIVE_BACKGROUND:-${KEEPALIVE_CONTINUOUS:-0}}"

usage() {
  cat <<EOF
Usage: $(basename "$0")

Ping from ${CLIENT} every ${PING_INTERVAL}s for ${KEEPALIVE_SECS}s (targets: gateway ${GW}, local ${MOVE_IP}).

Env:
  KEEPALIVE_SECS       Duration (default 600; 0 = exit)
  PING_INTERVAL        Seconds between rounds (default 5)
  KEEPALIVE_CLIENT     Docker client name (default client4)
  KEEPALIVE_BACKGROUND 1 = loop in background inside container (script exits)
  MOVE_IP, CLIENT_GW   Targets
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [[ -f "${SCRIPT_DIR}/lab-client-lib.sh" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/lab-client-lib.sh"
fi

if [[ "${BACKGROUND}" == "1" || "${KEEPALIVE_CONTINUOUS:-0}" == "1" ]]; then
  lab_keepalive_start "${CLIENT}"
  lab_keepalive_status
  exit 0
fi

if [[ "${KEEPALIVE_SECS}" == "0" ]]; then
  echo "KEEPALIVE_SECS=0 — nothing to do"
  exit 0
fi

if [[ -f "${SCRIPT_DIR}/lab-client-lib.sh" ]]; then
  if ! docker ps --format '{{.Names}}' | grep -qx "${CLIENT}"; then
    echo ">>> ${CLIENT} not running — starting and restoring VLAN"
    lab_ensure_container_running "${CLIENT}"
    lab_ensure_eth1 "${CLIENT}"
    if [[ "$(lab_vlan_ip "${CLIENT}" 2>/dev/null || true)" != "${MOVE_IP}" ]]; then
      lab_configure_vlan "${CLIENT}" "${MOVE_IP}"
    fi
  fi
elif ! docker ps --format '{{.Names}}' | grep -qx "${CLIENT}"; then
  echo "ERROR: container ${CLIENT} not running" >&2
  exit 1
fi

ping_once() {
  docker exec "${CLIENT}" ping -c 1 -W 2 "${GW}" >/dev/null 2>&1 || true
  docker exec "${CLIENT}" ping -c 1 -W 2 "${MOVE_IP}" >/dev/null 2>&1 || true
}

if [[ "${BACKGROUND}" == "1" ]]; then
  echo ">>> Background keepalive on ${CLIENT} (every ${PING_INTERVAL}s)"
  docker exec -d "${CLIENT}" sh -c "
    while true; do
      ping -c 1 -W 2 ${GW} >/dev/null 2>&1 || true
      ping -c 1 -W 2 ${MOVE_IP} >/dev/null 2>&1 || true
      sleep ${PING_INTERVAL}
    done
  "
  echo "Started. Stop with: docker exec ${CLIENT} pkill ping"
  exit 0
fi

echo "=== Keepalive pings (${CLIENT} -> ${GW}, ${MOVE_IP}) ==="
echo "Duration: ${KEEPALIVE_SECS}s  interval: ${PING_INTERVAL}s"
end=$(( $(date +%s) + KEEPALIVE_SECS ))
round=0
while [[ $(date +%s) -lt ${end} ]]; do
  ping_once
  round=$((round + 1))
  if (( round % 12 == 0 )); then
    echo "  ... ${round} rounds ($(date +%H:%M:%S))"
  fi
  sleep "${PING_INTERVAL}"
done
echo "Done (${round} rounds)."
