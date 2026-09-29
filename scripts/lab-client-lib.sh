#!/usr/bin/env bash
# Shared helpers for WSL MAC-mobility lab clients (client1/leaf-1, client4/leaf-4).
# Sourced by lab-spoof-mac-move.sh and lab-configure-clients.sh — do not execute directly.
[[ -n "${LAB_CLIENT_LIB_LOADED:-}" ]] && return 0
LAB_CLIENT_LIB_LOADED=1

CLIENT1_NAME="${CLIENT1_NAME:-client1}"
CLIENT4_NAME="${CLIENT4_NAME:-client4}"
CLIENT1_IP="${CLIENT1_IP:-172.16.101.1}"
CLIENT4_IP="${CLIENT4_IP:-172.16.101.2}"
MOVE_IP="${MOVE_IP:-${CLIENT1_IP}}"
CLIENT_PREFIX="${CLIENT_PREFIX:-24}"
CLIENT_GW="${CLIENT_GW:-172.16.101.254}"
CLAB_TOPO="${CLAB_TOPO:-/home/clab/3-tier-leaf-spine-s_spine/clab-s-spine-spine-leaf-sr-sim-srl.yaml}"
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
CLIENT_TABLE_PATH="${CLIENT_TABLE_PATH:-.namespace.clienttables.networks}"
PING_INTERVAL="${PING_INTERVAL:-5}"

lab_resolve_root() {
  if [[ -n "${EDA_MAC_MOBILITY_ROOT:-}" && -d "${EDA_MAC_MOBILITY_ROOT}/scripts" ]]; then
    printf '%s' "${EDA_MAC_MOBILITY_ROOT}"
    return 0
  fi
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
  if [[ -f "${here}/lab-configure-clients.sh" ]]; then
    printf '%s' "$(cd "${here}/.." && pwd)"
    return 0
  fi
  if [[ -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility ]]; then
    printf '%s' /mnt/c/Users/darrenri/Projects/eda-mac-mobility
    return 0
  fi
  printf '%s' "${here}/.."
}

lab_state_dir() {
  local root
  root="$(lab_resolve_root)"
  printf '%s/.lab' "${root}"
}

lab_state_file() {
  printf '%s/spoof-state.env' "$(lab_state_dir)"
}

lab_leaf_for() {
  case "$1" in
    "${CLIENT1_NAME}"|leaf-1) echo leaf-1 ;;
    "${CLIENT4_NAME}"|leaf-4) echo leaf-4 ;;
    *) echo "unknown" ;;
  esac
}

lab_client_for_leaf() {
  case "$1" in
    leaf-1) echo "${CLIENT1_NAME}" ;;
    leaf-4) echo "${CLIENT4_NAME}" ;;
    *) echo "" ;;
  esac
}

lab_peer_leaf() {
  case "$1" in
    leaf-1) echo leaf-4 ;;
    leaf-4) echo leaf-1 ;;
    *) echo "" ;;
  esac
}

lab_toolbox_pod() {
  kubectl -n eda-system get pods -l eda.nokia.com/app=eda-toolbox \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
}

lab_edactl_json() {
  local query="$1"
  local pod
  pod="$(lab_toolbox_pod)"
  [[ -n "${pod}" ]] || return 1
  kubectl -n eda-system exec "${pod}" -- edactl query -o json "${query}" 2>/dev/null
}

lab_query_ncp_leaf_for_ip() {
  local ip="${1:-${MOVE_IP}}"
  local fabric="${FABRIC_NS}"
  local json leaf
  json="$(lab_edactl_json "${CLIENT_TABLE_PATH} where (.namespace.name = \"${fabric}\")")" || return 1
  leaf="$(MOVE_IP="${ip}" FABRIC_NS="${fabric}" python3 -c "
import json, os, sys
ip = os.environ['MOVE_IP']
fabric = os.environ['FABRIC_NS']
raw = sys.stdin.read().strip()
if not raw:
    sys.exit(1)
data = json.loads(raw)
rows = data if isinstance(data, list) else data.get('results') or data.get('items') or []
for row in rows:
    if str(row.get('ip', '')) != ip:
        continue
    if str(row.get('.namespace.name', fabric)) != fabric:
        continue
    provider = row.get('provider-networks') or row.get('normalized') or {}
    node = str(provider.get('node', ''))
    if node.startswith('leaf-'):
        print(node)
        sys.exit(0)
sys.exit(1)
" <<<"${json}")" || return 1
  [[ -n "${leaf}" ]] && printf '%s' "${leaf}"
}

lab_query_ncp_mac_for_ip() {
  local ip="${1:-${MOVE_IP}}"
  local fabric="${FABRIC_NS}"
  local json mac
  json="$(lab_edactl_json "${CLIENT_TABLE_PATH} where (.namespace.name = \"${fabric}\")")" || return 1
  mac="$(MOVE_IP="${ip}" FABRIC_NS="${fabric}" python3 -c "
import json, os, sys
ip = os.environ['MOVE_IP']
fabric = os.environ['FABRIC_NS']
raw = sys.stdin.read().strip()
if not raw:
    sys.exit(1)
data = json.loads(raw)
rows = data if isinstance(data, list) else data.get('results') or data.get('items') or []
for row in rows:
    if str(row.get('ip', '')) != ip:
        continue
    if str(row.get('.namespace.name', fabric)) != fabric:
        continue
    mac = str(row.get('mac', '') or row.get('networks_mac', '')).strip()
    if mac:
        print(mac.lower())
        sys.exit(0)
sys.exit(1)
" <<<"${json}")" || return 1
  [[ -n "${mac}" ]] && printf '%s' "${mac}"
}

# Prom/Grafana/verify scripts: NCP MAC when SAMPLE_MAC=auto (default).
lab_resolve_sample_mac() {
  if [[ -n "${SAMPLE_MAC:-}" && "${SAMPLE_MAC}" != "auto" ]]; then
    printf '%s' "$(echo "${SAMPLE_MAC}" | tr '[:upper:]' '[:lower:]')"
    return 0
  fi
  if [[ -n "${VERIFY_MAC:-}" ]]; then
    printf '%s' "$(echo "${VERIFY_MAC}" | tr '[:upper:]' '[:lower:]')"
    return 0
  fi
  local mac
  mac="$(lab_query_ncp_mac_for_ip "${MOVE_IP}" 2>/dev/null || true)"
  [[ -n "${mac}" ]] && printf '%s' "${mac}"
}

lab_detect_active_leaf() {
  local leaf c1_ip c4_ip c1_st c4_st

  leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || true)"
  if [[ "${leaf}" == "leaf-1" || "${leaf}" == "leaf-4" ]]; then
    printf '%s' "${leaf}"
    return 0
  fi

  c1_ip="$(lab_vlan_ip "${CLIENT1_NAME}" 2>/dev/null || true)"
  c4_ip="$(lab_vlan_ip "${CLIENT4_NAME}" 2>/dev/null || true)"
  c1_st="$(lab_container_status "${CLIENT1_NAME}")"
  c4_st="$(lab_container_status "${CLIENT4_NAME}")"

  if [[ "${c4_ip}" == "${MOVE_IP}" && "${c1_ip}" != "${MOVE_IP}" ]]; then
    printf '%s' leaf-4
    return 0
  fi
  if [[ "${c1_ip}" == "${MOVE_IP}" && "${c4_ip}" != "${MOVE_IP}" ]]; then
    printf '%s' leaf-1
    return 0
  fi
  if [[ "${c4_st}" == "running" && "${c1_st}" != "running" ]]; then
    printf '%s' leaf-4
    return 0
  fi
  if [[ "${c1_st}" == "running" && "${c4_st}" != "running" ]]; then
    printf '%s' leaf-1
    return 0
  fi

  lab_load_state
  if [[ "${ACTIVE_LEAF:-}" == "leaf-1" || "${ACTIVE_LEAF:-}" == "leaf-4" ]]; then
    printf '%s' "${ACTIVE_LEAF}"
    return 0
  fi

  printf '%s' leaf-1
}

lab_wait_ncp_leaf() {
  local want="$1"
  local timeout="${2:-90}"
  local elapsed=0 leaf=""
  echo ">>> Wait for NCP: ${MOVE_IP} on ${want} (up to ${timeout}s)"
  while [[ "${elapsed}" -lt "${timeout}" ]]; do
    leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || true)"
    if [[ "${leaf}" == "${want}" ]]; then
      echo ">>> NCP confirms ${MOVE_IP} on ${want} (${elapsed}s)"
      return 0
    fi
    sleep 5
    elapsed=$((elapsed + 5))
  done
  echo "WARN: NCP still not on ${want} after ${timeout}s (last=${leaf:-none})" >&2
  return 1
}

lab_keepalive_marker="eda-mac-keepalive"

lab_keepalive_pid_file="/tmp/${lab_keepalive_marker}.pid"

lab_keepalive_running() {
  local name="$1"
  docker exec "${name}" sh -c "test -f '${lab_keepalive_pid_file}' && kill -0 \$(cat '${lab_keepalive_pid_file}') 2>/dev/null" 2>/dev/null
}

lab_keepalive_stop() {
  local name="$1"
  if [[ "$(lab_container_status "${name}")" == "running" ]]; then
    docker exec "${name}" sh -c "
      if test -f '${lab_keepalive_pid_file}'; then
        kill \$(cat '${lab_keepalive_pid_file}') 2>/dev/null || true
        rm -f '${lab_keepalive_pid_file}'
      fi
    " 2>/dev/null || true
  fi
}

lab_keepalive_start() {
  local name="$1"
  lab_ensure_container_running "${name}" || return 1
  lab_ensure_eth1 "${name}" || return 1
  if [[ "$(lab_vlan_ip "${name}" 2>/dev/null || true)" != "${MOVE_IP}" ]]; then
    lab_configure_vlan "${name}" "${MOVE_IP}"
  fi
  if lab_keepalive_running "${name}"; then
    echo ">>> Keepalive already running on ${name} ($(lab_leaf_for "${name}"))"
    return 0
  fi
  echo ">>> Start continuous keepalive on ${name} ($(lab_leaf_for "${name}")) every ${PING_INTERVAL}s"
  docker exec -d "${name}" sh -c "
    echo \$\$ > /tmp/${lab_keepalive_marker}.pid
    while true; do # ${lab_keepalive_marker}
      ping -c 1 -W 2 ${CLIENT_GW} >/dev/null 2>&1 || true
      ping -c 1 -W 2 ${MOVE_IP} >/dev/null 2>&1 || true
      sleep ${PING_INTERVAL}
    done
  "
  sleep 1
  if ! lab_keepalive_running "${name}"; then
    echo "WARN: keepalive loop did not start on ${name}" >&2
    return 1
  fi
}

lab_keepalive_status() {
  local name leaf running
  for name in "${CLIENT1_NAME}" "${CLIENT4_NAME}"; do
    leaf="$(lab_leaf_for "${name}")"
    if lab_keepalive_running "${name}"; then
      running=yes
    else
      running=no
    fi
    echo "keepalive ${name} (${leaf}): ${running}"
  done
}

lab_peer_for() {
  case "$1" in
    "${CLIENT1_NAME}") echo "${CLIENT4_NAME}" ;;
    "${CLIENT4_NAME}") echo "${CLIENT1_NAME}" ;;
    *) echo "" ;;
  esac
}

lab_standby_ip_for() {
  case "$1" in
    "${CLIENT1_NAME}") echo "${CLIENT1_IP}" ;;
    "${CLIENT4_NAME}") echo "${CLIENT4_IP}" ;;
    *) echo "" ;;
  esac
}

lab_container_status() {
  docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null || echo missing
}

lab_ensure_container_running() {
  local name="$1"
  local st
  st="$(lab_container_status "${name}")"
  case "${st}" in
    running) return 0 ;;
    missing)
      echo "ERROR: container ${name} not found (is clab deployed?)" >&2
      return 1
      ;;
    *)
      echo ">>> Starting ${name} (was ${st})"
      docker start "${name}" >/dev/null
      sleep 1
      ;;
  esac
}

lab_has_interface() {
  local name="$1" ifname="$2"
  docker exec "${name}" ip link show "${ifname}" >/dev/null 2>&1
}

lab_vlan_ip() {
  local name="$1"
  docker exec "${name}" ip -4 -o addr show dev eth1.101 2>/dev/null \
    | awk '{print $4}' | head -1 | cut -d/ -f1
}

lab_get_mac() {
  local name="$1" ifname="${2:-eth1}"
  docker exec "${name}" cat "/sys/class/net/${ifname}/address" 2>/dev/null \
    || docker exec "${name}" ip link show "${ifname}" 2>/dev/null | awk '/link\/ether/ {print $2; exit}'
}

lab_clab_reconcile() {
  if [[ ! -f "${CLAB_TOPO}" ]]; then
    echo "WARN: CLAB topo missing (${CLAB_TOPO}) — cannot auto-restore veth" >&2
    return 1
  fi
  echo ">>> clab deploy reconcile (restore veth; no --reconfigure)"
  sudo clab deploy -t "${CLAB_TOPO}"
}

lab_ensure_eth1() {
  local name="$1"
  lab_ensure_container_running "${name}" || return 1
  if lab_has_interface "${name}" eth1; then
    return 0
  fi
  echo ">>> ${name}: eth1 missing — attempting clab reconcile"
  lab_clab_reconcile || true
  lab_ensure_container_running "${name}" || return 1
  if lab_has_interface "${name}" eth1; then
    echo ">>> ${name}: eth1 restored"
    return 0
  fi
  echo "ERROR: ${name} has no eth1 after clab deploy" >&2
  echo "       Check: docker exec ${name} ip -br link" >&2
  return 1
}

lab_capture_original_macs() {
  local c1_mac c4_mac
  c1_mac="$(lab_get_mac "${CLIENT1_NAME}" 2>/dev/null || true)"
  c4_mac="$(lab_get_mac "${CLIENT4_NAME}" 2>/dev/null || true)"
  [[ -n "${c1_mac}" ]] && CLIENT1_ORIG_MAC="${c1_mac}"
  [[ -n "${c4_mac}" ]] && CLIENT4_ORIG_MAC="${c4_mac}"
}

lab_load_state() {
  ACTIVE_CLIENT=""
  CLIENT1_ORIG_MAC=""
  CLIENT4_ORIG_MAC=""
  local f
  f="$(lab_state_file)"
  [[ -f "${f}" ]] || return 0
  # shellcheck disable=SC1090
  source "${f}"
}

lab_save_state() {
  local active="$1"
  local dir f now ncp_leaf
  dir="$(lab_state_dir)"
  f="$(lab_state_file)"
  mkdir -p "${dir}"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  lab_load_state
  [[ -n "${CLIENT1_ORIG_MAC:-}" ]] || CLIENT1_ORIG_MAC="$(lab_get_mac "${CLIENT1_NAME}" 2>/dev/null || true)"
  [[ -n "${CLIENT4_ORIG_MAC:-}" ]] || CLIENT4_ORIG_MAC="$(lab_get_mac "${CLIENT4_NAME}" 2>/dev/null || true)"
  ncp_leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || true)"
  cat >"${f}" <<EOF
# eda-mac-mobility lab spoof state (auto-generated)
ACTIVE_CLIENT=${active}
ACTIVE_LEAF=$(lab_leaf_for "${active}")
NCP_LEAF=${ncp_leaf:-$(lab_leaf_for "${active}")}
MOVE_IP=${MOVE_IP}
CLIENT1_ORIG_MAC=${CLIENT1_ORIG_MAC:-}
CLIENT4_ORIG_MAC=${CLIENT4_ORIG_MAC:-}
LAST_MOVE=${now}
EOF
}

lab_detect_active_client() {
  lab_client_for_leaf "$(lab_detect_active_leaf)"
}

lab_configure_vlan() {
  local name="$1" ip="$2"
  echo ">>> ${name} -> ${ip}/${CLIENT_PREFIX} on eth1.101 (VLAN 101)"
  lab_ensure_eth1 "${name}"
  docker exec "${name}" sh -c "
    set -e
    ip link set eth1 up
    ip addr flush dev eth1 2>/dev/null || true
    ip link del eth1.101 2>/dev/null || true
    ip link add link eth1 name eth1.101 type vlan id 101
    ip addr flush dev eth1.101 2>/dev/null || true
    ip link set eth1.101 up
    ip addr add ${ip}/${CLIENT_PREFIX} dev eth1.101
    ip route replace ${ip%.*}.0/${CLIENT_PREFIX} dev eth1.101 scope link
    ip route replace default via ${CLIENT_GW} dev eth1.101 2>/dev/null || true
    ip -br addr show eth1.101
  "
}

lab_configure_standby() {
  local name="$1"
  lab_configure_vlan "${name}" "$(lab_standby_ip_for "${name}")"
}

lab_set_mac() {
  local name="$1" mac="$2" ifname="${3:-eth1}"
  [[ -n "${mac}" ]] || return 0
  echo ">>> ${name}: set ${ifname} MAC ${mac}"
  docker exec "${name}" sh -c "
    ip link set ${ifname} down
    ip link set ${ifname} address ${mac}
    ip link set ${ifname} up
  " 2>/dev/null || echo "WARN: could not set MAC on ${name}"
}

lab_clone_mac_to() {
  local dst="$1" src="$2"
  local mac
  lab_ensure_eth1 "${dst}" 2>/dev/null || true
  mac="$(lab_get_mac "${src}")"
  [[ -n "${mac}" ]] || { echo "WARN: no MAC on ${src}"; return 0; }
  echo ">>> clone ${src} MAC ${mac} -> ${dst}"
  lab_set_mac "${dst}" "${mac}"
}

lab_ping_mesh() {
  echo "=== Ping mesh (ARP/ND for NCP) ==="
  if [[ "$(lab_container_status "${CLIENT1_NAME}")" == "running" ]]; then
    docker exec "${CLIENT1_NAME}" ping -c 3 -W 2 "${CLIENT4_IP}" 2>/dev/null || true
    docker exec "${CLIENT1_NAME}" ping -c 2 -W 2 "${CLIENT_GW}" 2>/dev/null || true
  fi
  if [[ "$(lab_container_status "${CLIENT4_NAME}")" == "running" ]]; then
    docker exec "${CLIENT4_NAME}" ping -c 3 -W 2 "${CLIENT1_IP}" 2>/dev/null || true
    docker exec "${CLIENT4_NAME}" ping -c 2 -W 2 "${CLIENT_GW}" 2>/dev/null || true
  fi
}

lab_withdraw() {
  local name="$1"
  echo ">>> Withdraw ${name} (stop — MAC/IP leaves $(lab_leaf_for "${name}"))"
  docker stop "${name}" >/dev/null 2>&1 || true
}

lab_preflight_clients() {
  local need=("$@")
  local name
  for name in "${need[@]}"; do
    lab_ensure_eth1 "${name}" || return 1
  done
}

lab_print_spoof_status() {
  local active_leaf target_leaf active_client target_client ncp_leaf ncp_mac eth1_mac
  active_leaf="$(lab_detect_active_leaf)"
  target_leaf="$(lab_peer_leaf "${active_leaf}")"
  active_client="$(lab_client_for_leaf "${active_leaf}")"
  target_client="$(lab_client_for_leaf "${target_leaf}")"
  ncp_leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || echo -)"
  ncp_mac="$(lab_query_ncp_mac_for_ip "${MOVE_IP}" 2>/dev/null || echo -)"
  if [[ "$(lab_container_status "${active_client}")" == "running" ]]; then
    eth1_mac="$(lab_get_mac "${active_client}" 2>/dev/null || echo -)"
    eth1_mac="$(echo "${eth1_mac}" | tr '[:upper:]' '[:lower:]')"
  else
    eth1_mac="-"
  fi
  lab_load_state
  echo "=== MAC mobility lab state ==="
  echo "MOVE_IP:       ${MOVE_IP}"
  echo "NCP MAC:       ${ncp_mac:-unknown}  (use in Prom/Grafana — authoritative)"
  echo "NCP leaf:      ${ncp_leaf:-unknown}  (authoritative for next toggle)"
  echo "Active leaf:   ${active_leaf}  (${active_client})"
  echo "Active eth1:   ${eth1_mac}  (container L2; should match NCP MAC after spoof)"
  echo "Next spoof:    ${active_leaf} -> ${target_leaf}  (${active_client} -> ${target_client})"
  echo "client1:       $(lab_container_status "${CLIENT1_NAME}")  vlan101=$(lab_vlan_ip "${CLIENT1_NAME}" || echo -)  eth1=$(lab_get_mac "${CLIENT1_NAME}" 2>/dev/null | tr '[:upper:]' '[:lower:]' || echo -)"
  echo "client4:       $(lab_container_status "${CLIENT4_NAME}")  vlan101=$(lab_vlan_ip "${CLIENT4_NAME}" || echo -)  eth1=$(lab_get_mac "${CLIENT4_NAME}" 2>/dev/null | tr '[:upper:]' '[:lower:]' || echo -)"
  lab_keepalive_status
  if [[ -f "$(lab_state_file)" ]]; then
    echo "State file:    $(lab_state_file)"
    [[ -n "${LAST_MOVE:-}" ]] && echo "Last move:     ${LAST_MOVE}"
  else
    echo "State file:    (none — first spoof will move to ${target_leaf})"
  fi
}
