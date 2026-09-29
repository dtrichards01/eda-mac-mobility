# WSL #3 lab reference

| Item | Value |
|------|-------|
| EDA UI | https://127.0.0.1:9443 |
| kubectl context | `kind-eda-demo-wsl2` |
| User | `clab` (WSL distro `Containerlab`) |
| Fabric NS | `clab-3-tier-leaf-spine-dcgw` |
| Kind on mgmt | `eda-demo-wsl2-control-plane` @ `172.55.10.2` on `3-tier-network` |
| NCP instance | `eda-system/ncp-clab-3-tier` |
| Remote Write operator | `eda-system/deploy/eda-prw` |
| Kafka exporter operator | `eda-system/deploy/eda-kx` |
| Kafka broker | `eda-telemetry` — `kafka.eda-telemetry.svc.cluster.local:9092` |
| Kafka Console | https://127.0.0.1:9443/core/httpproxy/v1/kafka-console/ |
| Prometheus | `eda-monitoring` — http://127.0.0.1:9090 (optional MAC/IP samples) |
| **InfluxDB** | `eda-monitoring` — http://127.0.0.1:8086 org `eda` user `admin` / `eda-lab-influx` bucket `mac-mobility` |
| Grafana | `open-grafana-windows.ps1` — optional numeric panels |
| MAC history UI | http://127.0.0.1:8765/ — custom app on Redpanda (not Console); `./scripts/run-on-wsl.sh mac-history` |
| Port-forwards | `scripts/lab-port-forwards.ps1 watch-bg` (Windows) |
| CLAB topo | `/home/clab/3-tier-leaf-spine-s_spine/clab-s-spine-spine-leaf-sr-sim-srl.yaml` |

## Where things live (UI vs kubectl vs TSDB)

| What you want | Where to look |
|---------------|----------------|
| Current client endpoints | EDA UI → **Discovered Networks Endpoints** (fabric NS) |
| Client Table in EDB | Queries / `edactl query .namespace.clienttables.networks` |
| Remote Write export rules | `kubectl -n $FABRIC_NS get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com` |
| Kafka export rules | `kubectl -n eda-system get clusterproducer eda-oss-streams` |
| MAC-move **switch time and history** | **InfluxDB** — [ncp-kafka-vs-remote-write.md](ncp-kafka-vs-remote-write.md), UI http://127.0.0.1:8086 |
| MAC attachment history (optional Kafka UI) | MAC history viewer — [mac-history-viewer.md](mac-history-viewer.md) |
| MAC/IP numeric samples | Prometheus — [prometheus-tsdb.md](prometheus-tsdb.md). Not leaf/port history |
| MAC change events (optional raw JSON) | Kafka topics — [kafka-exports.md](kafka-exports.md) |
| **Customer integration** | [customer-integration.md](customer-integration.md) |
| **Attachment verify** | `./scripts/run-on-wsl.sh kafka-verify attachment` |
| **Interpret UIs after spoof** | [ui-interpretation-guide.md](ui-interpretation-guide.md) |
| Platform interface/CPU metrics | `prom.eda.nokia.com` Export CRs in `eda-system` (unrelated) |

## Clients (VLAN 101)

| Container | Leaf | Mgmt IP | Service IP (VLAN 101) |
|-----------|------|---------|------------------------|
| client1 | leaf-1 | 172.55.10.115 | 172.16.101.1/24 |
| client4 | leaf-4 | 172.55.10.118 | 172.16.101.2/24 |

NCP needs **tagged** L2 + **IP** traffic. `lab-configure-clients.sh`:

- Flushes untagged `eth1` (avoids duplicate /24 routes)
- Creates **`eth1.101`** (VLAN 101)
- Pings peer and IRB gateway `172.16.101.254`

**Do not** put service IPs on untagged `eth1` — ping and NCP break.

## Test procedure

**Numbered script order and pass criteria:** [TEST-RUNBOOK.md](TEST-RUNBOOK.md)

## Spoof toggle (automated)

```bash
./scripts/run-on-wsl.sh spoof-status   # 1 — NCP leaf + MAC first
./scripts/run-on-wsl.sh spoof          # move to the other leaf (~13 min with keepalive)
./scripts/run-on-wsl.sh spoof          # run again → move back
```

- **No clab reset** between toggles — the script stops the old client and activates the peer.
- Missing `eth1` → auto `sudo clab deploy -t …` (same topo as recovery below).
- State file: `.lab/spoof-state.env` in the repo (gitignored).
- Manual reset both clients to standby IPs: `./scripts/run-on-wsl.sh clients`

## Recovery (if Kind/CLAB down)

From `eda-branch-lab`:

```bash
./scripts/_wsl_kind_recover.sh
./scripts/_wsl_clab_recover_now.sh
./scripts/_wsl_clab_verify.sh
```

Then this project:

```bash
sudo clab deploy -t /home/clab/3-tier-leaf-spine-s_spine/clab-s-spine-spine-leaf-sr-sim-srl.yaml
./scripts/lab-configure-clients.sh
./scripts/setup.sh
```

## Troubleshooting

| Symptom | Check |
|---------|-------|
| `bash\r: No such file or directory` | Windows CRLF on `/mnt/c` scripts — run `./scripts/fix-crlf.sh` or always use `./scripts/run-on-wsl.sh …` |
| Prometheus UI `NetworkError` on Execute | Port-forward not running — `./scripts/run-on-wsl.sh open` (starts background PF on `0.0.0.0:9090`) |
| NCP `entries:0` / empty Client Table | `docker exec client1 ip -br link` — need `eth1`; run `lab-configure-clients.sh` |
| Client has only `eth0` | Spoof auto-runs `clab deploy`; or manually: `sudo clab deploy …` (no `--reconfigure`) |
| Need to move back to leaf-1 | Run `./scripts/run-on-wsl.sh spoof` again (toggle) |
| Client Table EQL empty | `discover-client-table-path.sh`; path should be `.namespace.clienttables.networks` |
| No export rules in UI | Normal — use `kubectl get destination,export -n $FABRIC_NS` |
| No Prometheus series | CRs in fabric NS not `default`; `eda-prw` logs; wait 30s after NCP rows appear |
| `v1alpha1` rejected on apply | Use `remotewrite.eda.nokia.com/v1` — see [remote-write-exports.md](remote-write-exports.md) |
| `ClientTable not found in eda-system` at NCP start | Transient after CE restart; wait until `Operational` |

## Quick verify

```bash
kubectl -n clab-3-tier-leaf-spine-dcgw get destination.remotewrite.eda.nokia.com,export.remotewrite.eda.nokia.com
kubectl -n eda-system get clusterproducer eda-oss-streams
kubectl -n eda-system exec deploy/eda-toolbox -- edactl query .namespace.clienttables.networks
./scripts/verify-prometheus.sh
./scripts/kafka-verify.sh
./scripts/open-prometheus.sh
```
