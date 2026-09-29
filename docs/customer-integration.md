# Customer integration — NCP attachment history in InfluxDB

How a customer keeps MAC-move switch time and attachment history. **One native Export** writes the NCP Client Table into InfluxDB on each change and again every 60 seconds. That is the path to deploy. In this lab, Prometheus Remote Write and Kafka stay running so you can demo those alternatives and explain why the history is the InfluxDB Export.

**History store:** InfluxDB OSS 2.7 (or any Influx 2 write API the EDA `Server` CR can reach). The app `influxdb.eda.nokia.com` pushes; InfluxDB does not pull. Lab UI is Data Explorer (Table or Mosaic).

**Optional broker:** Redpanda CE in `eda-telemetry`. The lab [MAC history viewer](mac-history-viewer.md) reads topic `ncp-client-networks`. It is not required once InfluxDB has the series.

## What EDA exports

```text
EDB
 └── NCP Client Table (.namespace.clienttables.networks)
        │
        └── InfluxDB Exporter (on-change + 60s) ──► bucket mac-mobility
                    measurement namespace_clienttables_networks
                    fields normalized_node, normalized_interface

Optional:
        ├── Remote Write ──► Prometheus (MAC/IP samples; no leaf/port on 26.8.1)
        └── Kafka ClusterProducer ──► raw JSON for another system
```

| Sink | Mode | Customer use |
|------|------|----------------|
| **InfluxDB** | On change and every 60s | Switch time, leaf/port history, Mosaic per MAC |
| **Prometheus** | Samples about every 30s | Optional MAC/IP/BD counts |
| **Kafka** | Discrete JSON on change | Optional consumers that want the raw row |

EDA does not ship a product UI for “MAC moved at T”. Data Explorer Table and Mosaic are enough for one MAC. A customer portal can run the same Flux filter.

## Recommended split

| Customer goal | Primary source | Pattern |
|---------------|----------------|---------|
| **“When did MAC X move, and where was it?”** | NCP → **InfluxDB** | Fields `normalized_node` / `normalized_interface` over time. **Kafka and Prometheus are not required** |
| **“MAC X is on leaf Y / port Z”** (now) | NCP → InfluxDB last point | Or Queries / `spoof-status` |
| **Raw move event for another system** | NCP | Optional Kafka consumer on `ncp-client-networks` |
| **Endpoint identity series** (MAC, IP, BD counts) | NCP Remote Write | Optional Prometheus `ncp_client_networks` — not leaf/port history |
| **Dataplane FDB / learnt vs EVPN** | SRL | TSDB `srl_mac_table` + **customer filter** `type=learnt` in query or consumer |
| **MAC search + attachment timeline** | NCP → InfluxDB | One mosaic or table per MAC (`networks_mac` filter). Lab Kafka UI is optional: [mac-history-viewer.md](mac-history-viewer.md) |

See [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md) for Prometheus vs InfluxDB, and why switch time and attachment history are InfluxDB only.

## Kafka consumer (attachment moves)

Subscribe to `ncp-client-networks`. Each message is a full EDB row:

- **Keys:** `networks_mac`, `networks_ip`, `networks_bridgeDomain`, …
- **Attachment:** `fields.provider-networks.node`, `.interface`

**Move detection:** for a given MAC (or IP), compare consecutive messages; when `provider-networks.node` changes, emit a move event with broker timestamp.

Lab equivalent: `./scripts/run-on-wsl.sh kafka-verify attachment` or the MAC history viewer.

## TSDB consumer (PromQL / recording rules)

### NCP (`ncp_client_networks`)

- Labels today: `networks_mac`, `networks_ip`, `networks_bridgeDomain`, …
- **Future (when `labels.dynamic` works):** `node`, `interface` on the same series → attachment history in PromQL without Kafka.

Example (identity only, 26.8.1):

```promql
ncp_client_networks{networks_mac="aa:c1:ab:9b:01:80"}
```

### SRL (`srl_mac_table`)

Full FDB per leaf — includes **EVPN copies** on every leaf. Customer **must** restrict to local learn:

- **Kafka:** filter `fields.type == "learnt"` in consumer (Export `where: type=learnt` broken on 26.8.1).
- **PromQL (if `type` label exists on samples):** e.g. `srl_mac_table{type="learnt", mac_address="…"}`.

Inferring attachment from **learnt row over time per `node_name`** is valid for advanced customers who accept SRL semantics (timing vs NCP, possible lag). **NCP in InfluxDB is the attachment history.**

Example (activity — not attachment):

```promql
max by (node_name) (
  changes({__name__="srl_mac_table", mac_address="…", network_instance_name="bd-1"}[10m])
)
```

## Lab vs customer

| Lab artifact | Customer equivalent |
|--------------|---------------------|
| `kafka-verify attachment` | OSS Kafka consumer / stream processor |
| InfluxDB Data Explorer (Table / Mosaic) | Same Flux against the customer bucket |
| MAC history viewer (`mac-history`) | Optional Kafka portal |
| Grafana + correlator | Optional numeric timeline |
| `spoof` / `spoof-status` | Production traffic / real mobility |

## 26.8.1 gaps (customer impact)

| Gap | Customer workaround |
|-----|---------------------|
| NCP `node`/`interface` not on RW labels | InfluxDB fields `normalized_node` / `normalized_interface` |
| SRL `type=learnt` in Export `where` | Filter in Kafka consumer or post-ingest |
| No EDA MAC-move product UI | InfluxDB Data Explorer, or a portal that runs the same Flux |

Details: [LAB-STATUS.md](LAB-STATUS.md), [attachment-alignment.md](attachment-alignment.md).

## CR placement (reminder)

- `Export` + `Destination` (Remote Write): **fabric namespace** (`clab-3-tier-leaf-spine-dcgw` in lab).
- `ClusterProducer`: `eda-system` (`eda-oss-streams`).
- Operators: `eda-prw`, `eda-kx` in `eda-system`.

Manifests: `manifests/eda/`.
