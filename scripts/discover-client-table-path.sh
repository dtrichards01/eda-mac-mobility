#!/usr/bin/env bash
# Discover EQL path for NCP Client Table `networks`.
set -euo pipefail

FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
PRINT_ONLY=0
[[ "${1:-}" == "--print-only" ]] && PRINT_ONLY=1

paths=(
  ".namespace.clienttables.networks"
  ".namespace.clienttable.networks"
  ".namespace.clienttables.v1.networks"
  ".namespace.clientprovider.networks"
  ".namespace.clientproviders.networks"
  ".namespace.client.networks"
  ".namespace.clienttables.core_eda_nokia_com.v1.networks"
)

toolbox_pod="$(kubectl -n eda-system get pods -l eda.nokia.com/app=eda-toolbox -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [[ -z "${toolbox_pod}" ]]; then
  echo "ERROR: eda-toolbox not found" >&2
  exit 1
fi

found=""
for path in "${paths[@]}"; do
  query="${path}"
  if [[ "${path}" == *"namespace"* ]]; then
    query="${path} where (.namespace.name = \"${FABRIC_NS}\")"
  fi
  out="$(kubectl -n eda-system exec "${toolbox_pod}" -- edactl query "${query}" 2>&1 | head -5 || true)"
  if echo "${out}" | grep -qiE 'error|unknown|not found|forbidden'; then
    continue
  fi
  if [[ -n "${out//[[:space:]]/}" ]]; then
    found="${path}"
    break
  fi
done

if [[ "${PRINT_ONLY}" -eq 1 ]]; then
  [[ -n "${found}" ]] && echo "${found}"
  exit 0
fi

echo "=== Client Table path discovery (fabric: ${FABRIC_NS}) ==="
if [[ -n "${found}" ]]; then
  echo "HIT: ${found}"
  kubectl -n eda-system exec "${toolbox_pod}" -- edactl query "${found} where (.namespace.name = \"${FABRIC_NS}\")" 2>&1 | head -20
  echo
  echo "Set in export: path: ${found}"
  exit 0
fi

echo "No path returned rows. Run ./scripts/lab-configure-clients.sh first."
echo "Fallback export path: .namespace.clienttables.networks"
echo "Also try Queries UI autocomplete starting with .namespace.client"
exit 1
