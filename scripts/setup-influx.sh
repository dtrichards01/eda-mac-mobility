#!/usr/bin/env bash
# Install InfluxDB OSS 2.7 and the EDA InfluxDB Exporter, then export the NCP Client Table.
set -euo pipefail

ROOT="${EDA_MAC_MOBILITY_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if [[ ! -d "${ROOT}/manifests/influxdb" && -d /mnt/c/Users/darrenri/Projects/eda-mac-mobility/manifests/influxdb ]]; then
  ROOT=/mnt/c/Users/darrenri/Projects/eda-mac-mobility
fi
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"

echo "=== InfluxDB OSS 2.7 + EDA exporter ==="
kubectl config use-context "${KUBECTL_CONTEXT}"
kubectl cluster-info >/dev/null

echo ">>> InfluxDB"
kubectl apply -k "${ROOT}/manifests/influxdb/"
kubectl -n eda-monitoring rollout status deploy/influxdb --timeout=300s

if ! kubectl get crd servers.influxdb.eda.nokia.com >/dev/null 2>&1; then
  echo ">>> Install Store app influxdb.eda.nokia.com v7.0.0"
  kubectl apply -f "${ROOT}/manifests/influx-export/app-installer.yaml"
  for _ in $(seq 1 60); do
    if kubectl get crd servers.influxdb.eda.nokia.com >/dev/null 2>&1; then
      break
    fi
    sleep 10
  done
fi

if ! kubectl get crd servers.influxdb.eda.nokia.com >/dev/null 2>&1; then
  echo "ERROR: InfluxDB Exporter CRD did not appear"
  kubectl -n eda-system get workflows.core.eda.nokia.com || true
  exit 1
fi

echo ">>> Wait for exporter deployment"
for _ in $(seq 1 36); do
  if kubectl -n eda-system rollout status deploy/eda-influxdb-exporter --timeout=10s >/dev/null 2>&1; then
    break
  fi
  sleep 5
done
kubectl -n eda-system rollout status deploy/eda-influxdb-exporter --timeout=180s

echo ">>> Influx Server (before Export, so the first sample is not dropped)"
kubectl apply -f "${ROOT}/manifests/influx-export/secret.yaml" -f "${ROOT}/manifests/influx-export/server.yaml"
for _ in $(seq 1 30); do
  ok="$(kubectl -n clab-3-tier-leaf-spine-dcgw get server.influxdb.eda.nokia.com influx -o jsonpath='{.status.connected}' 2>/dev/null || true)"
  if [[ "${ok}" == "true" ]]; then
    break
  fi
  sleep 2
done

echo ">>> NCP Client Table export"
kubectl apply -f "${ROOT}/manifests/influx-export/export.yaml"

echo
kubectl -n eda-monitoring get deploy/influxdb svc/influxdb pvc/influxdb-data pvc/influxdb-config
echo
echo "UI:  scripts/open-influxdb-windows.ps1   http://127.0.0.1:8086"
echo "     org eda   user admin   password eda-lab-influx"
echo "     bucket mac-mobility     token eda-mac-mobility-lab-token"
echo "EDA: Server/influx + Export/ncp-client-networks in clab-3-tier-leaf-spine-dcgw"
