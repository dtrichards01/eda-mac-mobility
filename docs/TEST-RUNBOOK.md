# Test runbook — MAC mobility lab

**Switch time and history:** [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md) and [ui-interpretation-guide.md](ui-interpretation-guide.md).  
**InfluxDB UI:** `.\scripts\open-influxdb-windows.ps1` or `./scripts/run-on-wsl.sh influx`.  
**Optional Kafka UI:** [mac-history-viewer.md](mac-history-viewer.md).

Step-by-step test procedure for **WSL #3** when Kind, CLAB, EDA, and InfluxDB are **already deployed**. Prometheus and Kafka are optional.

All commands use the CRLF-safe wrapper from the repo root:

```bash
cd /mnt/c/Users/darrenri/Projects/eda-mac-mobility
export FABRIC_NS=clab-3-tier-leaf-spine-dcgw
export KUBECTL_CONTEXT=kind-eda-demo-wsl2
```

Unless noted, run: `./scripts/run-on-wsl.sh <command>`

**CRLF / `$'\r': command not found`:** use `run-on-wsl.sh` (copies scripts to `/tmp` with LF), or run `bash scripts/fix-crlf.sh` once. Direct `./scripts/lab-spoof-mac-move.sh` also works after the CRLF fix via `source-lab-lib.sh`.

---

## Lab already up — numbered test order

Run **one step at a time**. Wait for each `spoof` to print `Done.` before the next step. Do **not** chain two `spoof` commands with `&&`.

| # | Command | What it does | Pass / note |
|---|---------|--------------|-------------|
| **1** | `spoof-status` | Prints **NCP MAC** (use in Prom/Grafana), NCP leaf, active client, next toggle direction, keepalive state, per-client eth1 MAC/VLAN. | NCP MAC and leaf present. Copy MAC for steps 10–11. |
| **2** | `verify` | Lists RW + Kafka CRs; checks Prometheus/Grafana pods; queries `ncp_client_networks` and `srl_mac_table` in TSDB (auto-resolves NCP MAC). | Both metric names return series. |
| **3** | `kafka-verify attachment` | **Authoritative attachment:** edactl NCP row (leaf + interface), latest Kafka `ncp-client-networks`, learnt-only `srl-mac-table` rows. Uses NCP MAC from step 1. | Leaf matches step 1; Kafka NCP message has `node` + `interface`. |
| **4** | `spoof` | **Toggle** service IP `172.16.101.1` to the other leaf (leaf-1 ↔ leaf-4). Clones MAC (`CLONE_MAC=1`), stops old client, configures new client, NCP wait, continuous keepalive. | **~3–13 min.** Ends with `Done. NCP: leaf-X MAC: …` |
| **5** | `spoof-status` | Re-check after move. | NCP leaf **changed**; **NCP MAC unchanged** from step 1. |
| **6** | `kafka-verify attachment` | Confirm Kafka onChange reflects new leaf. | `node` matches step 5 (e.g. `leaf-4`). |
| **7** | `spoof` | Toggle **back** to the original leaf. | **Wait for `Done.` again.** |
| **8** | `spoof-status` | Re-check after return trip. | NCP leaf back (e.g. `leaf-1`); MAC still same. |
| **9** | `kafka-verify attachment` | Confirm Kafka shows leaf flip back. | `node` matches step 8. |
| **10** | `open` | Starts Prometheus port-forward (background); prints PromQL using live NCP MAC (`SAMPLE_MAC=auto`). | Browser: http://127.0.0.1:9090 — Graph queries return data for your MAC. |
| **11** | `scripts/open-grafana-windows.ps1` | **Windows PowerShell** — Grafana port-forward + opens dashboard. Paste **NCP MAC** from step 1 into dashboard variable **MAC (NCP)**. | Panels show NCP table + SRL FDB activity after spoof window. |
| **12** | `mac-history` | Optional Kafka UI. | http://127.0.0.1:8765/ |
| **13** | `kafka-ui` | Optional raw JSON. | Console topic browser |
| **14** | `influx` or `.\scripts\open-influxdb-windows.ps1` | **History UI.** Bucket `mac-mobility`, field `normalized_node`, filter the NCP MAC. Table shows the leaf name. Mosaic colors each node. The on-change point is off the `:32` grid. | After a spoof, the new leaf appears at a timestamp that is not `:32`. |

**Before UI steps (Windows):** `.\scripts\lab-port-forwards.ps1 watch-bg` — keeps Grafana, Prometheus, and InfluxDB port-forwards alive.

**History check:** steps **1 → 4 → 5 → 14**. Steps 6–13 exercise the optional Kafka and Prometheus paths.

---

## Cold start — numbered setup (lab not yet deployed)

Run once before the table above. Each step must finish before the next.

| # | Command | What it does |
|---|---------|--------------|
| **1** | `clients` | Configures `client1`/`client4` VLAN 101 (`eth1.101`), pings mesh for NCP MAC+IP feed. Baseline: `MOVE_IP` on client1 / leaf-1. |
| **2** | `discover` | Finds live Client Table EQL path (expect `.namespace.clienttables.networks`). |
| **3** | `setup` | Deploys Prometheus, Grafana, Pushgateway; applies RW Export CRs + ClusterProducer. |
| **3b** | `./scripts/setup-influx.sh` | InfluxDB OSS 2.7, EDA app, Server, then NCP Export. Required for step 14. |
| **4** | `kafka` | Deploys Redpanda broker + Console + HttpProxy (**first time only**). |
| **5** | `spoof-status` | Confirm NCP row exists before first spoof. |
| **6** | `verify` | Confirm TSDB series landed. |

Then continue with **Lab already up** step 4 (`spoof`) and step 14 (InfluxDB). Step 3 checks the optional Kafka path.

---

## Script reference (every command)

### Primary test commands

| Command | Script | Description |
|---------|--------|-------------|
| `spoof-status` | `lab-spoof-mac-move.sh status` | Live **NCP MAC** + leaf; next toggle; client/keepalive state. **Always run first.** |
| `verify` | `verify-prometheus.sh` | Export CRs, Prom/Grafana health, TSDB series sample. |
| `kafka-verify attachment` | `kafka-verify-attachment.sh` | NCP edactl + Kafka NCP/SRL learnt rows for `MOVE_IP` / NCP MAC. |
| `spoof` | `lab-spoof-mac-move.sh` | Bidirectional MAC/IP move leaf-1 ↔ leaf-4. Long-running. |
| `open` | `open-prometheus.sh` | Prom port-forward + starter PromQL (live MAC). |

### UI helpers

| Command | Script | Description |
|---------|--------|-------------|
| `influx` | `open-influxdb.sh` | InfluxDB UI on :8086. Windows: `open-influxdb-windows.ps1`. |
| `grafana` | `open-grafana.sh` | Grafana port-forward from WSL. |
| `kafka-ui` | `open-kafka-console.sh` | Kafka Console URL + optional port-forward. |
| `scripts/open-grafana-windows.ps1` | PowerShell | Grafana from Windows kubectl — **preferred for browser.** |

### Optional / troubleshooting

| Command | Script | When to use |
|---------|--------|-------------|
| `keepalive-status` | `lab-client-lib.sh` | Background ping loop running? |
| `keepalive` | `lab-keepalive-pings.sh` | Extra pings without moving IP. |
| `clients` | `lab-configure-clients.sh` | Clients lost `eth1.101` or need baseline reset. |
| `streams` | `apply-edb-streams.sh` | Re-apply RW + Kafka CRs only (no Prom redeploy). |
| `mac-history` | `open-mac-history.sh` | MAC search UI on :8765 (auto-fills lab MAC). |
| `pf-status` / `pf-watch-bg` | `lab-port-forwards.ps1` | Unified Windows port-forwards (InfluxDB, Grafana, Prom). |
| `pf stop` | `prometheus-pf.sh` | Stop legacy Prometheus port-forward only. |
| `SPOOF_DIRECTION=to-client4 spoof` | `lab-spoof-mac-move.sh` | Force move to leaf-4 (default `auto` toggles). |
| `SPOOF_DIRECTION=to-client1 spoof` | `lab-spoof-mac-move.sh` | Force move to leaf-1. |

### Do not run during a normal re-test

| Command | Why |
|---------|-----|
| `setup` / `all` | Full redeploy — unnecessary if lab is up. |
| `kafka` | Broker reinstall — only if Kafka is broken. |

---

## What to check per signal

| # | Signal | Command / UI | Use for |
|---|--------|--------------|---------|
| 1 | NCP EDB | `spoof-status`, EDA Queries UI | **Leaf + MAC + IP** (current) |
| 2 | InfluxDB | `open-influxdb-windows.ps1`, field `normalized_node` | **Switch time and attachment history** |
| 3 | Kafka onChange | `kafka-verify attachment` | Optional raw JSON |
| 4 | Kafka SRL | Console `srl-mac-table`, filter `type=learnt` | **Local learn** on one switch |
| 5 | Prometheus | `open` | MAC/IP samples; SRL FDB activity only |
| 6 | Grafana | `open-grafana-windows.ps1` | Optional numeric panels |

**Do not** use unfiltered `srl_mac_table` alone for “which leaf?” — EVPN copies appear on every leaf.

---

## Environment variables

| Variable | Default | Effect |
|----------|---------|--------|
| `MOVE_IP` | `172.16.101.1` | Service IP that moves between clients |
| `CLONE_MAC` | `1` | Copy source MAC to target — **same L2 MAC across toggles** |
| `SPOOF_DIRECTION` | `auto` | `auto` toggles; `to-client1` / `to-client4` forces side |
| `VERIFY_MAC` | *(from NCP)* | Override MAC filter in `kafka-verify attachment` |
| `SAMPLE_MAC` | `auto` | `open` / `verify` resolve NCP MAC; set explicit MAC to override |

---

## Related docs

- [LAB-STATUS.md](LAB-STATUS.md) — what is complete + 26.8.1 gaps
- [attachment-alignment.md](attachment-alignment.md) — NCP vs SRL EVPN semantics
- [ui-interpretation-guide.md](ui-interpretation-guide.md) — PromQL, Kafka messages, spoof behaviour
- [remote-write-exports.md](remote-write-exports.md) — Export CR fields; path vs `where` vs regex limits (26.8.1)
- [wsl-lab.md](wsl-lab.md) — topology, recovery, troubleshooting
