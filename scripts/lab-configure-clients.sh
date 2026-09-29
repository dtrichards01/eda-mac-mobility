#!/usr/bin/env bash
# Configure WSL lab clients for VLAN 101 and generate NCP traffic.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"

echo "=== Configure VLAN 101 client IPs (NCP feed) ==="
lab_preflight_clients "${CLIENT1_NAME}" "${CLIENT4_NAME}"
lab_configure_vlan "${CLIENT1_NAME}" "${CLIENT1_IP}"
lab_configure_vlan "${CLIENT4_NAME}" "${CLIENT4_IP}"
lab_ping_mesh

# Baseline state: MOVE_IP on client1 (typical lab default)
lab_capture_original_macs
lab_save_state "${CLIENT1_NAME}"

echo "=== NCP operator (last lines) ==="
kubectl -n eda-system logs deploy/eda-networksclientprovider-ncp-clab-3-tier --tail=15 2>/dev/null || true

echo "Done. Check Discovered Networks Endpoints in EDA UI or discover-client-table-path.sh"
echo "Spoof toggles leaf: ./scripts/run-on-wsl.sh spoof"
