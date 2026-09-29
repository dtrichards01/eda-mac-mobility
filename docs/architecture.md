# Architecture — MAC mobility via InfluxDB

**Switch time and attachment history:** InfluxDB measurement `namespace_clienttables_networks`. One native EDA Export, `mode: both`, on `.clienttables.networks`: on change and every 60s. Tags `networks_mac` and `networks_ip`. Fields `normalized_node` and `normalized_interface`. One mosaic or table per MAC. Prometheus Remote Write and Kafka stay running so you can demo those paths next to this one.

## Data sources

### Primary: NCP Client Table `networks`

`NetworksClientProviderInstance` correlates node MAC/ARP/ND with services topology:

| Field | Use in TSDB |
|-------|-------------|
| MAC + IP | Stable endpoint keys |
| BridgeDomain / Router | Service binding |
| Node + interface | **Attachment** (changes on move) |
| Provider / confidence | Metadata labels |

Requires **both** MAC and IP (proxy ARP/ND on BD/IRB). MAC-only rows are dropped.

EQL path is **not** documented in Nokia public docs — discover with `scripts/discover-client-table-path.sh`. On WSL #3 the live path is **`.namespace.clienttables.networks`** (plural `clienttables`). Autocomplete in Queries UI: `.namespace.client…`

Exported Prometheus labels use EDB field prefixes, e.g. `networks_mac`, `networks_ip`, `networks_bridgeDomain` (not bare `mac` / `ip`).

### Supplement: SRL MAC table (per-switch FDB — not attachment)

```text
.namespace.node.srl.network-instance.bridge-table.mac-table.mac
```

Each leaf exports **its full FDB**: one `type=learnt` row where the client is plugged, plus **`type=evpn` copies on every other leaf** in the service (N leaves → 1 learnt + N−1 EVPN). Unfiltered `srl_mac_table` in Prometheus therefore shows **multiple `node_name` series for one endpoint** — that is EVPN, not multiple attachments.

| Question | Source |
|----------|--------|
| Which leaf + port is the client on, and when did it move? | **InfluxDB** `normalized_node` / `normalized_interface` |
| Local learn on this switch only? | **SRL Kafka** `srl-mac-table`, filter `type == learnt` |
| Raw FDB on all switches? | SRL path (all types) — audit only |

See [attachment-alignment.md](attachment-alignment.md).

## InfluxDB → switch time and history

Native app `influxdb.eda.nokia.com` v7.0.0. It does not install the database. Lab database is InfluxDB OSS 2.7 in `eda-monitoring`.

| Piece | Value |
|-------|--------|
| Export | `ncp-client-networks`, path `.clienttables.networks`, `mode: both`, period `60s` |
| Server | `influx` — apply and wait for `status.connected` before the Export |
| Measurement | `namespace_clienttables_networks` |
| Tags | `networks_mac`, `networks_ip`, `networks_bridgeDomain` |
| Fields | `normalized_node`, `normalized_interface` (also `provider-networks_node` / `provider-networks_interface`) |

On-change writes the switch. The next points on the 60s grid repeat the current leaf. Table and Simple Table show the names. Mosaic colors each distinct node name; the tooltip shows the hostname. Filter one MAC with `networks_mac`. The bucket still stores every MAC the Export pushes.

Install and UI: [influxdb-install.md](influxdb-install.md), [ui-interpretation-guide.md](ui-interpretation-guide.md).

## Remote Write → Prometheus (optional)

| Export | `mode` | Why |
|--------|--------|-----|
| NCP | `periodic` 30s | Keeps instant/Table queries fresh |
| SRL MAC | `periodic-on-change` 30s | Push on FDB change + periodic refresh |

**CR requirements (26.8.x WSL lab):**

- `apiVersion: remotewrite.eda.nokia.com/v1` (not `v1alpha1`)
- `Export` + `Destination` in **fabric namespace** (`clab-3-tier-leaf-spine-dcgw`) — operator scopes EDB to CR namespace
- `destinations: [prometheus]` — string names, not `{name: prometheus}`
- `metricName.replacement` instead of deprecated `prefix`

Full field reference: [remote-write-exports.md](remote-write-exports.md).

Prometheus receives **samples**, not discrete events. Each attachment state is a metric (value `1`) with labels. When attachment labels change, you get a **new label set** (old series goes stale).

**SRL export caveat:** do not list string MAC-table columns in Remote Write `fields` — use Kafka for `type` and `destination`.

## Kafka → on-change events (optional)

| Topic | Primary use |
|-------|-------------|
| `ncp-client-networks` | Optional full JSON (`provider-networks.node` / `interface`). History and switch time are InfluxDB |
| `srl-mac-table` | Full FDB row; filter `type == learnt` in consumer |
| `alarms`, `deviations` | Ops correlation (same `ClusterProducer`) |

Operator: `eda-kx`. CR: `ClusterProducer/eda-oss-streams` in `eda-system`. Broker: Redpanda in `eda-telemetry`.

Full reference: [kafka-exports.md](kafka-exports.md). Console: https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/

**Switch time:** the InfluxDB point whose `_time` is off the 60s grid. Proven 2026-09-28: `leaf-4` at `19:02:13.863Z`, `leaf-1` at `19:02:14.083Z`, next periodic sample `19:02:32Z`.

### Lab helpers (not native EDA)

| Component | Role | Default |
|-----------|------|---------|
| `mac-move-correlator` | Polls NCP EDB; pushes `mac_attachment_state` (1=leaf-1, 2=leaf-4) to Pushgateway for Grafana | **On** (`ENABLE_CORRELATOR=0` to disable) |
| MAC history viewer | Custom web UI (`mac-history-server.py`) — **not** Redpanda Console; consumes `ncp-client-networks` via `rpk exec` + NCP `edactl` | `./scripts/run-on-wsl.sh mac-history` (:8765, scan default **100**) |
| `lab-port-forwards.ps1` | Windows kubectl port-forward watchdog (Grafana, Prom, InfluxDB) | Manual `watch-bg` |

**Native history:** InfluxDB Exporter `mode: both`. Prometheus and Kafka are optional.

**Prometheus `srl_mac_table`:** per-leaf FDB presence (includes EVPN copies) — **not** attachment.

### Customer integration

Customers query **InfluxDB** for switch time and where the MAC sat. Kafka is only for a system that wants the raw JSON. See [customer-integration.md](customer-integration.md).

## MAC move in the lab

WSL topology: `client1` → `leaf-1`, `client4` → `leaf-4`, subnet `172.16.101.0/24` (VLAN 101).

`scripts/lab-spoof-mac-move.sh` — **toggle** leaf-1 ↔ leaf-4 each run (`./scripts/run-on-wsl.sh spoof`):

1. Detect active client (VLAN IP probe + `.lab/spoof-state.env`)
2. Auto-recover missing `eth1` via `clab deploy` if needed
3. Stabilize source leaf, clone MAC (`CLONE_MAC=1`), stop source
4. Configure peer with **same IP** → NCP row moves to other leaf
5. **Keepalive pings** from active client (`KEEPALIVE_SECS`, default 600s)
6. InfluxDB on-change point (`normalized_node` flips). Optional Kafka JSON and Prometheus samples

Status: `./scripts/run-on-wsl.sh spoof-status` (NCP leaf + MAC). Extra pings: `./scripts/run-on-wsl.sh keepalive`

See [ui-interpretation-guide.md](ui-interpretation-guide.md) for InfluxDB Table and Mosaic.

**EVPN copies:** multiple `srl_mac_table` series (one per leaf) are normal in an N-leaf service — only **one** NCP row with `provider-networks.node` is the real attachment.

## Caveats

| Topic | Note |
|-------|------|
| EVPN anycast IRB | Attachment can shift without clean single-row delete |
| Bridge MAC age (~300s) vs ARP (~14400s) | Stale rows possible |
| NCP after Kind restart | May need `lab-configure-clients.sh` + ping to repopulate |
| ClientTable CR location | `eda-system`; NCP monitors fabric NS |
| Remote Write app | `remotewrite.eda.nokia.com` installed; operator pod `eda-prw` in `eda-system` |
| Export CR location | Fabric NS — **not** `default`, **not** `prom.eda.nokia.com` exports in `eda-system` |
| Clients after MAC spoof | Spoof auto-runs `clab deploy` if `eth1` missing; manual reset: `lab-configure-clients.sh` |

## RBAC

Remote Write reads EDB paths configured in `Export`. Ensure the remotewrite operator service account can read fabric namespace state (default in lab admin context).
