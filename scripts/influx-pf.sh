#!/usr/bin/env bash
# Start or reuse kubectl port-forward to InfluxDB (background, PID file).
set -euo pipefail

INFLUX_NS="${INFLUX_NS:-eda-monitoring}"
IX_PORT="${IX_PORT:-8086}"
KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
PF_PIDFILE="${PF_PIDFILE:-/tmp/eda-mac-mobility-influx-pf.pid}"
PF_LOG="${PF_LOG:-/tmp/eda-mac-mobility-influx-pf.log}"
PF_BIND="${PF_BIND:-0.0.0.0}"

ready() {
  curl -sf "http://127.0.0.1:${IX_PORT}/health" >/dev/null 2>&1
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
  echo "Starting InfluxDB port-forward ${PF_BIND}:${IX_PORT} (log: ${PF_LOG})"
  kubectl -n "${INFLUX_NS}" port-forward --address "${PF_BIND}" svc/influxdb "${IX_PORT}:8086" \
    >>"${PF_LOG}" 2>&1 &
  echo $! > "${PF_PIDFILE}"
  for _ in $(seq 1 25); do
    ready && return 0
    sleep 1
  done
  echo "ERROR: InfluxDB not ready on port ${IX_PORT} — see ${PF_LOG}" >&2
  return 1
}

case "${1:-start}" in
  start) start_pf ;;
  stop) stop_pf ;;
  status)
    if ready; then echo "ready on http://127.0.0.1:${IX_PORT}"; exit 0; fi
    echo "not ready"; exit 1
    ;;
  *) echo "usage: $0 [start|stop|status]"; exit 1 ;;
esac
