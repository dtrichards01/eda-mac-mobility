# Prometheus TSDB access (lab)

Optional. Prometheus stores MAC/IP samples. Leaf and port history is InfluxDB — [ui-interpretation-guide.md](ui-interpretation-guide.md).

Attachment alignment (NCP vs SRL EVPN): **[attachment-alignment.md](attachment-alignment.md)**.

## Live MAC for queries

```bash
./scripts/run-on-wsl.sh spoof-status   # NCP MAC — use this value in queries
```

`./scripts/open-prometheus.sh` and `./scripts/verify-prometheus.sh` auto-resolve the NCP MAC when `SAMPLE_MAC=auto` (default).

## Open the UI

```bash
./scripts/run-on-wsl.sh open    # background port-forward (survives after script exits)
```

Browser: **http://127.0.0.1:9090** — **no username or password** (lab only).

| Item | Value |
|------|--------|
| Namespace | `eda-monitoring` |
| Service | `prometheus:9090` |
| In-cluster write URL | `http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write` |
| Retention | 30 days (`manifests/prometheus/deployment.yaml`) |
| Stop port-forward | `./scripts/run-on-wsl.sh pf stop` |

**Grafana (Windows):** `scripts/open-grafana-windows.ps1` → paste **NCP MAC** from `spoof-status` into dashboard variable.

**Port-forwards (Windows):** `.\scripts\lab-port-forwards.ps1 watch-bg` keeps Grafana + Prometheus alive during spoof.

**MAC history (recommended over raw Prom Graph):** http://127.0.0.1:8765/ — see [mac-history-viewer.md](mac-history-viewer.md).

**Not** the EDA UI (`https://127.0.0.1:9443` / Keycloak).

## Starter PromQL

Substitute `<NCP_MAC>` from `spoof-status`:

**NCP endpoint (MAC+IP+BD):**

```promql
{__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>"}
```

**NCP attachment leaf (when `labels.dynamic` works on eda-prw):**

```promql
{__name__="ncp_client_networks", networks_mac=~"(?i)<NCP_MAC>", node="leaf-1"}
```

**SRL FDB activity per leaf (NOT attachment — includes EVPN copies):**

```promql
max by (node_name) (
  changes({__name__="srl_mac_table", mac_address=~"(?i)<NCP_MAC>", network_instance_name="bd-1"}[10m])
)
```

**Authoritative attachment (leaf + port):** Kafka — `./scripts/run-on-wsl.sh kafka-verify attachment`.

**Optional correlator** (`ENABLE_CORRELATOR=1`):

```promql
mac_on_leaf{mac=~"(?i)<NCP_MAC>"}
```

**If instant/Table is empty (stale samples):**

```promql
last_over_time(ncp_client_networks{networks_mac=~"(?i)<NCP_MAC>"}[6h])
```

## What you see in Graph

- Each **unique label set** = one time series (one line).
- Remote Write samples every **30s** (NCP `periodic`; SRL `periodic-on-change`).
- **`srl_mac_table`**: multiple `node_name` values for one MAC is **normal EVPN** — not multiple attachments.
- **NCP `node`/`interface` labels**: configured via `labels.dynamic` — verify on series; may be missing on 26.8.1.

## CLI checks

```bash
./scripts/run-on-wsl.sh spoof-status
./scripts/run-on-wsl.sh verify
./scripts/open-prometheus.sh --query-only
```

## Empty results?

1. `./scripts/run-on-wsl.sh open` — NetworkError = no port-forward
2. `./scripts/lab-configure-clients.sh` — clients need `eth1.101` + ping
3. `kubectl -n clab-3-tier-leaf-spine-dcgw get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com` — fabric NS
4. Wait ~30s after NCP row appears (`periodic` interval)
5. `kubectl -n eda-system logs deploy/eda-prw --tail=50` — export errors
