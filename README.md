# eda-mac-mobility

Private repo: https://github.com/dtrichards01/eda-mac-mobility

Track **MAC + IP endpoint attachment** from the Nokia EDA NCP Client Table. **InfluxDB is the answer.** One native Export writes that table on each change and again every 60 seconds. Prometheus Remote Write and Kafka stay running so you can demo those paths and show why the history is this Export.

**InfluxDB UI:** [docs/influxdb-install.md](docs/influxdb-install.md) · open with `.\scripts\open-influxdb-windows.ps1` → http://127.0.0.1:8086  
**How to read Table and Mosaic:** [docs/ui-interpretation-guide.md](docs/ui-interpretation-guide.md)  
**Why InfluxDB, not Prometheus or Kafka, for the switch:** [docs/ncp-kafka-vs-remote-write.md](docs/ncp-kafka-vs-remote-write.md)  
**Test runbook:** [docs/TEST-RUNBOOK.md](docs/TEST-RUNBOOK.md)  
**Lab status:** [docs/LAB-STATUS.md](docs/LAB-STATUS.md)

Designed for **EDA 26.8.x** lab **WSL #3** (`kind-eda-demo-wsl2`, fabric NS `clab-3-tier-leaf-spine-dcgw`). Portable to Talos/production with env overrides.

## Problem

- NCP **Discovered Networks Endpoints** is **current state only**.
- **One Export** (`influxdb.eda.nokia.com`, `mode: both`) pushes `.clienttables.networks` on change and every 60s. Leaf and port are string fields. That is the switch time and the history.

## Architecture

```text
┌─────────────────┐     gNMI/state      ┌──────────────────┐
│ SRL / SROS      │ ──────────────────► │ NCP operator     │
│ (MAC/ARP/ND)    │                     │ Client Table     │
└────────┬────────┘                     └────────┬─────────┘
         │                                       │
         ▼                                       ▼
┌────────────────────────────────────────────────────────────┐
│ EDA state DB (EDB)  .namespace.clienttables.networks       │
└──────────────────────────┬─────────────────────────────────┘
                           │ InfluxDB Exporter
                           │ on change + every 60s
                           ▼
                  ┌─────────────────┐
                  │ InfluxDB        │
                  │ mac-mobility    │
                  │ normalized_node │
                  └─────────────────┘
```

**Move detection:** the InfluxDB point whose time is off the 60-second grid. Table and Mosaic show the node name. Filter one MAC in the query.

Prometheus (`eda-prw`) and Kafka (`eda-kx` / Redpanda) stay up beside this. They are the comparison: Remote Write samples have no leaf or port, and Kafka is the raw JSON. Leave them running for that demo.

## Prerequisites

| Item | WSL lab |
|------|---------|
| EDA | 26.8.1, context `kind-eda-demo-wsl2` |
| Store apps | `influxdb.eda.nokia.com` is the history. `remotewrite.eda.nokia.com` and `kafka.eda.nokia.com` stay installed for the comparison demo |
| NCP | `NetworksClientProviderInstance` `eda-system/ncp-clab-3-tier` → fabric NS |
| Proxy ARP/ND | On BDs / IRBs (vnet-1…5) |
| Clients | VLAN 101 IPs on `client1` / `client4` (see `scripts/lab-configure-clients.sh`) |

## Prometheus TSDB access (lab)

The in-cluster Prometheus has **no authentication** in this lab setup.

```bash
./scripts/open-prometheus.sh
# or: kubectl -n eda-monitoring port-forward svc/prometheus 9090:9090
```

Open **http://127.0.0.1:9090** — no username or password. The script prints starter PromQL and keeps the port-forward running until Ctrl+C.

| What | Value |
|------|--------|
| URL (after port-forward) | `http://127.0.0.1:9090` |
| Remote-write endpoint (in-cluster) | `http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write` |
| Retention | 30 days (`manifests/prometheus/deployment.yaml`) |
| Auth | None (lab only) |

**EDA UI** (separate system): `https://127.0.0.1:9443` — Keycloak default is often `admin` / `admin`. That is **not** Prometheus.

**Validate exports landed:**

```promql
{__name__="ncp_client_networks"}
{__name__="srl_mac_table"}
```

**Live MAC:** `./scripts/run-on-wsl.sh spoof-status` → **NCP MAC** line (use in Prom/Grafana).

**NCP endpoint** (substitute `<NCP_MAC>` from spoof-status):

```promql
{__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>"}
```

**Attachment (leaf + port):** Kafka `ncp-client-networks` — `./scripts/run-on-wsl.sh kafka-verify attachment`

Use the **Graph** tab with a time range, or **Status → TSDB Status** to inspect label cardinality.

See **[docs/ui-interpretation-guide.md](docs/ui-interpretation-guide.md)** for Prometheus Graph, Kafka Console, spoof script behavior, and every query explained. [docs/prometheus-tsdb.md](docs/prometheus-tsdb.md) for port-forward troubleshooting.

## Remote Write CRs

Export rules are **Kubernetes CRs** in the fabric namespace — not an NCP policy screen in the EDA UI.

```bash
kubectl -n clab-3-tier-leaf-spine-dcgw get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com
kubectl -n eda-system get clusterproducer eda-oss-streams
```

References: [docs/remote-write-exports.md](docs/remote-write-exports.md), [docs/kafka-exports.md](docs/kafka-exports.md).

| CR | Output | EDB path |
|----|--------|----------|
| `export/ncp-client-networks` | Prometheus `ncp_client_networks` | `.namespace.clienttables.networks` |
| `export/srl-mac-table` | Prometheus `srl_mac_table` | `.namespace.node.srl...mac-table.mac` |
| `destination/prometheus` | write URL | `prometheus.eda-monitoring:9090/api/v1/write` |
| `clusterproducer/eda-oss-streams` | Kafka topics | NCP + SRL MAC + alarms + deviations |

## Quick start (WSL)

```bash
cd ~/Projects/eda-mac-mobility   # or /mnt/c/Users/darrenri/Projects/eda-mac-mobility

export FABRIC_NS=clab-3-tier-leaf-spine-dcgw
export KUBECTL_CONTEXT=kind-eda-demo-wsl2

# 1) Restore client L3 on VLAN 101 (needed for NCP MAC+IP)
./scripts/lab-configure-clients.sh

# 2) Discover Client Table EQL path (patch export YAML if needed)
./scripts/discover-client-table-path.sh

# 3) Deploy Prometheus + Grafana + native EDA Remote Write + Kafka producer
./scripts/setup.sh
./scripts/kafka-setup.sh   # broker + Console (first time only)

# 4) Toggle MAC move (leaf-1 ↔ leaf-4); run again to move back (~13 min/run)
./scripts/run-on-wsl.sh spoof
./scripts/run-on-wsl.sh spoof-status   # NCP leaf + MAC for Prom/Grafana

# 5) Verify + UIs
./scripts/run-on-wsl.sh kafka-verify attachment
./scripts/run-on-wsl.sh mac-history          # best MAC history UI :8765
# Windows: .\scripts\lab-port-forwards.ps1 watch-bg
#          .\scripts\open-grafana-windows.ps1
# Prometheus: http://127.0.0.1:9090
# Kafka Console: https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/
```

## Project layout

| Path | Purpose |
|------|---------|
| `manifests/influxdb/` | InfluxDB OSS 2.7 |
| `manifests/influx-export/` | EDA Server, Export, token, AppInstaller |
| `manifests/prometheus/` | In-cluster Prometheus with remote-write receiver |
| `scripts/setup-influx.sh` | Install database, app, Server, then Export |
| `manifests/eda/` | `Destination` + `Export` + `ClusterProducer` CRs |
| `manifests/kafka/` | Redpanda broker + Console + HttpProxy |
| `scripts/setup.sh` | Prometheus + Grafana + correlator (on by default) + native RW + Kafka |
| `scripts/mac-history-server.py` | **MAC history viewer** — search MAC, Kafka switchover table |
| `scripts/lab-port-forwards.ps1` | Windows port-forward manager (InfluxDB, Grafana, Prom) |
| `scripts/lab-keepalive-pings.sh` | Extra pings after spoof (`run-on-wsl.sh keepalive`) |
| `scripts/apply-edb-streams.sh` | Re-apply Remote Write + ClusterProducer only |
| `scripts/kafka-setup.sh` | Broker + Console + HttpProxy |
| `scripts/kafka-verify.sh` | Topic list + sample message |
| `scripts/discover-client-table-path.sh` | Find live Client Table EQL path |
| `scripts/lab-configure-clients.sh` | VLAN 101 IPs + ping (NCP feed) |
| `scripts/lab-client-lib.sh` | Shared client preflight, state, eth1 recovery |
| `scripts/lab-spoof-mac-move.sh` | Toggle MAC/IP move (leaf-1 ↔ leaf-4) |
| `scripts/verify-prometheus.sh` | Check series + label churn |
| `scripts/open-prometheus.sh` | Port-forward UI + starter PromQL |
| `scripts/open-influxdb-windows.ps1` | InfluxDB UI on http://127.0.0.1:8086 (Windows port-forward) |
| `scripts/open-influxdb.sh` | InfluxDB UI port-forward from WSL (`run-on-wsl.sh influx`) |
| `docs/remote-write-exports.md` | Export/Destination CR field reference (v1 API) |
| `docs/kafka-exports.md` | ClusterProducer topics, MAC-move diff pattern |
| `docs/TEST-RUNBOOK.md` | **Numbered test steps** — each script, order, pass criteria |
| `docs/LAB-STATUS.md` | Completion checklist + 26.8.1 gaps |
| `docs/attachment-alignment.md` | NCP vs SRL EVPN — what to trust for attachment |
| `docs/ui-interpretation-guide.md` | **Read this** — InfluxDB Table and Mosaic, then optional Prom/Kafka |
| `docs/ncp-kafka-vs-remote-write.md` | Why switch time and history are InfluxDB only |
| `docs/prometheus-tsdb.md` | Port-forward, PromQL, TSDB troubleshooting |
| `docs/influxdb-install.md` | InfluxDB OSS 2.7 + EDA exporter install steps |
| `docs/architecture.md` | InfluxDB path, optional Prom and Kafka |
| `docs/wsl-lab.md` | WSL #3 topology, UI vs kubectl, troubleshooting |
| `docs/mac-history-viewer.md` | Optional Kafka MAC search UI (:8765) |
| `.cursor/skills/eda-mac-mobility/SKILL.md` | Agent skill (sync to `~/.cursor/skills/`) |
| `manifests/grafana/` | Grafana + provisioned **EDA MAC Mobility** dashboard |
| `grafana/dashboard-mac-mobility.json` | Dashboard source (synced to manifests) |

## PromQL (optional MAC/IP samples)

Get `<NCP_MAC>` from `./scripts/run-on-wsl.sh spoof-status`. Scripts `open-prometheus.sh` / `verify-prometheus.sh` resolve it automatically (`SAMPLE_MAC=auto`).

**Latest NCP samples for the endpoint:**

```promql
last_over_time({__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>"}[24h])
```

**SRL FDB activity (coarse — includes EVPN copies, not attachment):**

```promql
max by (node_name) (changes({__name__="srl_mac_table", mac_address=~"(?i)<NCP_MAC>", network_instance_name="bd-1"}[10m]))
```

Use **Graph** after `./scripts/run-on-wsl.sh spoof` for FDB churn; use **Kafka** for authoritative move events.

See `docs/architecture.md` for dual-homed caveats and explicit `mac_move` event correlator options.

## Related

- Parent lab recovery: `eda-branch-lab/scripts/_wsl_clab_recover_now.sh`
- NCP docs: https://docs.eda.dev/26.8/apps/services.eda.nokia.com/resources/networksclientproviderinstance/
- Remote Write: https://docs.eda.dev/26.8/apps/remote-write/
