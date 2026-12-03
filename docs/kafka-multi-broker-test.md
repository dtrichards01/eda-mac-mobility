# Kafka exporter with several broker addresses: test and results

## The question

NAC asked for one EDA Producer (or ClusterProducer) with three broker addresses
on one NAC host, ports 47501, 47502 and 47503. Their expectation was that EDA
sends every message to all three brokers.

That expectation is wrong. The `brokers` field is a Kafka **bootstrap list**.
EDA connects to any reachable address in the list, fetches cluster metadata, and
then sends each record **once**, to the leader of the topic partition. Copies on
the other brokers are made by Kafka replication, inside the cluster, not by EDA.
`requiredAcks: waitForAll` only makes EDA wait until the in-sync replicas have
the record; it still sends it once.

This was validated on the WSL #3 lab (kubectl context `kind-eda-demo-wsl2`) on
2026-11-20.

## Setup

| Item | Value |
|---|---|
| Cluster | 3 Redpanda v24.2.4 brokers in one pod, namespace `nac-kafka-test` ([cluster.yaml](../manifests/kafka-3broker-test/cluster.yaml)) |
| Broker ports | broker 0 → 47501, broker 1 → 47502, broker 2 → 47503 (same host, like the NAC system) |
| Advertised address | each broker advertises `nac.nac-kafka-test.svc.cluster.local:<its port>` |
| Topic | `nac-test`, 1 partition, replication factor 3 |
| EDA producer | ClusterProducer `nac-3broker-test` with all three addresses, `requiredAcks: waitForAll` ([producer.yaml](../manifests/kafka-3broker-test/producer.yaml)) |
| Events | Alarm CRs of type `NacBrokerProbe` in `clab-3-tier-leaf-spine-dcgw`, exported on change from `.namespace.alarms.v1.alarm` |
| Evidence | per-broker produce request count from each broker's `/public_metrics` (`redpanda_kafka_request_latency_seconds_count{redpanda_request="produce"}`), and the topic high watermark |

Between events the script moves partition leadership to a different broker
(`rpk cluster partitions transfer-leadership`), so each event should land on a
different broker if EDA follows the leader.

The lab broker `kafka.eda-telemetry` and the `eda-oss-streams` producer are not
touched.

## How to run

```bash
./scripts/run-on-wsl.sh kafka-3broker          # build, test, clean up
KEEP=1 ./scripts/run-on-wsl.sh kafka-3broker   # leave the cluster and producer running
```

Takes about two minutes. Cleanup deletes the probe alarms, the producer and the
`nac-kafka-test` namespace.

## Results

The exporter created one producer with the full bootstrap list:

```
"msg":"Creating async producer", "name":"eda-system/nac-3broker-test",
"brokers":"nac...:47501,nac...:47502,nac...:47503"
```

Per-broker produce requests (cumulative) after each step:

| Step | Partition leader | broker 0 (47501) | broker 1 (47502) | broker 2 (47503) | High watermark |
|---|---|---|---|---|---|
| start (initial sync) | 0 | 1 | 0 | 0 | 5 |
| alarm 0 raised | 0 | **2** | 0 | 0 | 6 |
| alarm 1 raised | 1 | 2 | **1** | 0 | 7 |
| alarm 2 raised | 2 | 2 | 1 | **1** | 8 |

Each event increased the produce count on **exactly one broker, the current
leader**, and the high watermark by exactly one. If EDA sent to all three, every
step would add one request on every broker and the topic would hold three
copies per event.

Records on `nac-test`:

```
offset 0 nac-probe-2 cleared   ┐
offset 1 nac-probe-3 cleared   │ initial sync of old (cleared) probe alarms
offset 2 nac-probe-1 cleared   │ from earlier runs
offset 3 nac-probe-0 cleared   ┘
offset 4 producer sync marker
offset 5 nac-probe-0 raised
offset 6 nac-probe-1 raised
offset 7 nac-probe-2 raised
```

One record per event, no duplicates. The alarm table keeps cleared alarms, so a
new producer re-sends them as its initial sync, followed by a `{"sync":true}`
marker. That is normal and not duplication.

Replication (done by the brokers):

```
Healthy:                          true
Under-replicated partitions (0):  []
broker 0/1/2: replicas [0, 1, 2] done
```

All three brokers hold every record because of replication factor 3, not
because EDA wrote to each.

An earlier test with three Services (three ports) in front of a **single**
broker gave the same result: one record per event.

## Mixing two independent clusters in one broker list

Follow-up question: if the list holds the three NAC brokers plus a fourth broker from
a separate system (VF3 FM Umbrella), does EDA send each event to the NAC leader **and**
to Umbrella?

No. EDA bootstraps from one address in the list and then uses only the cluster that
answered. Each event goes to one cluster, never both, and which one is not under your
control.

Test: the NAC cluster above plus an independent single-broker cluster
`umbrella.umbrella-kafka-test.svc.cluster.local:9092`
([umbrella.yaml](../manifests/kafka-3broker-test/umbrella.yaml)), with topic `nac-test`
on both. One ClusterProducer with all four addresses was created fresh 8 times, 4 with
Umbrella last in the list and 4 with Umbrella first, and one new alarm was raised each
time (2026-11-20):

| Broker order | Trial | Records on NAC | Records on Umbrella |
|---|---|---|---|
| Umbrella last | 1 | 0 | 1 |
| Umbrella last | 2 | 1 | 0 |
| Umbrella last | 3 | 0 | 1 |
| Umbrella last | 4 | 1 | 0 |
| Umbrella first | 1 | 1 | 0 |
| Umbrella first | 2 | 1 | 0 |
| Umbrella first | 3 | 0 | 1 |
| Umbrella first | 4 | 0 | 1 |

Each event landed on exactly one cluster. The target changed from one producer to the
next regardless of list order, because the Kafka client shuffles the bootstrap list.
In production this means the stream can switch between NAC and Umbrella whenever the
producer is recreated or the exporter restarts. If the connected cluster becomes
unreachable, the client may also fall back to the other cluster (expected from client
behaviour, not tested here).

To feed both systems, configure two producers, one per cluster, each with only that
cluster's brokers.

```bash
./scripts/run-on-wsl.sh kafka-mixed            # TRIALS=4 per order by default
```

## Exporter log caveat: "Broker connection failed"

The exporter runs a broker monitor every 10 s. For brokers in the list that it
has no open connection to (typically the non-leaders), it logs
`Broker connection failed ... connected: false`. In this run it logged two lines
each for 47502 and 47503. These are log lines only: no EDA alarm was raised, and
they stop when the producer is deleted. Do not read them as "EDA is trying to
write to every broker".

## What to ask NAC

1. Are 47501, 47502 and 47503 three brokers of **one** Kafka cluster, or three
   independent single-broker clusters? With independent clusters, EDA will only
   ever write to whichever one answers bootstrap first; the others get nothing.
2. What does each broker return as `advertised.listeners`? Those are the
   addresses EDA uses after bootstrap, so they must be resolvable and reachable
   from the EDA cluster (not `localhost`, not an internal-only name).
3. Is the target topic created with replication factor 3 (and suitable
   `min.insync.replicas`)? That, not the producer config, is what puts the data
   on all three brokers.

If NAC really needs the same message delivered to three separate clusters,
configure three EDA Producers, one per cluster, each with a single bootstrap
address.
