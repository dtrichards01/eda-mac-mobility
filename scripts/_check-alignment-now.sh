#!/usr/bin/env bash
set -euo pipefail
FABRIC_NS="${FABRIC_NS:-clab-3-tier-leaf-spine-dcgw}"
MOVE_IP="${MOVE_IP:-172.16.101.1}"
MAC="${MAC:-aa:c1:ab:9b:01:80}"
BROKER="${KAFKA_BROKER:-kafka.eda-telemetry.svc.cluster.local:9092}"

echo "=== edactl NCP row for ${MOVE_IP} ==="
kubectl -n eda-system exec deploy/eda-toolbox -- edactl query -o json \
  ".namespace.clienttables.networks where (.namespace.name = \"${FABRIC_NS}\" and .ip = \"${MOVE_IP}\")" 2>/dev/null \
  | python3 -c "
import json,sys
raw=sys.stdin.read().strip()
if not raw:
    print('  (empty)')
    sys.exit(0)
d=json.loads(raw)
rows=d if isinstance(d,list) else d.get('results') or d.get('items') or []
for r in rows:
    p=r.get('provider-networks') or r.get('normalized') or {}
    print('  node:', p.get('node','?'), ' interface:', p.get('interface','?'))
    print('  mac:', r.get('mac'), ' ip:', r.get('ip'))
    print('  top-level node:', r.get('node'), ' interface:', r.get('interface'))
"

echo
echo "=== Kafka ncp-client-networks — LAST message for MAC (scan last 50) ==="
kubectl -n eda-telemetry exec deploy/kafka -- \
  rpk topic consume ncp-client-networks --num 50 --offset -50 --format '%v' --brokers "${BROKER}" 2>/dev/null \
  | python3 -c "
import json,sys
mac='${MAC}'.lower()
ip='${MOVE_IP}'
dec=json.JSONDecoder()
blob=sys.stdin.read()
idx=0
last=None
while idx < len(blob):
    while idx < len(blob) and blob[idx].isspace():
        idx += 1
    if idx >= len(blob):
        break
    msg, end = dec.raw_decode(blob, idx)
    idx = end
    for ent in msg.get('entries', []):
        keys=ent.get('keys') or {}
        fields=ent.get('fields') or {}
        m=str(keys.get('networks_mac','')).lower()
        i=str(keys.get('networks_ip',''))
        if m != mac and i != ip:
            continue
        pn=fields.get('provider-networks') or fields.get('normalized') or {}
        last=(pn.get('node'), pn.get('interface'), m, i, bool(pn.get('node')))
for row in (last,):
    if not row:
        print('  (no message found)')
    elif not row[4]:
        print('  keys only (delete/tombstone?) — no provider-networks in fields')
        print('  mac:', row[2], ' ip:', row[3])
    else:
        print('  node:', row[0], ' interface:', row[1])
        print('  mac:', row[2], ' ip:', row[3])
"

echo
echo "=== client containers ==="
for c in client1 client4; do
  ip=$(docker exec "$c" ip -4 -o addr show eth1.101 2>/dev/null | awk '{print $4}' | cut -d/ -f1 || echo '-')
  echo "  $c vlan101=$ip"
done
