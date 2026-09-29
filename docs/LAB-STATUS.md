# Lab status — eda-mac-mobility (WSL #3)

**Use case status (2026-09-29):** **InfluxDB is the history.** One Export, `mode: both`, writes the NCP Client Table on change and the same table every 60s. Switch `leaf-4` → `leaf-1` at `19:02:14Z` is in bucket `mac-mobility`. Prometheus Remote Write and Kafka stay running so the lab can demo those paths and explain why the history is InfluxDB.

## Complete and working

| Component | Status | Notes |
|-----------|--------|-------|
| NCP Client Table (EDB) | OK | `.namespace.clienttables.networks` — `node`, `interface` in Queries UI |
| Remote Write `ncp-client-networks` | OK | `ncp_client_networks` in Prom (MAC/IP/BD); `labels.dynamic` for node/interface configured |
| Remote Write `srl-mac-table` | OK | `srl_mac_table` in Prom — **full FDB incl. EVPN copies** |
| Kafka `ncp-client-networks` | OK, optional | `onChange` raw JSON (node + interface). History is InfluxDB |
| Kafka `srl-mac-table` | OK | `onChange` — filter `type == learnt` in consumer |
| Lab spoof toggle | OK | `./scripts/run-on-wsl.sh spoof` — bidirectional leaf-1 ↔ leaf-4; `spoof-status` prints NCP MAC |
| Prometheus + Grafana | OK | `lab-port-forwards.ps1 watch-bg` + `open-grafana-windows.ps1` |
| Correlator | OK (on by default) | `mac_attachment_state` → Grafana timeline; `ENABLE_CORRELATOR=0` for native-only |
| MAC history viewer | OK | Custom web UI on `:8765` — reads **Redpanda** `ncp-client-networks` via `rpk` + NCP `edactl` (not Redpanda Console). Default scan **100**. `./scripts/run-on-wsl.sh mac-history` |
| Port-forward manager | OK | `scripts/lab-port-forwards.ps1` (Grafana, Prom, InfluxDB; extend via `port-forwards.local.json`) |
| InfluxDB OSS 2.7 + Exporter | OK (2026-09-28) | Free OSS in `eda-monitoring`. App `influxdb.eda.nokia.com` v7.0.0. NCP export writes `normalized_node` / `normalized_interface` as **fields** (leaf-4 `ethernet-1-5` verified). Guide: [influxdb-install.md](influxdb-install.md). `scripts/setup-influx.sh` |

## Known gap (26.8.1)

| Item | Status |
|------|--------|
| `labels.dynamic` (`node`, `interface`) on NCP RW export | Configured in CR; **not yet visible** on `ncp_client_networks` series in Prom — investigate `eda-prw` logs |
| SRL `type=learnt` filter in Export `where` | Broken (EQL empty) — use Kafka consumer |
| Prom attachment (leaf + port) without Kafka | Not needed. InfluxDB fields `normalized_node` / `normalized_interface` |

## Known gap detail (26.8.1)

The table above is the short form. Below: what each item means, where the break is in the stack, and who should fix it.

**Full explanation (Kafka JSON has `node`, Prometheus does not):** [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md)

### 1. `labels.dynamic` (`node`, `interface`) on NCP Remote Write export

**What it is.** The NCP Client Table row in EDB already carries attachment data. In Queries UI / `edactl` you see top-level `node` and `interface` (and nested `provider-networks.node` / `provider-networks.interface` in Kafka JSON).

The Export CR (`export-ncp-client-networks.yaml`) is configured to push those onto Prometheus series:

```yaml
labels:
  dynamic:
    - path: .namespace.clienttables.networks
      field: node
    - path: .namespace.clienttables.networks
      field: interface
```

**Expected:** samples such as `ncp_client_networks{networks_mac="…", node="leaf-4", interface="ethernet-1/5"}` so PromQL can answer “which leaf and port?” from TSDB history.

**What actually happens.** `ncp_client_networks` lands in Prometheus with MAC/IP/BD/router labels (`networks_mac`, `networks_ip`, …) but **`node` and `interface` are missing** from series labels even though the CR is correct. The data exists upstream (NCP → EDB → Queries UI). The break is in the export path: **`eda-prw`** (Remote Write operator) is not mapping those dynamic label fields onto the remote-write payload.

| Layer | Status |
|-------|--------|
| NCP operator / Client Table | OK — row has `node` + `interface` |
| EDB / EQL | OK — queryable |
| Your Export CR | OK — `labels.dynamic` is valid v1 schema |
| **`eda-prw` operator** | **Gap** — configured dynamic labels not applied to samples |
| Prometheus / lab manifests | OK — would work if labels arrived |

**Who should fix.** **Nokia / EDA platform** (`eda-prw`, Remote Write Store app). **Lab workaround:** Kafka `ncp-client-networks`, `spoof-status`, `edactl`, or optional correlator (`mac_on_leaf` via Pushgateway). Confirm with `kubectl -n eda-system logs deploy/eda-prw` (label-mapping / field-resolution errors).

### 2. SRL `type=learnt` filter in Export `where`

**What it is.** The SRL MAC table path holds **every FDB row on every leaf**: one `type=learnt` on the access leaf, plus `type=evpn` copies on all other leaves in the service. The intended design is to filter at export time:

```yaml
where: (.namespace.name = "..." and type = learnt)
```

so only local learns are exported and Prometheus does not get N−1 EVPN ghosts for one endpoint.

**What actually happens.** `where: (.namespace.name = "clab-3-tier-leaf-spine-dcgw")` works (fabric scope). Adding `and type = learnt` makes the export return **empty**. Often the **same EQL in Queries UI returns rows** — the expression is valid in EDB but **broken or unsupported in export `where` handling** for that view/field. The same behaviour was seen on Kafka `ClusterProducer` `where` with `type = learnt`, so this is likely a **shared EQL-in-export-context limitation**, not Remote Write alone.

| Layer | Status |
|-------|--------|
| SRL / gNMI → EDB MAC table | OK — `type` exists on rows |
| EDB Queries UI with `type = learnt` | Often OK |
| **Export / Kafka `where` on `type`** | **Gap** — empty or ignored |
| `metricName.regex` | Not relevant — rename only, cannot filter learnt vs EVPN |

**Who should fix.** **Nokia / EDA platform** (export pipeline: `eda-prw`, `eda-kx`, and/or EQL evaluation for MAC-table `type` in export `where`). **Lab workaround:** filter in the **Kafka consumer** (`fields.type == "learnt"`). Even with a working `where`, SRL FDB alone is not the best attachment source — NCP is service-aware and gives one authoritative leaf+port.

### 3. Prom attachment (leaf + port) without Kafka

**What it is.** This is **not a third separate platform bug**. It is the **operational consequence** of gap #1 (and partly of how SRL Prom export works).

**Desired:** answer from Prometheus alone, e.g. `ncp_client_networks{networks_mac="…", node="leaf-4", interface="ethernet-1/5"}`.

**Reality today:**

| Prom metric | Has leaf? | Has port? | Trustworthy for attachment? |
|-------------|-----------|-----------|----------------------------|
| `ncp_client_networks` | No (`node` missing) | No (`interface` missing) | Partial — MAC/IP/BD only |
| `srl_mac_table` | Yes (`node_name`) | No | **Misleading** — EVPN copies on every leaf |

Prometheus **cannot** reliably answer “which leaf and port is this MAC on?” from Remote Write alone on 26.8.1. The data **is** available elsewhere: Kafka `ncp-client-networks`, EDA Queries / `edactl`, and lab scripts (`spoof-status`, `kafka-verify attachment`).

**Who should fix.** **Primary:** Nokia — `eda-prw` dynamic labels on NCP export (closes Prom-native attachment history). **Until then:** Kafka (or Queries/edactl for current state). Optional lab correlator pushes `mac_on_leaf` to Pushgateway — a **lab bridge**, not native EDA.

### How the three gaps relate

```text
Gap 1 (labels.dynamic)     →  NCP attachment not in Prom labels
Gap 2 (where type=learnt)  →  Cannot trim SRL FDB at export; filter in Kafka consumer
Gap 3 (Prom without Kafka) →  Symptom of Gap 1 (+ SRL semantics); not a separate root cause
```

| Gap | Root cause owner | Lab workaround |
|-----|------------------|----------------|
| Dynamic `node`/`interface` on RW | Nokia `eda-prw` | Kafka NCP topic, edactl, spoof-status |
| `type=learnt` in Export `where` | Nokia export/EQL (`eda-prw` / `eda-kx`) | Kafka consumer filter on `fields.type` |
| Prom attachment without Kafka | Consequence of above | Kafka + verify scripts; correlator optional |

**What is not broken:** NCP itself, EDB data, Kafka onChange streams, Export CR YAML, or Prometheus ingestion. The gaps sit in **what the export operators emit** (labels and row filters) on 26.8.1 for these fields/views.

## Verification checklist

Full numbered procedure: **[TEST-RUNBOOK.md](TEST-RUNBOOK.md)**.

Quick check:

```bash
./scripts/run-on-wsl.sh spoof-status   # 1 — NCP MAC + leaf
./scripts/run-on-wsl.sh verify         # 2
./scripts/run-on-wsl.sh kafka-verify attachment   # 3
```

`CLONE_MAC=1` (default) keeps the same L2 MAC across toggles. `MOVE_IP` is always `172.16.101.1`.

## Correct alignment

- **Endpoint MAC:** `spoof-status` → **NCP MAC**
- **Switch time and attachment history:** InfluxDB `normalized_node` / `normalized_interface` (Table or Mosaic, filter `networks_mac`)
- **Local learnt FDB:** Kafka `srl-mac-table`, `type == learnt`
- **Prom `srl_mac_table`:** coarse per-leaf FDB history (EVPN copies), not attachment
- **Optional Kafka UI:** [mac-history-viewer.md](mac-history-viewer.md)
- **Customer pattern:** [customer-integration.md](customer-integration.md)

See [attachment-alignment.md](attachment-alignment.md).
