#!/usr/bin/env bash
# Deploy Prometheus + EDA Remote Write CRs for MAC mobility tracking.
set -euo pipefail

ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# When scripts are copied to /tmp, manifests stay on the Windows mount:
if [[ ! -d "${ROOT}/manifests/prometheus" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests/prometheus ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
PROM_URL="${PROMETHEUS_URL:-http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write}"
CLIENT_TABLE_PATH="${CLIENT_TABLE_PATH:-}"

echo "=== eda-mac-mobility setup ==="
echo "Context:    ${KUBECTL_CONTEXT}"
echo "Fabric NS:  ${FABRIC_NS}"
echo "Prom URL:   ${PROM_URL}"
echo

kubectl config use-context "${KUBECTL_CONTEXT}"

if ! kubectl cluster-info >/dev/null 2>&1; then
  echo "ERROR: kubectl cannot reach cluster"
  exit 1
fi

if ! kubectl get crd destinations.remotewrite.eda.nokia.com >/dev/null 2>&1; then
  echo "ERROR: remotewrite CRD missing — install Store app remotewrite.eda.nokia.com"
  exit 1
fi

if [[ -z "${CLIENT_TABLE_PATH}" ]]; then
  echo ">>> Discovering Client Table EQL path (set CLIENT_TABLE_PATH to skip)"
  if CLIENT_TABLE_PATH="$("${ROOT}/scripts/discover-client-table-path.sh" --print-only 2>/dev/null || true)"; then
    [[ -n "${CLIENT_TABLE_PATH}" ]] && echo "Using path: ${CLIENT_TABLE_PATH}"
  fi
fi

echo ">>> Prometheus + Pushgateway"
kubectl apply -k "${ROOT}/manifests/prometheus/"
kubectl -n eda-monitoring rollout status deploy/prometheus --timeout=180s
kubectl -n eda-monitoring rollout status deploy/pushgateway --timeout=120s

echo ">>> MAC move correlator (Grafana attachment panels — on by default for demo; set ENABLE_CORRELATOR=0 for native-only)"
kubectl -n eda-monitoring create configmap mac-move-correlator \
  --from-file=mac-move-correlator.py="${ROOT}/scripts/mac-move-correlator.py" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f "${ROOT}/manifests/correlator/rbac.yaml"
kubectl apply -k "${ROOT}/manifests/correlator/"
if [[ "${ENABLE_CORRELATOR:-1}" == "1" ]]; then
  kubectl -n eda-monitoring scale deploy/mac-move-correlator --replicas=1
  kubectl -n eda-monitoring rollout status deploy/mac-move-correlator --timeout=300s
  echo "Correlator enabled (lab helper — not native EDA)."
else
  kubectl -n eda-monitoring scale deploy/mac-move-correlator --replicas=0 2>/dev/null || true
  echo "Correlator disabled (no mac_on_leaf in Grafana). Re-enable: ENABLE_CORRELATOR=1 ./scripts/setup.sh"
fi

echo ">>> Grafana (MAC mobility dashboard)"
kubectl apply -k "${ROOT}/manifests/grafana/"
kubectl -n eda-monitoring rollout status deploy/grafana --timeout=180s

echo ">>> EDA Remote Write + Kafka streams (namespace: ${FABRIC_NS})"
kubectl -n default delete destination,export --ignore-not-found prometheus ncp-client-networks srl-mac-table 2>/dev/null || true
export EDA_MAC_MOBILITY_ROOT="${ROOT}" FABRIC_NS="${FABRIC_NS}" PROMETHEUS_URL="${PROM_URL}" CLIENT_TABLE_PATH="${CLIENT_TABLE_PATH}"
"${ROOT}/scripts/apply-edb-streams.sh"

echo
kubectl -n "${FABRIC_NS}" get destination,export
echo
echo "Done. Next:"
echo "  ./scripts/lab-configure-clients.sh"
echo "  ./scripts/run-on-wsl.sh spoof          # toggle leaf-1 <-> leaf-4 (~13 min; run again to move back)"
echo "  ./scripts/run-on-wsl.sh spoof-status   # NCP leaf + MAC (Prom/Grafana)"
echo "  scripts/open-grafana-windows.ps1       # Grafana (Windows kubectl port-forward)"
echo "  scripts/lab-port-forwards.ps1 watch-bg   # auto-restart Grafana + Prometheus (+ local.json)"
echo "  ./scripts/run-on-wsl.sh pf-status        # list all configured forwards"
echo "  ./scripts/run-on-wsl.sh mac-history      # MAC search + Kafka attachment history UI :8765"
