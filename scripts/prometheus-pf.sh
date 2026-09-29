#!/usr/bin/env bash
# Start or reuse kubectl port-forward to Prometheus (background, PID file).
set -euo pipefail

PROM_NS="${PROM_NS:-eda-monitoring}"
PF_PORT="${PF_PORT:-9090}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
PF_PIDFILE="${PF_PIDFILE:-/tmp/eda-mac-mobility-prometheus-pf.pid}"
PF_LOG="${PF_LOG:-/tmp/eda-mac-mobility-prometheus-pf.log}"
PF_BIND="${PF_BIND:-0.0.0.0}"

ready() {
  curl -sf "http://127.0.0.1:${PF_PORT}/-/ready" >/dev/null 2>&1
}

stop_pf() {
  if [[ -f "${PF_PIDFILE}" ]]; then
    local pid
    pid="$(cat "${PF_PIDFILE}")"
    kill "${pid}" 2>/dev/null || true
    rm -f "${PF_PIDFILE}"
  fi
}

start_pf() {
  kubectl config use-context "${KUBECTL_CONTEXT}" >/dev/null
  if ready; then
    return 0
  fi
  if [[ -f "${PF_PIDFILE}" ]]; then
    local pid
    pid="$(cat "${PF_PIDFILE}")"
    if kill -0 "${pid}" 2>/dev/null; then
      for _ in $(seq 1 15); do
        ready && return 0
        sleep 1
      done
    fi
    stop_pf
  fi
  echo "Starting Prometheus port-forward ${PF_BIND}:${PF_PORT} (log: ${PF_LOG})"
  kubectl -n "${PROM_NS}" port-forward --address "${PF_BIND}" svc/prometheus "${PF_PORT}:9090" \
    >>"${PF_LOG}" 2>&1 &
  echo $! > "${PF_PIDFILE}"
  for _ in $(seq 1 20); do
    ready && return 0
    sleep 1
  done
  echo "ERROR: Prometheus not ready on port ${PF_PORT} — see ${PF_LOG}" >&2
  return 1
}

case "${1:-start}" in
  start) start_pf ;;
  stop) stop_pf ;;
  status)
    if ready; then echo "ready on http://127.0.0.1:${PF_PORT}"; exit 0; fi
    echo "not ready"; exit 1
    ;;
  *) echo "usage: $0 [start|stop|status]"; exit 1 ;;
esac
