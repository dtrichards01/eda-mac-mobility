#!/usr/bin/env bash
# WSL helper — delegates to Windows PowerShell port-forward manager.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PS1="${SCRIPT_DIR}/lab-port-forwards.ps1"
WIN_PS1="$(wslpath -w "${PS1}" 2>/dev/null || echo "${PS1}")"

if ! command -v powershell.exe >/dev/null 2>&1; then
  echo "ERROR: powershell.exe not found — run lab-port-forwards.ps1 from Windows PowerShell" >&2
  exit 1
fi

action="${1:-status}"
shift || true

case "${action}" in
  start|stop|restart|status|ensure|watch|watch-bg|open) ;;
  -h|--help)
    cat <<EOF
Usage: $(basename "$0") <start|stop|restart|status|ensure|watch|watch-bg|open> [id ...]

Aliases via run-on-wsl.sh: pf-status, pf-start, pf-ensure, pf-watch, pf-open

Config:  ${ROOT}/scripts/port-forwards.json
Local:   ${ROOT}/scripts/port-forwards.local.json  (copy from .example)
Windows: powershell -File scripts/lab-port-forwards.ps1 watch-bg
EOF
    exit 0
    ;;
  *)
    echo "Unknown action: ${action}" >&2
    exit 1
    ;;
esac

if [[ "${action}" == "ensure" && "${LAB_PF_QUIET:-}" == "1" ]]; then
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${WIN_PS1}" "${action}" -Quiet "$@"
else
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${WIN_PS1}" "${action}" "$@"
fi
