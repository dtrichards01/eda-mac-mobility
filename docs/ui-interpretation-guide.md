# UI interpretation guide — MAC mobility lab

How to read **EDA UI**, **InfluxDB**, **Prometheus**, **Kafka**, and the **MAC history viewer** after `./scripts/run-on-wsl.sh spoof`.

**Switch time and attachment history: InfluxDB.** One Export, on change and every 60 seconds, on the NCP Client Table. Prometheus and Kafka stay up so you can open them in the same demo and show why this view is the one to use. Detail: [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md). UI: `.\scripts\open-influxdb-windows.ps1` → http://127.0.0.1:8086, bucket `mac-mobility`, measurement `namespace_clienttables_networks`, fields `normalized_node` and `normalized_interface`.

## Start here: InfluxDB (switch time and history)

```powershell
.\scripts\open-influxdb-windows.ps1
```

http://127.0.0.1:8086 — organization `eda`, user `admin`, password `eda-lab-influx`. The `_time` where `normalized_node` changes is the switch. The Kafka MAC history viewer below is an optional event-log UI, not a second source you need.

### Where to click

Sign-in lands on the InfluxDB home page. History is not on that page.

| You want | Go to |
|----------|--------|
| Run a query and see leaf, port, and time | Left nav **Data Explorer** |
| Confirm the bucket exists | Left nav **Load Data** → **Buckets** → `mac-mobility` |
| Paste the Flux query below | Data Explorer → **Script Editor** |

Buckets only lists storage. It does not show MAC rows.

### Data Explorer (query builder)

1. Set the time range at the top right to **Past 1h** (or a wider range if the spoof was earlier).
2. **From** → bucket `mac-mobility`.
3. **Filter** → measurement `namespace_clienttables_networks`.
4. **Filter** → tag `networks_mac` = `aa:c1:ab:9b:01:80` (the NCP MAC from `spoof-status`).
5. **Filter** → field `normalized_node`, and add field `normalized_interface`.
6. On the right, **Aggregate Function**: click **last**. Leave **mean** and the query fails.
7. **Submit**.
8. Top left, change **Graph** to **Table**.

**Graph** plus **mean** produces `unsupported input type for mean aggregate: string` and a blank panel. `normalized_node` is the string `leaf-4`, and `mean` only accepts numbers. **last** keeps that string. The table shows it. The graph does not.

### How to read the table

Each row is one field at one time. One attachment sample is two rows with the same `_time`:

| Column | Meaning |
|--------|---------|
| `_time` | When the exporter wrote the point |
| `_field` | `normalized_node` or `normalized_interface` |
| `_value` | `leaf-4` or `ethernet-1-5` |
| `networks_mac` | Endpoint MAC (tag) |
| `networks_ip` | `172.16.101.1` (tag) |
| `networks_bridgeDomain` | `bd-1` (tag) |

Same `_value` about every 60 seconds means the endpoint is still on that leaf. Those periodic points share the same seconds field (in this lab, `:32`). The switch is a point that does **not** fall on that grid.

This move did that. Periodic points were `leaf-4` at `19:01:32Z`, then:

| `_time` (UTC) | Local (UTC+1) | `normalized_node` | Why |
|---------------|---------------|-------------------|-----|
| `19:02:13.863Z` | 20:02:13 | `leaf-4` | On-change while NCP was still on leaf-4 |
| `19:02:14.083Z` | 20:02:14 | `leaf-1` | On-change switch, 0.2s later |
| `19:02:32.354Z` | 20:02:32 | `leaf-1` | Next 60s push, back on the `:32` grid |

The `20:02:14` row is the NCP on-change. The `:32` row is only the periodic confirmation. In Data Explorer, **last** plus an automatic window can hide the `:14` point inside the same minute as `:32`. Use **Script Editor** with no aggregate, visualization **Table**, to see both.

### Graph

**Table** and **Simple Table** are the only Data Explorer views that show the leaf name and the port. Graph, Gauge, Histogram, and the other chart types plot numbers, so `normalized_node` and `normalized_interface` do not appear on them.

A graph can still show the switch if the Script Editor turns the leaf name into a number first. The line is **4** for leaf-4 and **1** for leaf-1. It does not print those names or the interface. **Table** remains the view for the names and the exact switch time.

### Mosaic (real node names)

**Mosaic** is the chart for a node name that is not `leaf-1` or `leaf-4`. Each distinct `normalized_node` value gets its own color. Hover a tile and the tooltip shows that name. There is no click-through onto a detail page. **Table** is still where you read the port.

Script Editor, **Submit**, then set the visualization to **Mosaic**. Under **Customize**, set **Fill Column** to `_value` and **X Column** to `_time`.

```flux
from(bucket: "mac-mobility")
  |> range(start: v.timeRangeStart, stop: v.timeRangeStop)
  |> filter(fn: (r) => r._measurement == "namespace_clienttables_networks")
  |> filter(fn: (r) => r._field == "normalized_node")
  |> filter(fn: (r) => r.networks_mac == "aa:c1:ab:9b:01:80")
  |> aggregateWindow(every: v.windowPeriod, fn: last, createEmpty: false)
```

The time range is the picker at the top right. The tile color follows whatever string NCP wrote (`leaf-1`, or a real hostname). A **Graph** bar still needs a number, so it cannot label the bar with that hostname.

One mosaic is one MAC. With thousands of addresses, keep `networks_mac == "..."` in the query. That tag is the filter. Do not put every MAC on one chart.

The bucket still stores every MAC the Export pushes, about once a minute plus an extra point on each move. This lab bucket is 30 days on a 2Gi disk, which is enough for the spoof test and small for a full client table. Narrow the Export `fields` list to `normalized_node` and `normalized_interface` when you need to keep thousands of MACs.

A graph works after the leaf name is turned into a number. Script Editor, then set the visualization to **Graph** (no **mean**):

```flux
from(bucket: "mac-mobility")
  |> range(start: -1h)
  |> filter(fn: (r) => r._measurement == "namespace_clienttables_networks")
  |> filter(fn: (r) => r._field == "normalized_node")
  |> filter(fn: (r) => r.networks_mac == "aa:c1:ab:9b:01:80")
  |> map(fn: (r) => ({ r with _value:
      if r._value == "leaf-1" then 1
      else if r._value == "leaf-4" then 4
      else 0 }))
```

The step from 4 to 1 at 20:02:14 is the same switch. The table remains the place to read the port name.

`provider-networks_node` and `provider-networks_interface` repeat the same leaf and port. Use `normalized_node` and `normalized_interface`.

### Script Editor

In Data Explorer, open **Script Editor**, paste, and **Submit**. Then set the visualization to **Table**.

```flux
from(bucket: "mac-mobility")
  |> range(start: -1h)
  |> filter(fn: (r) => r._measurement == "namespace_clienttables_networks")
  |> filter(fn: (r) => r.networks_mac == "aa:c1:ab:9b:01:80")
  |> filter(fn: (r) => r._field == "normalized_node" or r._field == "normalized_interface")
  |> keep(columns: ["_time", "_field", "_value", "networks_mac", "networks_ip"])
```

Same query from WSL: `scripts/query-influx-ncp.sh`.

## Optional: MAC history viewer (Kafka)

```bash
./scripts/run-on-wsl.sh mac-history
# Windows: .\scripts\open-mac-history-windows.ps1 -Mac <NCP_MAC>
```

http://127.0.0.1:8765/ — custom lab web UI (not Redpanda Console). Reads **Redpanda** topic `ncp-client-networks` via `rpk` + NCP `edactl`. Default Kafka scan **100** (~few seconds). See [mac-history-viewer.md](mac-history-viewer.md).

**Windows port-forwards** (Grafana/Prom survive spoof):

```powershell
.\scripts\lab-port-forwards.ps1 watch-bg
```

## Views of the same endpoint

| View | What it is | Time dimension | Attachment (leaf + port) |
|------|------------|----------------|---------------------------|
| **EDA UI** → Discovered Networks Endpoints | NCP **current state** | Now only | Yes (in UI) |
| **InfluxDB** (`http://127.0.0.1:8086`) | Attachment points (tags + string fields) | Switch time and history | **Yes** — `normalized_node`, `normalized_interface`. This is the store for move time and history |
| **Prometheus** (`http://127.0.0.1:9090`) | Numeric samples (~30s) | MAC/IP identity only | **No** — `node`/`interface` labels do not land on 26.8.1. Not used for switch time |
| **MAC history viewer** | Kafka + NCP **for one MAC** | Scan window (configurable) | Yes — switchover table |
| **Kafka Console** | **Change events** (JSON rows) | Event log per topic | Yes — raw JSON, harder to read |
| **Grafana** (correlator) | `mac_attachment_state` timeline | While correlator runs | Yes — demo only; gaps if correlator restarts |

```text
Client traffic → SRL learns MAC → NCP Client Table (EDB)
                                      │
                                      ▼
                               InfluxDB Exporter
                               on change + every 60s
                                      │
                                      ▼
                               normalized_node history

Optional: Remote Write → Prometheus (MAC/IP)
Optional: Kafka onChange → raw JSON
EDA UI shows current state only
```

---

## Lab spoof script — what it does

**Script:** `scripts/lab-spoof-mac-move.sh` (via `./scripts/run-on-wsl.sh spoof`)

**Each run toggles** `MOVE_IP` between **client1/leaf-1** and **client4/leaf-4**. Run it again to move back — no manual `clab deploy` or `clients` reset between runs.

| Run | Direction |
|-----|-----------|
| 1st (or after `clients`) | leaf-1 → leaf-4 |
| 2nd | leaf-4 → leaf-1 |
| 3rd | leaf-1 → leaf-4 |
| … | alternates |

**Status:** `./scripts/run-on-wsl.sh spoof-status` — prints **NCP MAC** (use in Prom/Grafana queries)

| Step | Action | ~Duration |
|------|--------|-----------|
| 1 | Detect which client currently holds `MOVE_IP` (or state file) | — |
| 2 | Ensure `eth1` on both sides (`clab deploy` if veth missing) | — |
| 3 | Stabilize source leaf (short wait if already active) | 20–90s |
| 4 | Optionally clone source MAC onto target (`CLONE_MAC=1`) | — |
| 5 | **Stop source** — withdraw from old leaf | — |
| 6 | Configure **target** with `MOVE_IP` on `eth1.101` | — |
| 7 | Wait `WAIT_AGE` for on-change / periodic export | 90s |
| 8 | Keepalive pings from **active** client | 600s default |

**Total runtime:** ~3–13 minutes per toggle (depends on whether source already holds the IP).

**Keepalive only** (extend without moving): `KEEPALIVE_CLIENT=client4 ./scripts/run-on-wsl.sh keepalive`  
Background forever: `KEEPALIVE_BACKGROUND=1 ./scripts/run-on-wsl.sh keepalive`

**Env overrides:**

| Variable | Default | Meaning |
|----------|---------|---------|
| `MOVE_IP` | `172.16.101.1` | IP that moves |
| `SPOOF_DIRECTION` | `auto` | `auto` toggles; or `to-client1` / `to-client4` to force side |
| `CLONE_MAC` | `1` | Copy source eth1 MAC to target (true L2 move) |
| `WAIT_AGE` | `90` | Seconds after move for exports |
| `SHORT_WAIT` | `20` | Seconds when source already holds `MOVE_IP` |
| `KEEPALIVE_SECS` | `600` | Post-move pings from active client (`0` = skip) |
| `PING_INTERVAL` | `5` | Seconds between keepalive ping rounds |
| `CLAB_TOPO` | WSL clab yaml | Auto `clab deploy` when `eth1` is missing |

**What you should see after each toggle:**

| System | After odd runs (→ leaf-4) | After even runs (→ leaf-1) |
|--------|---------------------------|----------------------------|
| EDA Discovered Networks | `172.16.101.1` on **leaf-4** | Same IP/MAC on **leaf-1** |
| Kafka `ncp-client-networks` | `provider-networks.node: leaf-4` | New message with `leaf-1` |
| Prometheus `srl_mac_table` | FDB activity on **both** leaves (EVPN copies) — not attachment | Same caveat |
| Prometheus `ncp_client_networks` | MAC+IP+BD only (`node`/`interface` RW labels pending) | Same |
| Kafka `srl-mac-table` (`type=learnt`) | One learnt row on leaf-4 | One learnt row on leaf-1 |

---

## Prometheus — open and basics

```bash
./scripts/run-on-wsl.sh open    # background port-forward + starter queries
```

URL: **http://127.0.0.1:9090** (no login). If Execute shows **NetworkError**, re-run `open` — port-forward is not running.

### Table vs Graph

| Tab | Use for |
|-----|---------|
| **Table** | “What series exist **right now**?” (instant query) |
| **Graph** | “How did a value/series change **over time**?” — set range (e.g. Last 3 hours) |

Remote Write pushes a sample every **30s** (`mode: periodic`). Each sample is one point on the graph.

### Pick one MAC and see its history

Get the live value: `./scripts/run-on-wsl.sh spoof-status` → **NCP MAC**. Examples below use `<NCP_MAC>`.

**Attachment history (leaf + port):** InfluxDB — [Start here: InfluxDB](#start-here-influxdb-switch-time-and-history). Kafka topic `ncp-client-networks` is the optional raw JSON. CLI: `./scripts/run-on-wsl.sh kafka-verify attachment`.

**Grafana (Windows):** `scripts/open-grafana-windows.ps1` — panels document NCP vs SRL roles; Kafka panel for attachment.

**Prometheus — NCP endpoint (MAC+IP+BD):**

```promql
{__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>"}
```

When `labels.dynamic` works on eda-prw:

```promql
{__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>", node="leaf-1", interface="ethernet-1-5"}
```

**Prometheus — SRL FDB activity (NOT attachment — includes EVPN copies on remote leaves):**

```promql
max by (node_name) (
  changes({__name__="srl_mac_table", mac_address=~"(?i)<NCP_MAC>", network_instance_name="bd-1"}[10m])
)
```

Do **not** interpret multiple `node_name` lines as “MAC on multiple leaves” — that is EVPN FDB replication.

**Optional correlator only** (`ENABLE_CORRELATOR=1`):

```promql
mac_on_leaf{mac=~"(?i)<NCP_MAC>"}
```

**If Table/instant is empty but history exists:**

```promql
last_over_time(ncp_client_networks{networks_mac=~"(?i)<NCP_MAC>"}[6h])
```

### How long on a specific leaf **port**

| Source | How |
|--------|-----|
| **Kafka** `ncp-client-networks` | Each event has `provider-networks.node` + `provider-networks.interface` — diff messages by timestamp |
| **EDA Queries / edactl** | `.namespace.clienttables.networks` — top-level `node`, `interface` |
| **Prometheus** (when RW dynamic labels work) | `ncp_client_networks{..., node="leaf-4", interface="ethernet-1-5"}` |
| **Correlator** (optional) | `mac_on_leaf` via Pushgateway |
| **EDA UI** | Current attachment only |

**Do not use** unfiltered `srl_mac_table{node_name="leaf-4"}` for attachment — remote leaves hold EVPN copies of the same MAC.

---

## Prometheus — every query explained

Data enters TSDB via **Remote Write** (`eda-prw`) and **Pushgateway** (correlator).

### Subscribed (Remote Write CRs in fabric NS)

| Export CR | EDB path | Mode | Prometheus metric | When samples are written |
|-----------|----------|------|-------------------|---------------------------|
| `ncp-client-networks` | `.namespace.clienttables.networks` | `periodic` 30s | `ncp_client_networks` | Every 30s while row exists |
| `srl-mac-table` | `.namespace.node.srl...mac-table.mac` | `periodic-on-change` 30s | `srl_mac_table` | On FDB change + every 30s refresh |

**Not an event stream** — Prometheus stores **samples**, not “MAC moved” events (except correlator below).

### Query reference

| PromQL | What it answers |
|--------|-----------------|
| `{__name__="ncp_client_networks"}` | All NCP client rows currently sampled (MAC, IP, BD, router labels) |
| `{__name__="ncp_client_networks", networks_mac=~"(?i)aa:c1:ab:.*"}` | Filter one MAC (case-insensitive) |
| `{__name__="ncp_client_networks", networks_ip="172.16.101.1"}` | Filter by service IP |
| `{__name__="ncp_client_networks", node="leaf-1"}` | Attachment leaf (**when dynamic RW labels land**) |
| `{__name__="srl_mac_table"}` | All SRL MAC FDB rows (learnt + EVPN — **not attachment**) |
| `max by (node_name) (changes(srl_mac_table{...}[10m]))` | Coarse per-leaf FDB churn |
| `last_over_time(ncp_client_networks[6h])` | Last known NCP sample per series in 6h (when instant is empty) |
| `mac_on_leaf` | Optional correlator — one active leaf per MAC (Pushgateway) |
| `count(count by (networks_mac) ({__name__="ncp_client_networks"}[6h]))` | How many distinct MAC series had samples in 6h |

### Label cheat sheet

**`ncp_client_networks`**

| Label | Example | Notes |
|-------|---------|-------|
| `networks_mac` | `<NCP_MAC>` | Endpoint MAC |
| `node` | `leaf-1` | Attachment leaf (**dynamic RW — pending on 26.8.1**) |
| `interface` | `ethernet-1-5` | Attachment port (**dynamic RW — pending**) |
| `networks_ip` | `172.16.101.1` | Service IP |
| `networks_bridgeDomain` | `bd-1` | BD |
| `networks_router` | `router-1` | L3 router |
| `source` | `ncp` | Static export label |

**`srl_mac_table`**

| Label | Example | Notes |
|-------|---------|-------|
| `mac_address` | `AA:C1:AB:9B:01:80` | SRL format (uppercase) |
| `node_name` | `leaf-4` | Switch that exported this FDB row (**not attachment** — EVPN copies) |
| `network_instance_name` | `bd-1` | Bridge domain |
| `source` | `srl-mac-table` | Static export label |

---

## Kafka — subscribed topics and events

**CR:** `ClusterProducer/eda-oss-streams` (`eda-system`) → broker `kafka.eda-telemetry:9092`

**Console:** https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/

| Topic | EDB path | Published when |
|-------|----------|----------------|
| `ncp-client-networks` | `.namespace.clienttables.networks` | **Any** Client Table row change (add/update/delete) in fabric NS |
| `srl-mac-table` | SRL MAC FDB path | **Any** MAC table row change in fabric NS |
| `alarms` | `.namespace.alarms.v1.alarm` | Alarm raised/cleared/updated |
| `deviations` | deviation CR path | Drift detected/resolved |

**MAC mobility raw JSON (optional):** topic **`ncp-client-networks`**. Switch time and the leaf name are in InfluxDB.

### NCP message fields (what to read)

```json
"keys": {
  "networks_mac": "<NCP_MAC>",
  "networks_ip": "172.16.101.1",
  "networks_bridgeDomain": "bd-1"
},
"fields": {
  "provider-networks": {
    "node": "leaf-4",
    "interface": "ethernet-1/5",
    "vlan": "101"
  },
  "normalized": { "node": "leaf-4", "interface": "ethernet-1/5", ... }
}
```

| Field | Meaning |
|-------|---------|
| `keys.networks_mac` / `networks_ip` | Endpoint identity |
| `fields.provider-networks.node` | **Attachment leaf** |
| `fields.provider-networks.interface` | **Attachment port** (e.g. `ethernet-1/5`) |
| `fields.normalized.*` | NCP-normalized attachment (same story) |

**Move detection:** in Console, consume `ncp-client-networks` — compare **consecutive messages** for the same MAC; when `provider-networks.node` changes `leaf-1` → `leaf-4`, that timestamp is the move event.

### SRL Kafka message

Topic `srl-mac-table` — full row including `type` (`learnt`, `evpn`, …), `destination` (e.g. `ethernet-1/5.101`). Filter `type == learnt` in your head or consumer (do not use EQL `where type = learnt` in export CRs — empty on 26.8.1).

### CLI verify

```bash
./scripts/run-on-wsl.sh kafka-verify ncp-client-networks
./scripts/run-on-wsl.sh kafka-verify srl-mac-table
```

---

## Reading each UI after one spoof

### EDA UI (`https://127.0.0.1:9443`)

**Discovered Networks Endpoints** — one row: `172.16.101.1`, MAC, BD. Shows **current** attachment (leaf-4 after spoof). No timeline.

### Prometheus Graph (optional FDB activity)

1. `./scripts/run-on-wsl.sh open`
2. Graph, range **Last 3h**
3. Query: `max by (node_name) (changes({__name__="srl_mac_table", mac_address=~"(?i)<NCP_MAC>", network_instance_name="bd-1"}[10m]))`
4. **Interpret:** bars = FDB churn per leaf. Attachment history is the InfluxDB mosaic, not this graph.

### Kafka Console

1. Topics → `ncp-client-networks` → Messages (newest first or live consume)
2. Find messages for your MAC
3. **Interpret:** older message `node: leaf-1`, newer `node: leaf-4` — discrete move events with timestamps

---

## What we are *not* capturing

| Gap | Workaround |
|-----|------------|
| NCP RW `node`/`interface` labels pending on 26.8.1 | InfluxDB `normalized_node` / `normalized_interface` |
| SRL RW has no `type` label (EVPN ghosts) | Kafka `srl-mac-table`, filter `type == learnt` |
| Prometheus is not an event log | InfluxDB on-change point (timestamp off the 60s grid) |
| Multiple `node_name` in `srl_mac_table` | Normal EVPN — **not** multiple attachments |

---

## Quick commands

```bash
./scripts/run-on-wsl.sh spoof          # one-time move (~3 min)
./scripts/run-on-wsl.sh open           # Prometheus UI
./scripts/run-on-wsl.sh verify         # CLI series check
./scripts/run-on-wsl.sh kafka-verify attachment
./scripts/run-on-wsl.sh spoof-status
```

## See also

- [TEST-RUNBOOK.md](TEST-RUNBOOK.md) — **numbered test steps** (script order)
- [LAB-STATUS.md](LAB-STATUS.md) — completion checklist
- [attachment-alignment.md](attachment-alignment.md) — NCP vs SRL EVPN
- [prometheus-tsdb.md](prometheus-tsdb.md) — port-forward, troubleshooting
- [kafka-exports.md](kafka-exports.md) — ClusterProducer detail
- [remote-write-exports.md](remote-write-exports.md) — Export CR fields
- [architecture.md](architecture.md) — design and correlator
