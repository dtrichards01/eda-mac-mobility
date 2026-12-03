---
name: eda-mac-mobility
description: >-
  NCP Client Table MAC-move switch time and attachment history in InfluxDB.
  One native influxdb.eda.nokia.com Export, mode both: on-change plus the same
  table every 60s. Mosaic is one MAC; filter is the networks_mac tag. Prometheus
  Remote Write and Kafka stay running in the lab so you can demo those paths
  and show why the history is InfluxDB. WSL #3 lab clab-3-tier-leaf-spine-dcgw.
  Use for influxdb, normalized_node, normalized_interface, mac-mobility bucket,
  ncp_client_networks, eda-prw, eda-kx, spoof-status, clienttables.networks.
  Not branch vcluster (eda-branch) or DCI (eda-dci).
---

# EDA MAC mobility → InfluxDB (switch time and history)

Umbrella: **eda**. WSL CLAB recovery: **eda-branch** + `eda-clab-sros-recovery`.

**Lab status:** `docs/LAB-STATUS.md` — InfluxDB is the history (live 2026-09-28). Prometheus Remote Write and Kafka stay up for the comparison demo.

## Repo

| Path | Windows |
|------|---------|
| `~/Projects/eda-mac-mobility` | `C:\Users\darrenri\Projects\eda-mac-mobility` |

Stub redirect in `eda-branch-lab/manifests/ncp-prometheus/README.md`.

## WSL #3 lab

| Item | Value |
|------|-------|
| Context | `kind-eda-demo-wsl2` |
| Fabric NS | `clab-3-tier-leaf-spine-dcgw` |
| NCP | `eda-system/ncp-clab-3-tier` |
| Remote Write operator | `eda-system/deploy/eda-prw` |
| Kafka exporter operator | `eda-system/deploy/eda-kx` |
| Kafka broker | `eda-telemetry` — Redpanda `kafka:9092` |
| Prometheus + Grafana | `eda-monitoring` |
| **InfluxDB OSS 2.7** | `eda-monitoring` svc `influxdb:8086` — UI http://127.0.0.1:8086 org `eda` user `admin` / `eda-lab-influx` bucket `mac-mobility` |
| InfluxDB Exporter | `eda-system/deploy/eda-influxdb-exporter` (`influxdb.eda.nokia.com` v7.0.0) |
| Kafka Console | https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/ |
| **MAC history UI** | Optional Kafka viewer http://127.0.0.1:8765/. History is InfluxDB Table or Mosaic |
| Clients | `client1`→leaf-1, `client4`→leaf-4, VLAN **101** on **`eth1.101`** |
| Service IP | `MOVE_IP` = `172.16.101.1` (toggles between leaves) |
| **Endpoint MAC** | `./scripts/run-on-wsl.sh spoof-status` → **NCP MAC** (filter `networks_mac` in InfluxDB) |

## Golden rules (attachment alignment)

1. **History is one Export.** InfluxDB on `.clienttables.networks`, `mode: both`: write on each NCP change, and write the same table every 60s. Fields `normalized_node` / `normalized_interface`. Tag filter `networks_mac`.
2. **Endpoint MAC for queries** → **`spoof-status` NCP MAC** — not client factory MACs; `CLONE_MAC=1` preserves MAC across toggles.
3. **SRL `srl_mac_table` in Prom** → full FDB per leaf incl. **EVPN copies** — **not** attachment.
4. **SRL learnt only** → Kafka `srl-mac-table`, filter `fields.type == learnt` in consumer.
5. **Export CR namespace = fabric NS** — `clab-3-tier-leaf-spine-dcgw`.
6. **NCP RW** — `mode: periodic` 30s; **no `fields:`** block. `labels.dynamic` for `node`/`interface` — may not land in Prom on 26.8.1.
7. **No `type = learnt` in EQL `where`** — empty on 26.8.1.
8. **Correlator on by default** — `ENABLE_CORRELATOR=0` for native-only; pushes `mac_attachment_state` (Grafana timeline).
9. **Spoof toggles both ways** — `./scripts/run-on-wsl.sh spoof` alternates leaf-1 ↔ leaf-4.
10. **Port-forwards** — `scripts/lab-port-forwards.ps1 watch-bg` (Windows); spoof ends with `pf-ensure`.
11. **MAC history viewer** — lab app on Redpanda data; not a Redpanda extension. `EDA_MAC_MOBILITY_ROOT` must point at source repo when run via `/tmp` copy.
12. **Keep Prometheus and Kafka running.** They are the comparison demo: Remote Write does not carry leaf/port, Kafka is raw JSON you have to diff. Do not stop them. The history you show as the answer is still the InfluxDB Export.
13. **Several Kafka broker addresses = bootstrap list, not fan-out.** Validated 2026-11-20 with a real 3-broker Redpanda cluster (`./scripts/run-on-wsl.sh kafka-3broker`): each record goes once to the partition leader and follows leadership moves; copies on other brokers come from replication. `Broker connection failed` exporter log lines for non-leader brokers are log-only, no alarm. Results: `docs/kafka-multi-broker-test.md`. Mixing independent clusters in one list (`./scripts/run-on-wsl.sh kafka-mixed`): each event goes to ONE cluster, chosen at random per producer start; use one producer per cluster.
14. **Remote Write raw API key (`Authorization: sk_live_...`, no scheme)** → `writeOptions.headers: [{name: Authorization, value: ...}]`. `authorization` sends `<type> <credentials>` (`APIKey x`, default `Bearer x`); empty type sends nothing. Validated 2026-11-20 with `./scripts/run-on-wsl.sh rw-auth`; `docs/remote-write-auth-test.md`.

See `docs/attachment-alignment.md`, `docs/customer-integration.md`, `docs/mac-history-viewer.md`.

## Quick commands

```bash
cd /mnt/c/Users/darrenri/Projects/eda-mac-mobility
export FABRIC_NS=clab-3-tier-leaf-spine-dcgw

./scripts/run-on-wsl.sh spoof-status       # NCP leaf + MAC — run first
./scripts/run-on-wsl.sh mac-history        # MAC search + Kafka switchover UI :8765
./scripts/run-on-wsl.sh kafka-verify attachment
./scripts/run-on-wsl.sh spoof              # toggle leaf-1 ↔ leaf-4
./scripts/open-prometheus.sh
scripts/open-grafana-windows.ps1           # paste NCP MAC into dashboard variable
./scripts/run-on-wsl.sh influx            # InfluxDB UI :8086 (or open-influxdb-windows.ps1)
```

**Windows port-forwards (Grafana + Prom + InfluxDB):**

```powershell
.\scripts\lab-port-forwards.ps1 watch-bg
.\scripts\lab-port-forwards.ps1 status
```

## Metrics and topics

| Sink | Name | Use |
|------|------|-----|
| **InfluxDB** | `namespace_clienttables_networks` | **Switch time and attachment history.** Tags `networks_mac` / `networks_ip`. Fields `normalized_node` / `normalized_interface`. `mode: both` (on-change + 60s). One mosaic per MAC |
| Prometheus | `ncp_client_networks` | Optional MAC/IP/BD samples. Leaf/port labels do not land on 26.8.1 |
| Prometheus | `srl_mac_table` | SRL FDB activity only (EVPN copies) |
| Kafka | `ncp-client-networks` | Optional raw onChange JSON |
| Kafka | `srl-mac-table` | Optional local learn (`type == learnt`) |
| Pushgateway | `mac_attachment_state` | Optional lab correlator timeline |

## Customer pattern (production)

- **InfluxDB is the answer.** Native Export `mode: both` on the NCP Client Table. On-change point is the switch (`_time` off the 60s grid). The 60s points repeat the current leaf. Mosaic, one MAC, filter `networks_mac`. Proven 2026-09-28: `leaf-4` → `leaf-1` at `19:02:14Z` (20:02:14 local), then periodic `:32`.
- **Lab demo of the other paths:** Prometheus Remote Write and Kafka stay running. Use them to show what they do not give you (no leaf/port on Prom; Kafka needs a consumer). Do not stop them.
- **UI:** InfluxDB Table or Mosaic. Kafka viewer and Grafana stay available for that comparison.
- **Scale:** thousands of MACs stay in the bucket; the query filters one tag. Lab bucket is 30 days on 2Gi. Narrow Export `fields` to `normalized_node` and `normalized_interface` before keeping a full client table.

See `docs/customer-integration.md`, `docs/ncp-kafka-vs-remote-write.md`.

## Docs in repo

| File | Content |
|------|---------|
| `docs/TEST-RUNBOOK.md` | **Numbered test steps** |
| `docs/LAB-STATUS.md` | Completion checklist + 26.8.1 gaps |
| `docs/mac-history-viewer.md` | **MAC search UI** (Kafka + NCP) |
| `docs/customer-integration.md` | TSDB + Kafka consumer patterns |
| `docs/ncp-kafka-vs-remote-write.md` | InfluxDB vs Kafka vs Prometheus; switch time is InfluxDB only |
| `docs/attachment-alignment.md` | **NCP vs SRL EVPN model** |
| `docs/ui-interpretation-guide.md` | InfluxDB Table, Mosaic, spoof, optional Prom/Kafka |
| `docs/remote-write-exports.md` | Export/Destination CR reference |
| `docs/kafka-exports.md` | ClusterProducer, topics |
| `docs/kafka-multi-broker-test.md` | 3-broker test: one record per event, to the leader only |
| `docs/remote-write-auth-test.md` | Raw API key Authorization header via `writeOptions.headers` |
| `docs/prometheus-tsdb.md` | Port-forward, PromQL |
| `docs/influxdb-install.md` | InfluxDB OSS 2.7 + EDA app install steps |
| `docs/wsl-lab.md` | Topology, recovery |

## Deploy artifacts

| Path | Purpose |
|------|---------|
| `manifests/prometheus/` | Prometheus + Pushgateway |
| `manifests/influxdb/` | InfluxDB OSS 2.7 |
| `manifests/influx-export/` | EDA Server, Export, token, AppInstaller |
| `manifests/grafana/` | Grafana + **EDA MAC Mobility** dashboard v10 |
| `manifests/correlator/` | `mac-move-correlator` (on by default) |
| `manifests/eda/export-*.yaml` | NCP + SRL Remote Write |
| `manifests/eda/kafka-cluster-producer.yaml` | `eda-oss-streams` |
| `scripts/mac-history-server.py` | MAC history viewer (custom UI → Redpanda `ncp-client-networks`) |
| `scripts/open-mac-history-windows.ps1` | Start viewer in WSL from Windows |
| `scripts/lab-port-forwards.ps1` | Unified Windows kubectl port-forwards |
| `scripts/lab-spoof-mac-move.sh` | NCP-aware bidirectional toggle |
