#!/usr/bin/env bash
# Smoke-test Kafka topics from the in-cluster broker.
set -euo pipefail

BROKER="${KAFKA_BROKER:-kafka.eda-telemetry.svc.cluster.local:9092}"
TOPIC="${1:-alarms}"
NUM="${KAFKA_VERIFY_NUM:-1}"

echo "Topics on ${BROKER}:"
kubectl -n eda-telemetry exec deploy/kafka -- \
  rpk topic list --brokers "${BROKER}"

echo
echo "Sample from topic=${TOPIC} (num=${NUM}):"
kubectl -n eda-telemetry exec deploy/kafka -- \
  rpk topic consume "${TOPIC}" --num "${NUM}" --offset start --brokers "${BROKER}"
