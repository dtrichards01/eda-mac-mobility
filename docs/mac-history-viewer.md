# MAC attachment history viewer

Optional lab web UI that reads Kafka. **The history view for this lab is InfluxDB** (Table or Mosaic) — [ui-interpretation-guide.md](ui-interpretation-guide.md).

This page is a custom app (`mac-history-server.py` + `mac-history.html`) on topic `ncp-client-networks`. It is not Redpanda Console.

## What it is (vs Redpanda)

| Layer | Component |
|-------|-----------|
| **Broker** | Redpanda CE in `eda-telemetry` (Kafka protocol) |
| **Topic** | `ncp-client-networks` — EDA `ClusterProducer` (`eda-kx`) onChange from NCP Client Table |
| **Stock UI** | Redpanda Console via EDA HttpProxy — raw topic browser |
| **This UI** | Custom Python server on `:8765` — MAC search, switchover timeline, NCP “now” |

```text
Browser (:8765)
    │
    ▼
mac-history-server.py (lab — not Nokia product)
    ├── edactl query  → NCP current attachment
    └── kubectl exec → rpk topic consume ncp-client-networks (last N msgs)
                              │
                              ▼
                        Redpanda (eda-telemetry)
```

## Start

**WSL (recommended — kubectl + toolbox + rpk exec live here):**

```bash
./scripts/run-on-wsl.sh mac-history
# or with MAC pre-filled:
./scripts/open-mac-history.sh aa:c1:ab:9b:01:80
```

**Windows PowerShell** (starts server **in WSL** — no native Python required):

```powershell
.\scripts\open-mac-history-windows.ps1 -Mac aa:c1:ab:9b:01:80
```

Default URL: http://127.0.0.1:8765/

Hard refresh (Ctrl+F5) after updates to pick up UI changes.

## What you see

| Section | Source | Meaning |
|---------|--------|---------|
| **NCP now** | `edactl` Client Table | Current leaf + interface |
| **Kafka latest** | Last attachment event in scan window | Should match NCP |
| **Switchover timeline** | Collapsed leaf changes | leaf-1 ↔ leaf-4 flips |
| **All Kafka events** | Raw onChange messages | Includes `keys-only` rows without attachment fields |

Leaf badges: **green** = leaf-1, **yellow** = leaf-4.

## Performance

| Kafka scan | Typical load time |
|------------|-------------------|
| **100** (default) | ~1–5 s |
| 200+ | 1–2+ min — page shows **Loading…**; avoid unless switchovers are missing |

The UI auto-loads on open. If it looked **frozen**, you likely had scan=500 — use **100** and hard refresh.

## API

```http
GET /api/health
GET /api/history?mac=aa:c1:ab:9b:01:80&scan=100
GET /api/history?ip=172.16.101.1
```

## Env

| Variable | Default |
|----------|---------|
| `KUBECTL_CONTEXT` | `kind-eda-demo-wsl2` |
| `FABRIC_NS` | `clab-3-tier-leaf-spine-dcgw` |
| `KAFKA_SCAN` | `100` |
| `MAC_HISTORY_PORT` | `8765` |
| `EDA_MAC_MOBILITY_ROOT` | Set by `run-on-wsl.sh` — Python/HTML run from source repo, not `/tmp` copy |

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| Page won’t load | `./scripts/run-on-wsl.sh mac-history` or `open-mac-history-windows.ps1` |
| Stuck on Loading | Lower scan to **100**; hard refresh; check log: `wsl cat /tmp/eda-mac-mobility-history.log` |
| `can't open file ... mac-history-server.py` | Fixed in `open-mac-history.sh` — use `run-on-wsl.sh mac-history` (sets `EDA_MAC_MOBILITY_ROOT`) |
| Windows `python` not found | Use `open-mac-history-windows.ps1` (delegates to WSL) |

## Limits

- History depth = last **N** Kafka messages (default **100**), not unbounded retention.
- Timestamps come from Redpanda message time (broker clock).
- Lab reference app — production customers build their own Kafka consumer + UI. See [customer-integration.md](customer-integration.md).

## Related

- [kafka-exports.md](kafka-exports.md) — Redpanda topics, ClusterProducer
- [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md) — why Prom lacks `node` labels
- [attachment-alignment.md](attachment-alignment.md) — NCP vs SRL EVPN
