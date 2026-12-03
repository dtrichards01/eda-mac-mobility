# Kafka exports — on-change EDB streams

Optional raw JSON. **Switch time and attachment history are InfluxDB** — [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md). Use Kafka when another system needs the full row, or for SRL `type == learnt`.

**UI:** [ui-interpretation-guide.md](ui-interpretation-guide.md). Optional lab viewer: [mac-history-viewer.md](mac-history-viewer.md).

## End-to-end flow

```text
EDB row change (NCP Client Table / SRL MAC / alarm / deviation)
        ↓
eda-kx operator (ClusterProducer eda-oss-streams)
        ↓
Redpanda broker (eda-telemetry) — topic per export rule
        ↓
Redpanda Console (HttpProxy on EDA :9443) or external consumer
```

| Layer | Component |
|-------|-----------|
| Broker | `kafka.eda-telemetry.svc.cluster.local:9092` (Redpanda CE) |
| Exporter operator | `eda-kx` in `eda-system` |
| Producer CR | `ClusterProducer/eda-oss-streams` in `eda-system` |
| Console | https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/ |
| Lab MAC history UI | http://127.0.0.1:8765/ — **custom app**, not Redpanda; see [mac-history-viewer.md](mac-history-viewer.md) |

**Exporter vs Importer:** `ClusterProducer` / `Producer` = **EDA → Kafka**. `ClusterConsumer` / `Consumer` = **Kafka → EDA** (not used for MAC mobility export).

## ClusterProducer rules

Manifest: [`manifests/eda/kafka-cluster-producer.yaml`](../manifests/eda/kafka-cluster-producer.yaml).

| Topic | EDB path | Mode | Where |
|-------|----------|------|-------|
| `alarms` | `.namespace.alarms.v1.alarm` | `onChange` | — |
| `deviations` | `.namespace.resources.cr.core_eda_nokia_com.v1.deviation` | `onChange` | — |
| `ncp-client-networks` | `.namespace.clienttables.networks` | `onChange` | fabric NS |
| `srl-mac-table` | `.namespace.node.srl.network-instance.bridge-table.mac-table.mac` | `onChange` | fabric NS |

Fabric filter example:

```yaml
where: (.namespace.name = "clab-3-tier-leaf-spine-dcgw")
```

**Do not** add `type = learnt` in Kafka `where` on 26.8.1 — EQL returns empty. Filter in the consumer: `fields.type == "learnt"`.

### NCP message shape (attachment point)

Kafka messages include nested fields such as:

- `provider-networks.node` — leaf where MAC is attached
- `provider-networks.interface` — access interface
- `normalized.*` — NCP-normalized view

Diff consecutive messages on the same MAC key to detect moves.

### SRL message shape

Full MAC table row: `type`, `destination`, `address`, node, bridge-domain, `last-update`, etc.

## Deploy

```bash
# Broker + Console + HttpProxy + ClusterProducer
./scripts/kafka-setup.sh

# Or apply producer only (broker already running):
./scripts/run-on-wsl.sh streams   # Remote Write + ClusterProducer together
```

Prerequisites: Store app `kafka.eda.nokia.com` installed (`eda-kx` operator).

## Verify

```bash
./scripts/run-on-wsl.sh spoof-status           # NCP MAC + leaf for filters
./scripts/run-on-wsl.sh kafka-verify attachment
./scripts/kafka-verify.sh
kubectl -n eda-system get clusterproducer eda-oss-streams -o yaml
```

Console: Topics → `ncp-client-networks`, `srl-mac-table` → consume live.

Port-forward fallback (WSL-only): `./scripts/open-kafka-console.sh` → `127.0.0.1:8088` (often fails from Windows host; prefer HttpProxy URL above).

## MAC move detection pattern

1. Subscribe to `ncp-client-networks` (primary — MAC+IP+node+interface).
2. Optionally correlate with `srl-mac-table` for learnt FDB rows before IP appears.
3. On each message, compare `(mac, ip, bridge_domain)` attachment fields to previous state.
4. Emit `mac_move` when `node` or `interface` changes.

Fallback: `mac-move-correlator` polls EDB and pushes `mac_move` to Pushgateway (see [architecture.md](architecture.md)).

## References

- [Nokia Kafka Exporter app](https://docs.eda.dev/26.8/apps/kafka/)
- [Remote Write exports](remote-write-exports.md) — Prometheus path for TSDB history
- [Several broker addresses in one producer](kafka-multi-broker-test.md) — 3-broker test: each record goes once to the partition leader, not to every broker
