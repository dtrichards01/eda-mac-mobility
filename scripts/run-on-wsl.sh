#!/usr/bin/env bash
# Copy scripts to /tmp with LF line endings (Windows CRLF safe) and run setup pipeline.
set -euo pipefail
SRC="/mnt/c/Users/darrenri/Projects/eda-mac-mobility"
DST="/tmp/eda-mac-mobility"
mkdir -p "${DST}/scripts"
for f in "${SRC}"/scripts/*.sh; do
  sed 's/\r$//' "$f" > "${DST}/scripts/$(basename "$f")"
  chmod +x "${DST}/scripts/$(basename "$f")"
done
# Python/HTML for mac-history viewer (server runs from SRC via EDA_MAC_MOBILITY_ROOT)
for f in mac-history-server.py mac_history_lib.py mac-history.html; do
  cp -f "${SRC}/scripts/${f}" "${DST}/scripts/${f}"
done
export FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
export KUBECTL_CONTEXT="${KUBECTL_CONTEXT:-kind-eda-demo-wsl2}"
export PATH="${DST}/scripts:${PATH}"
cd "${DST}"

run_one() {
  case "$1" in
    clients)  EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/lab-configure-clients.sh" ;;
    discover) "${DST}/scripts/discover-client-table-path.sh" ;;
    setup)    EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/setup.sh" ;;
    spoof)        EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/lab-spoof-mac-move.sh" ;;
    spoof-status) EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/lab-spoof-mac-move.sh" status ;;
    keepalive-status)
      EDA_MAC_MOBILITY_ROOT="${SRC}" bash -c ". '${DST}/scripts/lab-client-lib.sh' && lab_keepalive_status && lab_print_spoof_status"
      ;;
    keepalive) "${DST}/scripts/lab-keepalive-pings.sh" ;;
    verify)   "${DST}/scripts/verify-prometheus.sh" ;;
    open|prometheus) "${DST}/scripts/open-prometheus.sh" "${@:2}" ;;
    grafana)    EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/open-grafana.sh" "${@:2}" ;;
    influx|influxdb) EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/open-influxdb.sh" "${@:2}" ;;
    correlator) kubectl -n eda-monitoring logs deploy/mac-move-correlator --tail=50 -f ;;
    kafka)        "${DST}/scripts/kafka-setup.sh" ;;
    kafka-verify)
      if [[ "${2:-}" == "attachment" ]]; then
        EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/kafka-verify-attachment.sh"
      else
        "${DST}/scripts/kafka-verify.sh" "${2:-ncp-client-networks}"
      fi
      ;;
    kafka-3broker) EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/kafka-3broker-test.sh" ;;
    kafka-mixed) EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/kafka-mixed-cluster-test.sh" ;;
    rw-auth) EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/rw-auth-test.sh" ;;
    streams)      EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/apply-edb-streams.sh" ;;
    kafka-ui)     EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/open-kafka-console.sh" "${@:2}" ;;
    pf|prom-pf)   "${DST}/scripts/prometheus-pf.sh" "${2:-start}" ;;
    gf-pf)        "${DST}/scripts/grafana-pf.sh" "${2:-start}" ;;
    ix-pf)        "${DST}/scripts/influx-pf.sh" "${2:-start}" ;;
    pf-status)    "${DST}/scripts/lab-port-forwards.sh" status ;;
    pf-start)     "${DST}/scripts/lab-port-forwards.sh" start "${@:2}" ;;
    pf-stop)      "${DST}/scripts/lab-port-forwards.sh" stop "${@:2}" ;;
    pf-ensure)    "${DST}/scripts/lab-port-forwards.sh" ensure "${@:2}" ;;
    pf-watch)     "${DST}/scripts/lab-port-forwards.sh" watch ;;
    pf-watch-bg)  "${DST}/scripts/lab-port-forwards.sh" watch-bg ;;
    pf-open)      "${DST}/scripts/lab-port-forwards.sh" open "${2:-grafana}" ;;
    mac-history)  EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/open-mac-history.sh" ;;
    all)
      EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/lab-configure-clients.sh"
      "${DST}/scripts/discover-client-table-path.sh" || true
      EDA_MAC_MOBILITY_ROOT="${SRC}" "${DST}/scripts/setup.sh"
      ;;
    /) ;; # ignore path separators: setup / spoof
    *)
      echo "usage: $0 [clients|discover|setup|streams|spoof|spoof-status|keepalive|verify|open|grafana|influx|mac-history|pf|gf-pf|ix-pf|pf-status|pf-start|pf-ensure|pf-watch|kafka|kafka-verify|kafka-3broker|kafka-mixed|rw-auth|kafka-ui|correlator|all] ..." >&2
      echo "       Multiple commands run in order, e.g. $0 setup spoof" >&2
      exit 1
      ;;
  esac
}

if [[ $# -eq 0 ]]; then
  run_one all
else
  for arg in "$@"; do
    run_one "${arg}"
  done
fi
