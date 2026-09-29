#!/usr/bin/env bash
set -euo pipefail
POD="$(kubectl -n eda-monitoring get pod -l app=influxdb -o jsonpath='{.items[0].metadata.name}')"
kubectl -n eda-monitoring cp /mnt/c/Users/darrenri/Projects/eda-mac-mobility/scripts/influx-query-node-times.flux "${POD}:/tmp/node-times.flux"
kubectl -n eda-monitoring exec "${POD}" -- influx query --org eda --token eda-mac-mobility-lab-token --host http://localhost:8086 --file /tmp/node-times.flux
