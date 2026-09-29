# Attachment alignment — NCP vs SRL MAC table

## The problem with raw `srl_mac_table`

SRL exports the **full bridge MAC FDB** per leaf. In an EVPN/VXLAN service with **N leaves**:

| Leaf | FDB row for client MAC | `type` |
|------|------------------------|--------|
| **1 leaf** (where client is plugged) | Local learn on access port | `learnt` |
| **N−1 leaves** | Remote copy from EVPN | `evpn` (or similar) |

So Prometheus `srl_mac_table` without a `type` label shows **N series** (one per leaf) for **one** endpoint. That is **not** N attachments — it is **1 learnt + (N−1) EVPN advertisements**.

**Do not use unfiltered `srl_mac_table` for “which leaf is the client on?”**

## Source row: NCP Client Table

Path: `.namespace.clienttables.networks`

NCP correlates MAC+IP with the **service topology** and publishes **one** attachment per endpoint. The history of that row is InfluxDB (`normalized_node`, `normalized_interface`).

| Field | Meaning |
|-------|---------|
| `provider-networks.node` | Leaf where the client is attached |
| `provider-networks.interface` | Access port (e.g. `ethernet-1/5`) |
| `mac`, `ip`, `bridgeDomain` | Endpoint keys |

This is the source row for **node + port**. History of that row is InfluxDB.

### Where each export lands

| Path | InfluxDB | Prometheus Remote Write | Kafka |
|------|----------|-------------------------|-------|
| `.namespace.clienttables.networks` | `namespace_clienttables_networks` — **leaf and port as fields** (`mode: both`) | `ncp_client_networks` — MAC/IP/BD; `node`/`interface` labels do not land on 26.8.1 | `ncp-client-networks` — optional full JSON |
| `.namespace.node.srl…mac-table.mac` | not exported | `srl_mac_table` — `node_name` only (**no `type`**, all FDB rows) | `srl-mac-table` — full row incl. `type` |

On **EDA 26.8.1**, EQL `where type = learnt` in Export/ClusterProducer `where` returns **empty** — filter `type == learnt` in the **Kafka consumer**, not in the CR.

## Correct alignment (native EDA, no correlator)

```text
Attachment history and switch time  →  InfluxDB normalized_node / normalized_interface
                                       (on-change point, then 60s repeats)
Local FDB on one switch             →  Kafka srl-mac-table, filter fields.type == "learnt"
Per-switch FDB audit                →  Kafka srl-mac-table (all types) or SRL CLI
Prometheus                          →  MAC/IP samples and SRL FDB activity, not attachment
```

## Lab example (2 leaves, same principle as 5)

After spoof to leaf-4:

| Source | What you see |
|--------|----------------|
| InfluxDB | `normalized_node=leaf-4`, `normalized_interface=ethernet-1-5` |
| NCP Kafka (optional) | **One** message: `node: leaf-4`, `interface: ethernet-1/5` |
| SRL Kafka `type=learnt` | **One** row on leaf-4 |
| SRL Kafka unfiltered | leaf-4 `learnt` + leaf-1 `evpn` (and possibly stale `learnt` on leaf-1 until age-out) |
| Prom `srl_mac_table` | Series on **both** `node_name` values — **misleading for attachment** |

## Verify attachment (CLI)

```bash
./scripts/run-on-wsl.sh spoof-status          # NCP leaf + MAC via edactl
./scripts/run-on-wsl.sh kafka-verify attachment   # latest NCP + learnt SRL rows
```

## EQL / edactl (current attachment)

```bash
kubectl -n eda-system exec deploy/eda-toolbox -- edactl query \
  '.namespace.clienttables.networks where (.namespace.name = "clab-3-tier-leaf-spine-dcgw" and .ip = "172.16.101.1")'
```

Queries UI shows top-level fields: `node`, `interface`, `vlan`, `ip`, `mac`.

## If you need the same view outside InfluxDB

1. **InfluxDB** is already the attachment history — [ui-interpretation-guide.md](ui-interpretation-guide.md)
2. **`labels.dynamic`** on the Prometheus Export — `ncp_client_networks{node="leaf-1"}` is still empty on 26.8.1
3. Optional **Kafka** consumer or the lab MAC history viewer
4. Lab **correlator** — `mac_attachment_state` for a Grafana timeline

## Customer integration (production)

Query **InfluxDB** for switch time and where the MAC sat. Filter `networks_mac`. Kafka is only for a system that wants the raw JSON.

Full write-up: [customer-integration.md](customer-integration.md).
