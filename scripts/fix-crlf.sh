#!/usr/bin/env bash
# Normalize scripts/*.sh to LF (Windows editors often save CRLF on /mnt/c).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
python3 - "$ROOT" <<'PY'
import sys
from pathlib import Path
root = Path(sys.argv[1])
for p in sorted((root / "scripts").glob("*.sh")):
    data = p.read_bytes().replace(b"\r\n", b"\n").replace(b"\r", b"\n")
    p.write_bytes(data)
    print("lf", p.name)
PY
