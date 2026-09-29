# Install InfluxDB and the EDA InfluxDB app

Step-by-step for WSL **#3** (`kind-eda-demo-wsl2`, fabric namespace `clab-3-tier-leaf-spine-dcgw`). Validated **2026-09-28** on EDA **26.8.1**.

This installs two different things:

| Piece | What it is | Where it runs |
|-------|------------|----------------|
| **InfluxDB OSS 2.7** | The database and UI. Free, MIT license. | Namespace `eda-monitoring` |
| **InfluxDB Exporter** | The EDA Store app `influxdb.eda.nokia.com` v7.0.0. Writes EDB rows into that database. | Namespace `eda-system` |

The Store app does **not** install InfluxDB. You deploy the database first, then the app, then point the app at the database.

OSS **2.7** is the edition this app can use. The `Server` resource speaks the v2 API: organization, bucket, and a token. InfluxDB 3 Core is also free, but that API does not match the app.

## Lab values

| Item | Value |
|------|--------|
| InfluxDB URL inside the cluster | `http://influxdb.eda-monitoring.svc.cluster.local:8086` |
| UI from the laptop | http://127.0.0.1:8086 |
| Organization | `eda` |
| Bucket | `mac-mobility` |
| User / password | `admin` / `eda-lab-influx` |
| API token | `eda-mac-mobility-lab-token` |
| Server CR | `influx` in `clab-3-tier-leaf-spine-dcgw` |
| Export CR | `ncp-client-networks` in the same namespace |
| Query path | `.clienttables.networks` (no `.namespace` prefix on a namespaced Export) |

These are lab credentials, already set in the manifests. The token in the database pod and the token in the Kubernetes Secret must be the same string.

## Shortcut

From the Containerlab WSL distro, after the manifests in this repo are present:

```bash
cd /mnt/c/Users/darrenri/Projects/eda-mac-mobility
sed 's/\r$//' scripts/setup-influx.sh > /tmp/setup-influx.sh
bash /tmp/setup-influx.sh
```

`scripts/setup-influx.sh` runs the steps below in order. The rest of this page is that same procedure, one step at a time.

Run every `kubectl` command in WSL with context `kind-eda-demo-wsl2`.

## 1. Deploy InfluxDB OSS 2.7

Manifests: `manifests/influxdb/`.

The deployment creates:

- PVC `influxdb-data` (2Gi) and `influxdb-config` (100Mi) on the default StorageClass
- Deployment `influxdb` using image `influxdb:2.7` (lab pulled **2.7.12**)
- Service `influxdb` on port **8086**
- First-boot setup: org `eda`, bucket `mac-mobility`, user `admin`, admin token `eda-mac-mobility-lab-token`, retention 30 days

```bash
kubectl config use-context kind-eda-demo-wsl2
kubectl apply -k manifests/influxdb/
kubectl -n eda-monitoring rollout status deploy/influxdb --timeout=300s
```

Check:

```bash
kubectl -n eda-monitoring get deploy/influxdb svc/influxdb pvc/influxdb-data pvc/influxdb-config
```

`deploy/influxdb` should be `1/1`. Both PVCs should be `Bound`.

## 2. Install the EDA InfluxDB Exporter app

Manifest: `manifests/influx-export/app-installer.yaml`.

No new secret is required for this step. Catalog `eda-catalog-builtin-apps` is already enabled on this cluster and can pull the app.

```bash
kubectl apply -f manifests/influx-export/app-installer.yaml
```

That AppInstaller is:

```yaml
apiVersion: appstore.eda.nokia.com/v1
kind: AppInstaller
metadata:
  name: influxdbexporter-nokia-install
  namespace: eda-system
spec:
  operation: install
  apps:
    - appId: influxdb.eda.nokia.com
      catalog: eda-catalog-builtin-apps
      version:
        type: semver
        value: v7.0.0
```

Wait until the CRD exists and the deployment is ready. Image pull can take a few minutes.

```bash
kubectl get crd servers.influxdb.eda.nokia.com
kubectl -n eda-system rollout status deploy/eda-influxdb-exporter --timeout=180s
kubectl -n eda-system get appinstaller influxdbexporter-nokia-install
```

Pass looks like:

| Check | Expected |
|-------|----------|
| CRD `servers.influxdb.eda.nokia.com` | Present |
| `deploy/eda-influxdb-exporter` | `1/1` Available |
| AppInstaller `RESULT` | `Completed` |

If the CRD never appears:

```bash
kubectl -n eda-system get workflows.core.eda.nokia.com
```

## 3. Create the API token Secret

This secret is **not** for the Store install. It is the InfluxDB write token the exporter uses after the app is up.

Manifest: `manifests/influx-export/secret.yaml`. It must live in the **fabric** namespace, next to the Server resource. The key name is `token`.

```bash
kubectl apply -f manifests/influx-export/secret.yaml
```

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: influx-token
  namespace: clab-3-tier-leaf-spine-dcgw
stringData:
  token: eda-mac-mobility-lab-token
```

## 4. Create the Server resource and wait until it is connected

Manifest: `manifests/influx-export/server.yaml`.

Apply the Server **before** the Export. If both are created in the same second, the exporter logs `unknown server` and drops the first batch.

```bash
kubectl apply -f manifests/influx-export/server.yaml
kubectl -n clab-3-tier-leaf-spine-dcgw get server.influxdb.eda.nokia.com influx -o yaml
```

Wait until `status.connected` is `true`. On this lab that happened within a second of the Server being created. `status.error` should be empty. The exporter health-checks `http://influxdb.eda-monitoring.svc.cluster.local:8086/health`.

## 5. Export the NCP Client Table

Manifest: `manifests/influx-export/export.yaml`.

```bash
kubectl apply -f manifests/influx-export/export.yaml
```

```yaml
apiVersion: influxdb.eda.nokia.com/v1alpha1
kind: Export
metadata:
  name: ncp-client-networks
  namespace: clab-3-tier-leaf-spine-dcgw
spec:
  description: NCP Client Table attachment history
  enabled: true
  exports:
    query:
      - path: .clienttables.networks
        mode: both
        period: 60s
  servers:
    - name: influx
      bucket: mac-mobility
```

`mode: both` means write on each EDB change and also every 60 seconds, so you can confirm the pipe without waiting for the next spoof. A namespaced Export path does **not** include `.namespace`.

The first periodic sample can take up to `flushTimer` (10s) after the 60s period. The initial on-change sync is dropped if the Server was not connected yet; the next period still writes.

## 6. Open the UI

From Windows (starts the forward and opens the browser):

```powershell
.\scripts\open-influxdb-windows.ps1
```

That uses `scripts/lab-port-forwards.ps1` and the `influxdb` entry in `scripts/port-forwards.json`. The same forward is included when you run `.\scripts\lab-port-forwards.ps1 watch-bg`.

From WSL:

```bash
./scripts/run-on-wsl.sh influx
```

Background only, without blocking the terminal: `./scripts/run-on-wsl.sh ix-pf start`

Open **http://127.0.0.1:8086**.

Sign in with organization `eda`, user `admin`, password `eda-lab-influx`.

In **Data Explorer**:

1. Bucket `mac-mobility`
2. Measurement `namespace_clienttables_networks`
3. Filter the field `normalized_node` or `normalized_interface`

MAC and IP are **tags** (`networks_mac`, `networks_ip`). Leaf and port are **fields**.

## 7. Confirm a point from the CLI

```bash
sed 's/\r$//' scripts/query-influx-ncp.sh > /tmp/query-influx-ncp.sh
bash /tmp/query-influx-ncp.sh
```

The Flux query is `scripts/influx-query-ncp.flux`. A good result looks like the 2026-09-28 check (service IP still on leaf-4):

| Tag or field | Value |
|--------------|--------|
| `networks_mac` | `aa:c1:ab:9b:01:80` |
| `networks_ip` | `172.16.101.1` |
| `normalized_node` | `leaf-4` |
| `normalized_interface` | `ethernet-1-5` |
| `provider-networks_node` | `leaf-4` |
| `provider-networks_interface` | `ethernet-1-5` |

Exporter logs, if you need them:

```bash
kubectl -n eda-system logs deploy/eda-influxdb-exporter --tail=50
```

A healthy write shows `data-points-written-count` greater than 0 and `data-points-written-failed` at 0.

## Files

| Path | Role |
|------|------|
| `manifests/influxdb/` | Database, service, PVCs |
| `manifests/influx-export/app-installer.yaml` | Store app install only |
| `manifests/influx-export/secret.yaml` | API token for the Server CR |
| `manifests/influx-export/server.yaml` | Connection to InfluxDB |
| `manifests/influx-export/export.yaml` | NCP Client Table export |
| `scripts/setup-influx.sh` | Steps 1–5 in order |
| `scripts/query-influx-ncp.sh` | Read back leaf and port |
| `scripts/port-forwards.json` | UI on port 8086 (`id: influxdb`) |
| `scripts/open-influxdb-windows.ps1` | Start the forward and open the UI |
| `scripts/open-influxdb.sh` | WSL port-forward (`run-on-wsl.sh influx`) |
