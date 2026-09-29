#!/usr/bin/env bash
# Show authoritative NCP attachment + Kafka switchover timeline for MOVE_IP / MAC.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/source-lab-lib.sh"

BROKER="${KAFKA_BROKER:-kafka.eda-telemetry.svc.cluster.local:9092}"
KAFKA_SCAN="${KAFKA_SCAN:-200}"
MOVE_IP="${MOVE_IP:-172.16.101.1}"
MAC="${VERIFY_MAC:-}"
if [[ -z "${MAC}" ]]; then
  MAC="$(lab_query_ncp_mac_for_ip "${MOVE_IP}" 2>/dev/null || true)"
fi
if [[ -z "${MAC}" ]]; then
  active="$(lab_detect_active_leaf)"
  MAC="$(lab_get_mac "$(lab_client_for_leaf "${active}")" 2>/dev/null || true)"
fi
MAC_LC="$(echo "${MAC}" | tr '[:upper:]' '[:lower:]')"

echo "=== Attachment alignment check ==="
echo "MOVE_IP: ${MOVE_IP}  MAC: ${MAC_LC:-unknown}"
echo

echo "--- NCP (edactl) — current attachment (authoritative) ---"
ncp_leaf="$(lab_query_ncp_leaf_for_ip "${MOVE_IP}" 2>/dev/null || echo unknown)"
echo "NCP leaf: ${ncp_leaf}"
POD="$(lab_toolbox_pod)"
if [[ -n "${POD}" ]]; then
  kubectl -n eda-system exec "${POD}" -- edactl query -o json \
    ".namespace.clienttables.networks where (.namespace.name = \"${FABRIC_NS}\" and .ip = \"${MOVE_IP}\")" 2>/dev/null \
    | python3 -c "
import json,sys
raw=sys.stdin.read().strip()
if not raw: sys.exit(0)
d=json.loads(raw)
rows=d if isinstance(d,list) else d.get('results') or d.get('items') or []
for r in rows:
    p=r.get('provider-networks') or r.get('normalized') or {}
    print('  node:', p.get('node','?'), '  interface:', p.get('interface','?'))
    print('  mac:', r.get('mac','?'), '  ip:', r.get('ip','?'))
" || true
fi
echo

echo "--- Kafka ncp-client-networks — LATEST + switchover timeline (last ${KAFKA_SCAN} messages) ---"
kubectl -n eda-telemetry exec deploy/kafka -- \
  rpk topic consume ncp-client-networks --num "${KAFKA_SCAN}" --offset "-${KAFKA_SCAN}" \
  --format '%v' --brokers "${BROKER}" 2>/dev/null \
  | VERIFY_MAC="${MAC_LC}" MOVE_IP="${MOVE_IP}" python3 -c "
import json, os, sys

mac = os.environ.get('VERIFY_MAC', '').lower()
ip = os.environ['MOVE_IP']

def iter_json_objects(blob):
    dec = json.JSONDecoder()
    idx = 0
    while idx < len(blob):
        while idx < len(blob) and blob[idx].isspace():
            idx += 1
        if idx >= len(blob):
            break
        obj, end = dec.raw_decode(blob, idx)
        yield obj
        idx = end

def iter_entries(msg):
    if isinstance(msg, dict) and msg.get('entries'):
        for ent in msg['entries']:
            yield ent.get('keys') or {}, ent.get('fields') or {}
        return
    yield msg.get('keys') or {}, msg.get('fields') or msg

events = []
for msg in iter_json_objects(sys.stdin.read()):
    for keys, fields in iter_entries(msg):
        ip_f = str(keys.get('networks_ip') or keys.get('ip') or '')
        mac_f = str(keys.get('networks_mac') or keys.get('mac') or '').lower()
        if ip_f != ip and mac_f != mac:
            continue
        pn = fields.get('provider-networks') or fields.get('normalized') or {}
        node = pn.get('node')
        iface = pn.get('interface')
        if node:
            events.append((node, iface, 'attachment'))
        elif mac_f == mac or ip_f == ip:
            events.append((None, None, 'keys-only (no provider-networks in payload)'))

if not events:
    print('  (no messages for this MAC/IP in scan window)')
    sys.exit(0)

last = next((e for e in reversed(events) if e[0]), None)
if last:
    print(f'  LATEST: node={last[0]}  interface={last[1]}')
else:
    print('  LATEST: (no attachment fields in recent messages — check NCP edactl above)')

# Collapse consecutive same-node attachment events into switchover steps
steps = []
prev_node = None
for node, iface, kind in events:
    if kind != 'attachment':
        continue
    if node == prev_node:
        continue
    steps.append((node, iface))
    prev_node = node

if len(steps) <= 1:
    print(f'  SWITCHOVERS in window: {len(steps)} distinct attachment (no flip in last messages)')
else:
    print(f'  SWITCHOVERS in window ({len(steps)} attachment changes, topic order):')
    for i, (node, iface) in enumerate(steps, 1):
        arrow = '  -> ' if i > 1 else '      '
        print(f'    {i}.{arrow}{node} / {iface}')
    if steps[-1][0] != (last[0] if last else None):
        print('  NOTE: timeline ends before LATEST — increase KAFKA_SCAN if needed')

print('  (Kafka is onChange history, not current state — compare LATEST to NCP edactl)')
" || echo "  (kafka consume failed)"
echo

echo "--- Correlator / Grafana (mac_on_leaf) — if ENABLE_CORRELATOR=1 ---"
"${SCRIPT_DIR}/prometheus-pf.sh" start >/dev/null 2>&1 || true
curl -sf "http://127.0.0.1:9090/api/v1/query" \
  --data-urlencode "query=max by (node, interface) (mac_attachment_current{mac=~\"(?i)${MAC_LC}\"})" 2>/dev/null \
  | python3 -c "
import json,sys
try:
    r=json.load(sys.stdin)['data']['result']
except Exception:
    r=[]
if not r:
    print('  (no mac_attachment_current — run: ENABLE_CORRELATOR=1 ./scripts/setup.sh)')
else:
    for s in r:
        m=s['metric']
        print(f'  Grafana current: node={m.get(\"node\",\"?\")} interface={m.get(\"interface\",\"?\")}')
" || echo "  (Prometheus PF not available — ./scripts/run-on-wsl.sh open)"
echo

echo "--- Kafka srl-mac-table (type=learnt only, supplementary) ---"
kubectl -n eda-telemetry exec deploy/kafka -- \
  rpk topic consume srl-mac-table --num 30 --offset -30 --format '%v' --brokers "${BROKER}" 2>/dev/null \
  | VERIFY_MAC="${MAC_LC}" python3 -c "
import json, os, sys
mac = os.environ.get('VERIFY_MAC', '').lower()
seen=set()
dec=json.JSONDecoder(); blob=sys.stdin.read(); idx=0
while idx < len(blob):
    while idx < len(blob) and blob[idx].isspace(): idx += 1
    if idx >= len(blob): break
    msg, end = dec.raw_decode(blob, idx); idx = end
    entries = msg.get('entries') or [{'keys': msg.get('keys') or {}, 'fields': msg.get('fields') or msg}]
    for ent in entries:
        keys, fields = ent.get('keys') or {}, ent.get('fields') or {}
        if str(fields.get('type','')).lower() != 'learnt': continue
        addr=str(keys.get('mac_address') or '').lower()
        if mac and addr != mac: continue
        node=str(keys.get('node_name') or '?')
        dest=str(fields.get('destination','?'))
        key=(node,dest,addr)
        if key in seen: continue
        seen.add(key)
        print(f'  learnt  node={node}  destination={dest}  mac={addr}')
if not seen:
    print('  (no learnt rows for this MAC in last 30 messages)')
" || echo "  (kafka consume failed)"
echo
echo "--- Prometheus srl_mac_table — NOT for attachment (EVPN ghosts) ---"
