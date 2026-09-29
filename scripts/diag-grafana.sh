#!/usr/bin/env bash
set -euo pipefail
BASE="https://127.0.0.1:9443/core/httpproxy/v1/grafana-mac"
echo "=== HttpProxy paths ==="
for path in / /login /api/health /api/dashboards/uid/eda-mac-mobility /d/eda-mac-mobility/ /public/build/manifest.json; do
  code=$(curl -k -s -o /dev/null -w "%{http_code}" "${BASE}${path}")
  echo "  ${path} -> ${code}"
done
echo
echo "=== HTML base href ==="
curl -k -s "${BASE}/login" | grep -o '<base href="[^"]*"' || true
echo
echo "=== Direct in-cluster (no subpath) ==="
kubectl -n eda-monitoring exec deploy/grafana -- wget -qO- http://127.0.0.1:3000/api/health 2>/dev/null || true
echo
echo "=== WSL IP ==="
hostname -I | awk '{print $1}'
