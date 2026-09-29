#!/usr/bin/env python3
"""Poll NCP Client Table (EDB JSON) and emit per-leaf MAC presence + move events."""
from __future__ import annotations

import json
import os
import re
import subprocess
import time
import urllib.error
import urllib.request

from prometheus_client import CollectorRegistry, Gauge, push_to_gateway, pushadd_to_gateway

PUSHGATEWAY = os.environ.get("PUSHGATEWAY_URL", "localhost:9091")
POLL_INTERVAL = int(os.environ.get("POLL_INTERVAL", "30"))
STATE_FILE = os.environ.get("STATE_FILE", "/tmp/mac-attachment-state.json")
JOB_NAME = os.environ.get("PUSHGATEWAY_JOB", "mac-move-correlator")
STATE_JOB = f"{JOB_NAME}-state"
MOVES_JOB = f"{JOB_NAME}-moves"
FABRIC_NS = os.environ.get("FABRIC_NS", "clab-3-tier-leaf-spine-dcgw")
TOOLBOX_NS = os.environ.get("TOOLBOX_NS", "eda-system")
TOOLBOX_LABEL = os.environ.get("TOOLBOX_LABEL", "eda.nokia.com/app=eda-toolbox")
NCP_EQL = ".namespace.clienttables.networks"
MAC_RE = re.compile(r"\b([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5})\b")
# Numeric state for Grafana state-timeline (1=leaf-1 green, 2=leaf-4 yellow, …).
NODE_STATE: dict[str, int] = {
    "leaf-1": 1,
    "leaf-4": 2,
    "leaf-2": 3,
    "leaf-3": 4,
}


def normalize_mac(mac: str) -> str:
    return mac.lower().replace("-", ":")


def get_toolbox_pod() -> str:
    cmd = [
        "kubectl",
        "-n",
        TOOLBOX_NS,
        "get",
        "pods",
        "-l",
        TOOLBOX_LABEL,
        "-o",
        "jsonpath={.items[0].metadata.name}",
    ]
    pod = subprocess.check_output(cmd, text=True, stderr=subprocess.STDOUT, timeout=30).strip()
    if not pod:
        raise RuntimeError(f"no toolbox pod for label {TOOLBOX_LABEL}")
    return pod


def kubectl_edactl_json(query: str) -> list[dict]:
    pod = get_toolbox_pod()
    cmd = [
        "kubectl",
        "-n",
        TOOLBOX_NS,
        "exec",
        pod,
        "--",
        "edactl",
        "query",
        "-o",
        "json",
        query,
    ]
    raw = subprocess.check_output(cmd, text=True, stderr=subprocess.STDOUT, timeout=120)
    data = json.loads(raw)
    if isinstance(data, list):
        return data
    if isinstance(data, dict):
        return data.get("results") or data.get("items") or []
    return []


def attachment_from_ncp_row(row: dict) -> dict[str, str] | None:
    if row.get(".namespace.name") != FABRIC_NS:
        return None
    mac_raw = row.get("mac", "")
    if not mac_raw or not MAC_RE.fullmatch(mac_raw):
        mac_match = MAC_RE.search(str(mac_raw))
        if not mac_match:
            return None
        mac_raw = mac_match.group(1)
    mac = normalize_mac(mac_raw)
    provider = row.get("provider-networks") or row.get("normalized") or {}
    node = str(provider.get("node", ""))
    interface = str(provider.get("interface", ""))
    if not node.startswith("leaf-") or not interface:
        return None
    return {
        "mac": mac,
        "node": node,
        "interface": interface,
        "bridge_domain": str(row.get("bridgeDomain", "")),
        "ip": str(row.get("ip", "")),
        "source": "ncp-edb",
    }


def parse_ncp_table(rows: list[dict]) -> dict[str, dict[str, str]]:
    attachments: dict[str, dict[str, str]] = {}
    for row in rows:
        att = attachment_from_ncp_row(row)
        if att:
            attachments[att["mac"]] = att
    return attachments


def collect_attachments() -> dict[str, dict[str, str]] | None:
    rows = kubectl_edactl_json(NCP_EQL)
    attachments = parse_ncp_table(rows)
    if not attachments:
        print(f"WARN: NCP returned 0 attachments in {FABRIC_NS} — skipping push/state update")
        return None
    return attachments


def load_state() -> dict[str, dict[str, str]]:
    if not os.path.exists(STATE_FILE):
        return {}
    with open(STATE_FILE, encoding="utf-8") as fh:
        return json.load(fh)


def save_state(state: dict[str, dict[str, str]]) -> None:
    parent = os.path.dirname(STATE_FILE)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(STATE_FILE, "w", encoding="utf-8") as fh:
        json.dump(state, fh, indent=2, sort_keys=True)


def attachment_signature(att: dict[str, str]) -> str:
    return "|".join(
        [
            att.get("node", ""),
            att.get("interface", ""),
            att.get("bridge_domain", ""),
            att.get("ip", ""),
        ]
    )


def detect_moves(
    previous: dict[str, dict[str, str]], current: dict[str, dict[str, str]]
) -> list[dict[str, str]]:
    moves: list[dict[str, str]] = []
    for mac, new_att in current.items():
        old_att = previous.get(mac)
        if not old_att:
            continue
        if attachment_signature(old_att) == attachment_signature(new_att):
            continue
        if old_att.get("node") == new_att.get("node"):
            continue
        moves.append(
            {
                "mac": mac,
                "from_node": old_att.get("node", ""),
                "to_node": new_att.get("node", ""),
                "from_interface": old_att.get("interface", ""),
                "to_interface": new_att.get("interface", ""),
                "bridge_domain": new_att.get("bridge_domain", ""),
                "ip": new_att.get("ip", ""),
            }
        )
    return moves


def delete_pushgateway_job(job: str) -> None:
    url = f"http://{PUSHGATEWAY}/metrics/job/{job}"
    req = urllib.request.Request(url, method="DELETE")
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            resp.read()
    except urllib.error.HTTPError as exc:
        if exc.code != 404:
            raise


def push_presence_metrics(attachments: dict[str, dict[str, str]]) -> None:
    registry = CollectorRegistry()
    on_leaf = Gauge(
        "mac_on_leaf",
        "MAC learnt on leaf (NCP attachment; one active node per MAC)",
        ["mac", "node", "bridge_domain"],
        registry=registry,
    )
    state = Gauge(
        "mac_attachment_state",
        "NCP attachment encoded for Grafana timeline (1=leaf-1, 2=leaf-4); one series per MAC",
        ["mac", "bridge_domain"],
        registry=registry,
    )
    detail = Gauge(
        "mac_attachment_current",
        "Current NCP MAC attachment detail",
        ["mac", "node", "interface", "bridge_domain", "ip"],
        registry=registry,
    )
    for att in attachments.values():
        mac = att["mac"]
        node = att.get("node", "")
        bridge = att.get("bridge_domain", "")
        node_code = NODE_STATE.get(node, 0)
        on_leaf.labels(mac=mac, node=node, bridge_domain=bridge).set(1)
        state.labels(mac=mac, bridge_domain=bridge).set(node_code)
        detail.labels(
            mac=mac,
            node=node,
            interface=att.get("interface", ""),
            bridge_domain=bridge,
            ip=att.get("ip", ""),
        ).set(1)
    # PUT replaces the job metrics atomically — do not DELETE first (scrapes can land in the gap).
    push_to_gateway(PUSHGATEWAY, job=STATE_JOB, registry=registry)


def push_moves(moves: list[dict[str, str]]) -> None:
    if not moves:
        return
    registry = CollectorRegistry()
    for move in moves:
        g = Gauge(
            "mac_move",
            "MAC attachment changed between poll intervals",
            [
                "mac",
                "from_node",
                "to_node",
                "from_interface",
                "to_interface",
                "bridge_domain",
                "ip",
            ],
            registry=registry,
        )
        g.labels(
            mac=move["mac"],
            from_node=move.get("from_node", ""),
            to_node=move.get("to_node", ""),
            from_interface=move.get("from_interface", ""),
            to_interface=move.get("to_interface", ""),
            bridge_domain=move.get("bridge_domain", ""),
            ip=move.get("ip", ""),
        ).set(int(time.time()))
    pushadd_to_gateway(PUSHGATEWAY, job=MOVES_JOB, registry=registry)
    print(f"pushed {len(moves)} mac_move event(s) to pushgateway")


def main() -> None:
    print(
        f"correlator-ncp: fabric={FABRIC_NS} pushgateway={PUSHGATEWAY} "
        f"interval={POLL_INTERVAL}s"
    )
    state = load_state()
    while True:
        try:
            current = collect_attachments()
            if current is None:
                time.sleep(POLL_INTERVAL)
                continue
            moves = detect_moves(state, current)
            if moves:
                for move in moves:
                    print(
                        "MOVE",
                        move["mac"],
                        f"{move['from_node']}/{move['from_interface']}",
                        "->",
                        f"{move['to_node']}/{move['to_interface']}",
                        f"ip={move.get('ip', '')}",
                    )
                push_moves(moves)
            push_presence_metrics(current)
            save_state(current)
            for mac, att in sorted(current.items()):
                print(
                    f"  {mac} @ {att.get('node')}/{att.get('interface')} "
                    f"bd={att.get('bridge_domain')} ip={att.get('ip', '')}"
                )
            print(f"tracked {len(current)} NCP attachment(s)")
        except Exception as exc:  # noqa: BLE001
            import traceback

            print(f"ERROR: {exc}")
            traceback.print_exc()
        time.sleep(POLL_INTERVAL)


if __name__ == "__main__":
    main()
