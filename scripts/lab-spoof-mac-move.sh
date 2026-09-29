#!/usr/bin/env bash
# Toggle endpoint mobility: client1/leaf-1 <-> client4/leaf-4 for MOVE_IP.
# Detects live attachment via NCP (EDB), then switches to the other leaf.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"

CLONE_MAC="${CLONE_MAC:-1}"
WAIT_AGE="${WAIT_AGE:-90}"
SHORT_WAIT="${SHORT_WAIT:-15}"
KEEPALIVE_SECS="${KEEPALIVE_SECS:-600}"
KEEPALIVE_CONTINUOUS="${KEEPALIVE_CONTINUOUS:-1}"
PING_INTERVAL="${PING_INTERVAL:-5}"
# auto | to-client1 | to-client4
SPOOF_DIRECTION="${SPOOF_DIRECTION:-auto}"

usage() {
  cat <<EOF
Usage: $(basename "$0")

Toggle MAC/IP mobility lab traffic (native EDA Export/Kafka collect separately).

Detects where ${MOVE_IP} is live in NCP (leaf-1 or leaf-4), then moves to the other leaf.
No baseline reset required between runs.

Env:
  SPOOF_DIRECTION        auto (default), to-client1, to-client4
  KEEPALIVE_CONTINUOUS   1 = background pings forever on active client (default)
  KEEPALIVE_SECS         foreground ping duration if KEEPALIVE_CONTINUOUS=0 (default 600)
  CLONE_MAC, WAIT_AGE, SHORT_WAIT, CLAB_TOPO
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "${1:-}" == "status" || "${SPOOF_DIRECTION}" == "status" ]]; then
  lab_print_spoof_status
  exit 0
fi

lab_move_to_leaf() {
  local target_leaf="$1"
  local source_leaf target source
  source_leaf="$(lab_peer_leaf "${target_leaf}")"
  target="$(lab_client_for_leaf "${target_leaf}")"
  source="$(lab_client_for_leaf "${source_leaf}")"

  echo ">>> Move ${MOVE_IP}: ${source_leaf}/${source} -> ${target_leaf}/${target}"

  lab_keepalive_stop "${CLIENT1_NAME}"
  lab_keepalive_stop "${CLIENT4_NAME}"

  lab_preflight_clients "${target}"
  if [[ "$(lab_container_status "${source}")" == "running" ]]; then
    lab_ensure_eth1 "${source}" 2>/dev/null || true
  fi

  local source_ip ncp_leaf
  ncp_leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || true)"
  source_ip="$(lab_vlan_ip "${source}" 2>/dev/null || true)"

  if [[ "${ncp_leaf}" == "${source_leaf}" && "${source_ip}" == "${MOVE_IP}" ]]; then
    echo ">>> NCP + container agree: ${MOVE_IP} live on ${source_leaf} — short wait ${SHORT_WAIT}s"
    docker exec "${source}" ping -c 3 -W 2 "${CLIENT_GW}" >/dev/null 2>&1 || true
    sleep "${SHORT_WAIT}"
  elif [[ "${ncp_leaf}" == "${source_leaf}" ]]; then
    echo ">>> NCP shows ${source_leaf}; resync ${source} with ${MOVE_IP}"
    lab_ensure_container_running "${source}"
    lab_configure_vlan "${source}" "${MOVE_IP}"
    sleep "${SHORT_WAIT}"
  else
    echo ">>> No NCP row on ${source_leaf} — brief stabilize on ${source}"
    lab_ensure_container_running "${source}"
    lab_configure_vlan "${source}" "${MOVE_IP}"
    echo ">>> Wait ${WAIT_AGE}s for NCP baseline on ${source_leaf}"
    lab_wait_ncp_leaf "${source_leaf}" "${WAIT_AGE}" || true
  fi

  if [[ "${CLONE_MAC}" == "1" ]]; then
    lab_clone_mac_to "${target}" "${source}"
  fi

  lab_withdraw "${source}"

  echo ">>> Activate ${target} on ${target_leaf}"
  lab_ensure_container_running "${target}"
  lab_ensure_eth1 "${target}"
  lab_configure_vlan "${target}" "${MOVE_IP}"

  docker exec "${target}" ping -c 5 -W 2 "${CLIENT_GW}" >/dev/null 2>&1 || true

  lab_wait_ncp_leaf "${target_leaf}" "${WAIT_AGE}" || true

  lab_ensure_container_running "${target}"
  lab_ensure_eth1 "${target}"
  if [[ "$(lab_vlan_ip "${target}" 2>/dev/null || true)" != "${MOVE_IP}" ]]; then
    echo ">>> Re-apply ${MOVE_IP} on ${target} (container restarted during wait)"
    lab_configure_vlan "${target}" "${MOVE_IP}"
  fi

  if [[ "${KEEPALIVE_CONTINUOUS}" == "1" ]]; then
    lab_keepalive_start "${target}"
  elif [[ "${KEEPALIVE_SECS}" != "0" ]]; then
    echo ">>> Foreground keepalive on ${target} (${KEEPALIVE_SECS}s)"
    export KEEPALIVE_SECS PING_INTERVAL MOVE_IP CLIENT_GW KEEPALIVE_CLIENT="${target}"
    sed 's/\r$//' "${ROOT}/scripts/lab-keepalive-pings.sh" | bash
  fi

  lab_capture_original_macs
  lab_save_state "${target}"

  echo ">>> NCP logs"
  kubectl -n eda-system logs deploy/eda-networksclientprovider-ncp-clab-3-tier --tail=15 2>/dev/null || true
}

echo "=== MAC move lab (NCP-aware toggle) ==="
echo "MOVE_IP: ${MOVE_IP}  direction: ${SPOOF_DIRECTION}"
if [[ "${KEEPALIVE_CONTINUOUS}" == "1" ]]; then
  echo "Keepalive: continuous background pings (KEEPALIVE_CONTINUOUS=0 for timed foreground)"
else
  echo "Keepalive: foreground ${KEEPALIVE_SECS}s"
fi
echo

active_leaf="$(lab_detect_active_leaf)"
ncp_leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || echo unknown)"
case "${SPOOF_DIRECTION}" in
  auto)
    target_leaf="$(lab_peer_leaf "${active_leaf}")"
    ;;
  to-client1|client1|"${CLIENT1_NAME}")
    target_leaf=leaf-1
    ;;
  to-client4|client4|"${CLIENT4_NAME}")
    target_leaf=leaf-4
    ;;
  *)
    echo "ERROR: unknown SPOOF_DIRECTION=${SPOOF_DIRECTION}" >&2
    exit 1
    ;;
esac

active_client="$(lab_client_for_leaf "${active_leaf}")"
target_client="$(lab_client_for_leaf "${target_leaf}")"

echo "NCP live:    ${ncp_leaf}  (query: ${CLIENT_TABLE_PATH})"
echo "Detected:    ${active_leaf} (${active_client})"
echo "Target:      ${target_leaf} (${target_client})"
echo

if [[ "${active_leaf}" == "${target_leaf}" ]]; then
  echo ">>> Already live on ${target_leaf} per detection — ensure keepalive only"
  lab_keepalive_stop "${CLIENT1_NAME}"
  lab_keepalive_stop "${CLIENT4_NAME}"
  lab_keepalive_start "${target_client}"
  lab_save_state "${target_client}"
else
  lab_move_to_leaf "${target_leaf}"
fi

final_ncp="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || echo unknown)"
final_mac="$(lab_query_ncp_mac_for_ip "${MOVE_IP}" 2>/dev/null || echo unknown)"
echo
echo "Done. NCP: ${final_ncp}  MAC: ${final_mac}  client: ${target_client} (${target_leaf})"
echo "Next run: ./scripts/run-on-wsl.sh spoof  # toggles to $(lab_peer_leaf "${target_leaf}")"
echo "Status:   ./scripts/run-on-wsl.sh spoof-status"

# Restore Windows kubectl port-forwards (Grafana/Prom) after long spoof + API load.
if command -v powershell.exe >/dev/null 2>&1; then
  win_ps1="$(wslpath -w "${ROOT}/scripts/lab-port-forwards.ps1" 2>/dev/null || true)"
  if [[ -n "${win_ps1}" && -f "${ROOT}/scripts/lab-port-forwards.ps1" ]]; then
    echo ">>> Ensuring lab port-forwards (Grafana/Prometheus) ..."
    LAB_PF_QUIET=1 "${ROOT}/scripts/lab-port-forwards.sh" ensure || true
  fi
fi
