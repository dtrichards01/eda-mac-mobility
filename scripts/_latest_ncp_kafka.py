#!/usr/bin/env python3
import json, subprocess, sys

mac = sys.argv[1] if len(sys.argv) > 1 else "aa:c1:ab:9b:01:80"
ip = sys.argv[2] if len(sys.argv) > 2 else "172.16.101.1"
broker = "kafka.eda-telemetry.svc.cluster.local:9092"

out = subprocess.check_output(
    [
        "kubectl", "-n", "eda-telemetry", "exec", "deploy/kafka", "--",
        "rpk", "topic", "consume", "ncp-client-networks",
        "--num", "100", "--offset", "-100", "--format", "%v",
        "--brokers", broker,
    ],
    stderr=subprocess.DEVNULL,
)
dec = json.JSONDecoder()
idx = 0
blob = out.decode()
matches = []
while idx < len(blob):
    while idx < len(blob) and blob[idx].isspace():
        idx += 1
    if idx >= len(blob):
        break
    msg, end = dec.raw_decode(blob, idx)
    idx = end
    for ent in msg.get("entries", []):
        keys = ent.get("keys") or {}
        fields = ent.get("fields") or {}
        m = str(keys.get("networks_mac", "")).lower()
        i = str(keys.get("networks_ip", ""))
        if m != mac.lower() and i != ip:
            continue
        pn = fields.get("provider-networks") or fields.get("normalized") or {}
        matches.append({
            "node": pn.get("node"),
            "interface": pn.get("interface"),
            "has_pn": bool(pn.get("node")),
            "keys_only": not fields,
        })

print(f"Found {len(matches)} kafka entries for {ip} / {mac} in last 100 messages")
for i, m in enumerate(matches[-5:], start=max(1, len(matches) - 4)):
    print(f"  [{i}] node={m['node']!r} interface={m['interface']!r} has_pn={m['has_pn']} keys_only={m['keys_only']}")
if matches:
    last = matches[-1]
    print(f"LATEST: node={last['node']} (has provider-networks={last['has_pn']})")
