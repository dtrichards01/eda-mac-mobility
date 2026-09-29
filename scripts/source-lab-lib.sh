#!/usr/bin/env bash
# CRLF-safe source of lab-client-lib.sh (Windows editors on /mnt/c often save CRLF).
[[ -n "${LAB_CLIENT_LIB_LOADED:-}" ]] && return 0
_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source /dev/stdin <<< "$(sed 's/\r$//' "${_LIB_DIR}/lab-client-lib.sh")"
