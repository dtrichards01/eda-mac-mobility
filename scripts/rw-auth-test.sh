#!/usr/bin/env bash
# Show the Authorization header EDA Remote Write sends for each Destination variant.
# KEEP=1 leaves the test resources in place.
set -euo pipefail
ROOT="${EDA_MAC_MOBILITY_ROOT:-/mnt/c/Users/darrenri/Projects/eda-mac-mobility}"
CTX="${KUBE_CONTEXT:-kind-eda-demo-wsl2}"
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
K="kubectl --context ${CTX}"
MANIFEST="${ROOT}/manifests/rw-auth-test/test.yaml"

cleanup() {
  if [[ "${KEEP:-0}" == "1" ]]; then echo "KEEP=1: leaving test resources"; return; fi
  echo "===== cleanup ====="
  ${K} -n "${FABRIC_NS}" delete export.remotewrite.eda.nokia.com rw-auth-test --ignore-not-found
  ${K} -n "${FABRIC_NS}" delete destination.remotewrite.eda.nokia.com \
    rw-auth-a-empty-type rw-auth-b-header rw-auth-c-apikey rw-auth-d-bearer --ignore-not-found
  ${K} delete ns nac-rw-test --ignore-not-found --wait=false
}
trap cleanup EXIT

${K} apply -f "${MANIFEST}"
${K} -n nac-rw-test rollout status deploy/echo --timeout=180s

echo "===== waiting 45s for remote write requests ====="
sleep 45

echo "===== Destination status ====="
${K} -n "${FABRIC_NS}" get destination.remotewrite.eda.nokia.com \
  rw-auth-a-empty-type rw-auth-b-header rw-auth-c-apikey rw-auth-d-bearer \
  -o custom-columns='NAME:.metadata.name,REACHABLE:.status.reachable,ERROR:.status.error'

echo "===== headers received (one line per distinct request shape) ====="
${K} -n nac-rw-test logs deploy/echo | grep path= | sort | uniq -c
