# NCP Client Table — InfluxDB, Kafka, and Prometheus

**InfluxDB is the answer.** One Export on `.namespace.clienttables.networks`: on each NCP change, and the same table every 60 seconds. Leaf and port land as fields.

Prometheus Remote Write and Kafka stay running in this lab. Use them to demo the other sinks and to walk through why the history is the InfluxDB Export. Do not stop them.

**Related:** [influxdb-install.md](influxdb-install.md) (install and UI), [attachment-alignment.md](attachment-alignment.md) (which source is authoritative), [remote-write-exports.md](remote-write-exports.md) (Prometheus Export CR), [kafka-exports.md](kafka-exports.md) (ClusterProducer topics).

---

## What to use

| Question | Use | Leave unused |
|----------|-----|----------------|
| **When did this MAC move, and which leaf/port was it on?** | **InfluxDB** bucket `mac-mobility`, measurement `namespace_clienttables_networks` | Kafka, Prometheus |
| Current leaf and port right now | InfluxDB last point, or EDA Queries / `spoof-status` | — |
| Raw JSON event for an external consumer | Kafka `ncp-client-networks` | Not needed if InfluxDB is the history store |
| Counts, rates, Grafana metric panels | Prometheus | Not attachment history |

Switch time is the `_time` of the Influx point where `normalized_node` (and `normalized_interface`) changes for that MAC. History is the sequence of those points. Verified on this lab **2026-09-28**: MAC `aa:c1:ab:9b:01:80`, IP `172.16.101.1`, `normalized_node=leaf-4`, `normalized_interface=ethernet-1-5`.

---

## Prometheus vs InfluxDB

Both are time-series databases. They do not store a MAC move the same way.

| | Prometheus (`ncp_client_networks`) | InfluxDB (`namespace_clienttables_networks`) |
|--|--------------------------------------|-----------------------------------------------|
| What a point is | A **number** (the sample value) plus labels | A **time** plus **tags** and **fields** |
| MAC / IP | Labels. The label set **is** the series | **Tags** (`networks_mac`, `networks_ip`) |
| Leaf and port | Must be labels. On 26.8.1 `eda-prw` **does not write them** | **String fields** `normalized_node`, `normalized_interface` (also `provider-networks_node`, `provider-networks_interface`) |
| When the leaf changes | A new label would be a **new series**. The old series goes stale. There is no “this series updated” | The **same series** gets a new point. The field value changes from `leaf-1` to `leaf-4`. `_time` on that point is the switch |
| Cadence in this lab | Remote Write sample about every **30s** | Exporter `mode: both`: **on change** and every **60s** |
| Who writes it | `eda-prw` Remote Write | EDA app `influxdb.eda.nokia.com` (`eda-influxdb-exporter`) |
| Query | PromQL on labels | Flux or Data Explorer on the field |

Prometheus can show that a MAC/IP series exists. It cannot show the leaf or the port, and it cannot give a switch timestamp for the attachment. InfluxDB stores the leaf and port as field values on each write, so a range query is the history and the first changed value is the switch time.

The 60-second writes repeat the current leaf so the timeline stays filled in. The on-change write is the one that dates the move. You do not diff a second system to find it.

UI: http://127.0.0.1:8086 — organization `eda`, user `admin`, password `eda-lab-influx`, bucket `mac-mobility`. Open with `.\scripts\open-influxdb-windows.ps1`.

```flux
from(bucket: "mac-mobility")
  |> range(start: -30m)
  |> filter(fn: (r) => r._measurement == "namespace_clienttables_networks")
  |> filter(fn: (r) => r.networks_mac == "aa:c1:ab:9b:01:80")
  |> filter(fn: (r) => r._field == "normalized_node" or r._field == "normalized_interface")
```

CLI: `scripts/query-influx-ncp.sh`.

---

## Short answer (all three)

| Pipeline | What it ships | Leaf and port | Switch time and history |
|----------|---------------|---------------|-------------------------|
| **InfluxDB** export `ncp-client-networks` | Point on change and every 60s. MAC/IP are tags. Leaf and port are string fields | **Yes** — `normalized_node`, `normalized_interface` | **Yes. This is the store to use** |
| **Kafka** `ncp-client-networks` | Full EDB row JSON on change | Yes, in `fields.provider-networks` and `normalized` | Only after you build a consumer that diffs messages. Not required if InfluxDB is queried |
| **Prometheus** Remote Write `ncp-client-networks` | Numeric sample about every 30s | **No** on 26.8.1 (`eda-prw` does not apply `labels.dynamic`) | No |

Kafka preserves the nested row. Prometheus must map fields onto labels, and that mapping is incomplete. InfluxDB flattens the same row into tags and fields, and the leaf and port land as fields.

---

## Same source table

Both exports read the NCP **Client Table** in the fabric namespace:

| Export | CR kind | Operator | Mode |
|--------|---------|----------|------|
| Kafka topic `ncp-client-networks` | `ClusterProducer` `eda-oss-streams` | `eda-kx` | `onChange` |
| Metric `ncp_client_networks` | `Export` `ncp-client-networks` | `eda-prw` | `periodic` (30s) |

EQL path (both):

```text
.namespace.clienttables.networks
```

Fabric filter (both):

```text
(.namespace.name = "clab-3-tier-leaf-spine-dcgw")
```

Manifests: [`export-ncp-client-networks.yaml`](../manifests/eda/export-ncp-client-networks.yaml), [`kafka-cluster-producer.yaml`](../manifests/eda/kafka-cluster-producer.yaml).

---

## Example Kafka message (attachment present)

When the client moves or NCP updates the row, Kafka emits JSON like:

```json
{
  "path": ".namespace.clienttables.networks",
  "entries": [
    {
      "keys": {
        "namespace_name": "clab-3-tier-leaf-spine-dcgw",
        "networks_bridgeDomain": "bd-1",
        "networks_ip": "172.16.101.1",
        "networks_mac": "aa:c1:ab:9b:01:80",
        "networks_router": "router-1"
      },
      "fields": {
        "normalized": {
          "node": "leaf-1",
          "interface": "ethernet-1-5",
          "interfaceRef": "leaf-1-ethernet-1-5",
          "vlan": "101"
        },
        "provider-networks": {
          "node": "leaf-1",
          "interface": "ethernet-1-5",
          "interfaceRef": "leaf-1-ethernet-1-5",
          "vlan": "101",
          "uuid": "6a919e9d-3cb4-5c44-8024-5cc4f0992dbd"
        }
      }
    }
  ]
}
```

### How to read it

| Section | Role |
|---------|------|
| **`keys`** | Index / identity columns — IP, MAC, bridge domain, router (`networks_*` prefix in Kafka) |
| **`fields.provider-networks`** | **Authoritative attachment** — which leaf and port NCP believes owns the client |
| **`fields.normalized`** | Same attachment in normalized form (usually matches `provider-networks`) |

**Rule:** For “which leaf?”, use `fields.provider-networks.node` and `.interface` — **not** `keys` alone.

CLI: `./scripts/run-on-wsl.sh kafka-verify attachment`

---

## What Remote Write does instead

Remote Write does **not** publish the full JSON. The `eda-prw` operator turns each row into a Prometheus time series:

- **Metric name:** `ncp_client_networks` (from `metricName.regex` / `replacement` in the Export CR)
- **Labels:** only what the CR maps — static labels plus `labels.dynamic`

Configured in the lab Export CR:

```yaml
labels:
  static:
    - name: source
      value: ncp
    - name: client_table
      value: networks
  dynamic:
    - path: .namespace.clienttables.networks
      field: node
    - path: .namespace.clienttables.networks
      field: interface
```

### What you typically see in Prometheus

Series labels are mostly from the **key** side of the row, for example:

- `networks_mac`, `networks_ip`, `networks_bridgeDomain`, `namespace_name`, …
- `source=ncp`, `client_table=networks`

PromQL example (endpoint identity only):

```promql
ncp_client_networks{networks_mac="aa:c1:ab:9b:01:80"}
```

You generally **do not** get `node="leaf-1"` or `interface="ethernet-1-5"` on the series today.

---

## Why the difference?

```text
                    NCP Client Table (EDB)
                    .namespace.clienttables.networks
                              |
          +-------------------+-------------------+
          |                                       |
   Kafka (eda-kx)                          Remote Write (eda-prw)
   onChange                                 periodic 30s
          |                                       |
   Full row JSON                            Flat metric + labels
   keys + fields                            metricName + labels.static
   incl. fields.provider-networks.*         + labels.dynamic (configured)
          |                                       |
          v                                       v
   topic ncp-client-networks                  ncp_client_networks in TSDB
   node + interface in JSON                  MAC/IP/BD labels OK;
                                            node/interface often absent
```

### 1. Different serialization model

- **Kafka** = event stream of **whole records** (keys + nested `fields`).
- **Prometheus** = **flat** labels on a numeric sample. Anything not explicitly mapped is dropped.

### 2. Nested vs top-level fields

In Kafka, attachment lives under:

```text
fields.provider-networks.node
fields.provider-networks.interface
```

The Export CR asks for top-level `field: node` and `field: interface` on path `.namespace.clienttables.networks`. In EDB, those values are often exposed in Queries UI via the **normalized** view, but the Remote Write operator may not resolve the same nested path that Kafka serializes automatically.

### 3. Platform gap on 26.8.1 (`eda-prw`)

The Export CR schema and `labels.dynamic` configuration are **valid**. The break is in the **Remote Write operator** not applying those dynamic labels to the remote-write payload.

**Who should fix:** Nokia / EDA platform (`eda-prw`, Remote Write Store app).

**Check:**

```bash
kubectl -n eda-system logs deploy/eda-prw --tail=100
```

Look for label-mapping or field-resolution errors when the export runs.

**For switch time and attachment history, do not wait on this fix.** InfluxDB already stores `normalized_node` and `normalized_interface`. Prometheus stays a metric store for MAC/IP identity samples.

| Need | Use |
|------|-----|
| Switch time and leaf/port history | **InfluxDB** — not Kafka, not Prometheus |
| Current leaf + port | InfluxDB last point, `spoof-status`, or `edactl` |
| Raw JSON for another system | Kafka `ncp-client-networks` (optional) |
| MAC/IP/BD numeric series | Prometheus `ncp_client_networks` (optional) |
| Grafana “MAC on leaf” demo | Optional correlator (`mac_on_leaf` via Pushgateway) — lab bridge, not native EDA |

---

## Side-by-side

| Question | InfluxDB | Kafka | Prometheus Remote Write |
|----------|----------|-------|-------------------------|
| Same EDB path? | Yes (`.clienttables.networks` on the namespaced Export) | Yes | Yes |
| Leaf and port stored? | Yes, as fields | Yes, in JSON | No (not in series labels today) |
| Mode | on-change and every 60s | onChange | periodic (about every 30s) |
| Switch time | `_time` when `normalized_node` changes | Only if a consumer diffs messages | No |
| Attachment history | **Yes** | Event log, not a history query | No |
| CR | `influxdb` `Server` + `Export` | `ClusterProducer` | `remotewrite` `Export` + `Destination` |

---

## Common misconceptions

| Misconception | Reality |
|---------------|---------|
| “Kafka has more NCP data than Remote Write” | Same NCP row in EDB; Kafka exposes all fields, RW flattens and drops unmapped fields |
| “Remote Write is misconfigured because regex is wrong” | `metricName.regex` only renames the metric; it does not add `node`/`interface` |
| “Prometheus should show leaf-4 because SRL FDB has the MAC on leaf-4” | SRL MAC table includes **EVPN copies** on every leaf; attachment is the NCP row in InfluxDB |
| “Empty `node` in Prom means NCP has no entry” | NCP, Kafka, and InfluxDB have the entry; `eda-prw` is not labeling the Prom series |
| “Switch time needs Kafka and Prometheus” | InfluxDB fields `normalized_node` and `normalized_interface` are enough. Kafka and Prometheus are not required for switch time or attachment history |

---

## Verification checklist

1. **InfluxDB (switch time and history):** `.\scripts\open-influxdb-windows.ps1` or `scripts/query-influx-ncp.sh`
2. **NCP (current row):** `./scripts/run-on-wsl.sh spoof-status`
3. **Kafka (optional raw JSON):** `./scripts/run-on-wsl.sh kafka-verify attachment`
4. **Prometheus (optional; labels on series):**

   ```bash
   ./scripts/run-on-wsl.sh open
   ```

   In Graph, check whether `ncp_client_networks` has `node` / `interface` labels or only `networks_*`.

5. **EDA Queries UI:** `.namespace.clienttables.networks` — compare the row to InfluxDB fields `normalized_node` and `normalized_interface`.

---

## Summary

For **when a MAC moved** and **which leaf and port it was on over time**, query **InfluxDB**. Kafka and Prometheus are not part of that answer.

Kafka is the raw on-change JSON log. Prometheus is a numeric series of MAC/IP identity, and on 26.8.1 it does not carry leaf or port. InfluxDB is the history: one series per MAC/IP, with `normalized_node` and `normalized_interface` as fields that change at the switch.
