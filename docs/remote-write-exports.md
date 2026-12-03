# Remote Write Export CRs — field reference

How the **NCP Client Table** and **SRL MAC table** Remote Write exports work. Leaf and port history is the InfluxDB Export, not these series. Companion CR: [`manifests/eda/destination.yaml`](../manifests/eda/destination.yaml).

**Why Prometheus series omit `node` while InfluxDB and Kafka include it:** [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md)

## End-to-end flow

```text
client L3 traffic (VLAN 101)
        ↓
leaf learns MAC+IP → NCP operator → EDB Client Table
        ↓
eda-prw operator watches Export CR → reads EDB path (EQL)
        ↓
Prometheus remote-write → TSDB time series (labels = MAC/IP/BD/…)
```

| Layer | Where to look |
|-------|----------------|
| Current state (EDA UI) | **Discovered Networks Endpoints** in fabric NS `clab-3-tier-leaf-spine-dcgw` |
| Export rules | **Kubernetes CRs** — `kubectl -n clab-3-tier-leaf-spine-dcgw get destination,export` (not an NCP policy screen) |
| History (TSDB) | `./scripts/open-prometheus.sh` → http://127.0.0.1:9090 |

Operator pod: `eda-prw` in `eda-system`. Do not confuse with `prom.eda.nokia.com` **Export** CRs in `eda-system` (platform CPU/interface metrics).

---

## API version and schema (26.8.x lab)

| Field | v1alpha1 (docs examples) | **v1 (cluster requires)** |
|-------|--------------------------|---------------------------|
| `apiVersion` | `remotewrite.eda.nokia.com/v1alpha1` | `remotewrite.eda.nokia.com/v1` |
| `destinations` | `- name: prometheus` | `- prometheus` (string list) |
| Metric naming | `prefix: ncp_client_networks` | `metricName.regex` + `metricName.replacement` |

Admission on WSL #3 rejects `v1alpha1` with: *Version: v1 is current acceptable version*.

---

## Export 1: `ncp-client-networks`

Full manifest: [`manifests/eda/export-ncp-client-networks.yaml`](../manifests/eda/export-ncp-client-networks.yaml).

```yaml
apiVersion: remotewrite.eda.nokia.com/v1
```
API group/version for the Remote Write Store app.

```yaml
kind: Export
```
Defines **what** EDB data to export. The Prometheus **URL** is in a separate `Destination` CR.

```yaml
metadata:
  name: ncp-client-networks
  namespace: clab-3-tier-leaf-spine-dcgw
```
| Field | Role |
|-------|------|
| `name` | Kubernetes object name; referenced by `kubectl`. |
| `namespace` | **Must be the fabric namespace.** The `eda-prw` operator rewrites `path` to scope EDB to this namespace, e.g. `.namespace{.name=="clab-3-tier-leaf-spine-dcgw"}.clienttables.networks`. CRs in `default` export nothing useful for this lab. |

```yaml
spec:
  destinations:
    - prometheus
```
Names of `Destination` CRs **in the same namespace** (strings, not `{name: …}` objects). Resolves to `Destination/prometheus` → `http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write`.

```yaml
  exports:
    - path: .namespace.clienttables.networks
```
**EDB/EQL path** for the NCP **Client Table** `networks` view (MAC, IP, bridge domain, router). Discovered on WSL #3 with `scripts/discover-client-table-path.sh` — use **`clienttables`** (plural), not `clienttable`.

Each row becomes Prometheus sample(s). EDB fields become **labels**:

| EDB field | Prometheus label |
|-----------|------------------|
| `mac` | `networks_mac` |
| `ip` | `networks_ip` |
| `bridgeDomain` | `networks_bridgeDomain` |
| `router` | `networks_router` |

Sample value is typically **`1`** (presence). History = label sets changing over time.

```yaml
      metricName:
        regex: ".*"
        replacement: ncp_client_networks
```
In v1, `prefix` is removed. This renames all samples to metric **`ncp_client_networks`**:

```promql
{__name__="ncp_client_networks"}
```

```yaml
      mode: periodic
```
| Mode | Behavior |
|------|----------|
| `periodic` | Push every `interval` — **use for NCP** so instant/Table queries stay fresh. |
| `on-change` | Push only when EDB rows change. |
| `periodic-on-change` | Push on change **and** refresh on `interval` — use for SRL MAC table. |

```yaml
      interval: 30s
```
Re-evaluation period.

**Do not use `fields:` on this export** — listing `networks_mac`, `networks_ip`, etc. in `fields` prevents samples from landing in Prometheus on 26.8.1. Path keys become labels automatically (`networks_mac`, `networks_ip`, …).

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

Fixed labels on every sample (`source=ncp`, `client_table=networks`). **`labels.dynamic`** maps top-level NCP row fields `node` and `interface` (visible in Queries UI on `.namespace.clienttables.networks`).

**26.8.1 lab gap:** dynamic labels are configured in the CR but **`node` / `interface` may not appear on `ncp_client_networks` series in Prometheus yet** — check `kubectl -n eda-system logs deploy/eda-prw`. Until fixed, use **Kafka `ncp-client-networks`** for attachment (leaf + port). Do **not** use unfiltered `srl_mac_table` for attachment (EVPN copies on remote leaves).

---

## Export 2: `srl-mac-table`

Full manifest: [`manifests/eda/export-srl-mac-table.yaml`](../manifests/eda/export-srl-mac-table.yaml).

Same structure as above except:

```yaml
    - path: .namespace.node.srl.network-instance.bridge-table.mac-table.mac
```
Raw **SRL L2 MAC table** per node (supplement to NCP; no IP/service correlation).

```yaml
      metricName:
        replacement: srl_mac_table
```
Prometheus metric name: **`srl_mac_table`** (sample value `1`; filter learnt rows in PromQL).

```yaml
      where: (.namespace.name = "clab-3-tier-leaf-spine-dcgw")
```
**Fabric scope only.** Do **not** add `type = learnt` in EQL `where` on 26.8.1 — it returns empty. Filter in PromQL/Kafka instead: `{type="learnt"}`.

Path keys (`mac_address`, `node_name`, `network_instance_name`) become **labels**; sample value is `1`. Do **not** list `type` / `destination` in `fields` — Remote Write treats `fields` as numeric sample columns and logs conversion errors on string MAC-table attributes. Use **Kafka** `srl-mac-table` for `type`, `destination`, and interface detail; filter learnt rows in the consumer (`fields.type == "learnt"`).

```yaml
          - name: source
            value: srl-mac-table
```

Optional lab **correlator** (`ENABLE_CORRELATOR=1 ./scripts/setup.sh`) pushes `mac_on_leaf` to Pushgateway. Attachment history is InfluxDB, so the correlator is not required.

---

## Companion: `Destination`

[`manifests/eda/destination.yaml`](../manifests/eda/destination.yaml):

```yaml
apiVersion: remotewrite.eda.nokia.com/v1
kind: Destination
metadata:
  name: prometheus
  namespace: clab-3-tier-leaf-spine-dcgw
spec:
  url: http://prometheus.eda-monitoring.svc.cluster.local:9090/api/v1/write
  writeOptions:
    bufferSize: 100
    flushInterval: 30s
    maxRetries: 3
    timeout: 15s
```

| Field | Role |
|-------|------|
| `url` | Prometheus remote-write endpoint (in-cluster receiver). |
| `bufferSize` | Batch up to N samples before send. |
| `flushInterval` | Max wait before flushing buffer. |
| `maxRetries` / `timeout` | Client retry and HTTP timeout. |

**Export** = what to read; **Destination** = where to write.

---

## Path vs `where` vs regex — what you can and cannot filter (26.8.1)

Remote Write and the platform **Prometheus Exporter** app (`prom.eda.nokia.com`) share the same mental model: **`path` picks the table, `where` picks rows**; regex in the CR does **not** select paths or row types.

| CR field | Role | Regex / wildcards? | Filters rows? |
|----------|------|--------------------|---------------|
| **`path`** | Which EDB table/view to read | **No** — full EQL path only (discover in Queries UI / `edactl`) | No |
| **`where`** | Row filter within that path | EQL predicates (`=`, `AND`, `OR`) — not path regex | **Yes** (when EQL works for that field) |
| **`fields`** | Which columns become numeric samples | No | Subset of columns only |
| **`metricName.regex`** | Rename the Prometheus `__name__` | Yes — on the **generated metric name**, not on EDB rows | **No** |
| **`mappings`** | Transform field **values** (e.g. enum → number) | Yes — on values | No — does not drop rows |
| **`labels.dynamic`** | Map row fields to Prom labels | No | No — adds labels only |

**Not supported:** path wildcards such as `.namespace.node.srl.*.mac-table.mac` or `.namespace.clienttables.*`. Need multiple sources → multiple `exports:` entries, each with its own full `path`.

**`metricName.regex` in our lab** (`regex: ".*"` → `replacement: srl_mac_table` / `ncp_client_networks`) only gives one stable metric name for everything that passes `path` + `where`. It does **not**:

- restrict to `type = learnt` vs EVPN
- filter `destination` to subinterfaces
- split learnt and EVPN into separate metrics

Row restriction for learnt-only belongs in **`where`**, e.g. `where: (... and type = learnt)`. On **26.8.1** that EQL returns **empty** for the SRL MAC path in Export (and Kafka `where`) even when Queries UI returns rows — filter in the **Kafka consumer** (`fields.type == "learnt"`) or PromQL downstream if labels exist.

On the SRL MAC path, path keys (`mac_address`, `node_name`, `network_instance_name`) land as Prom labels; row attributes **`type`** and **`destination`** do not land in Remote Write today. Listing them in `fields` breaks export (string attrs are not numeric samples). Ideal future shape:

```yaml
where: (.namespace.name = "..." and type = learnt)
labels:
  dynamic:
    - field: type
    - field: destination
```

Until that works, use **Kafka** `ncp-client-networks` (attachment leaf + port) and `srl-mac-table` (full row JSON including `type` / `destination`).

Test any `where` in Queries UI first:

```text
.namespace.node.srl.network-instance.bridge-table.mac-table.mac
  where (.namespace.name = "clab-3-tier-leaf-spine-dcgw" and type = learnt)
```

Queries returns rows but Export `where` is empty → **export operator / EQL field gap**, not missing path regex.

---

## Verify

```bash
# CRs (fabric NS) — use full API group; short `kubectl get export` matches prom.eda.nokia.com in eda-system
kubectl -n clab-3-tier-leaf-spine-dcgw get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com

# Operator scoped path (logs)
kubectl -n eda-system logs deploy/eda-prw --tail=20

# EDB Client Table
kubectl -n eda-system exec deploy/eda-toolbox -- \
  edactl query .namespace.clienttables.networks

# TSDB (auto-resolves NCP MAC when SAMPLE_MAC=auto)
./scripts/run-on-wsl.sh spoof-status
./scripts/open-prometheus.sh
```

## References

- [Nokia Remote Write app](https://docs.eda.dev/26.8/apps/remote-write/)
- [NCP NetworksClientProviderInstance](https://docs.eda.dev/26.8/apps/services.eda.nokia.com/resources/networksclientproviderinstance/)
- [Prometheus TSDB access](prometheus-tsdb.md)
- [Raw API key Authorization header](remote-write-auth-test.md) — use `writeOptions.headers`, not `authorization.type`
