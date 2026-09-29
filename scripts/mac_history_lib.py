#!/usr/bin/env python3
"""Parse NCP Kafka attachment history and current NCP state (lab library)."""
from __future__ import annotations

import json
import os
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from typing import Any, Iterator

MAC_RE = re.compile(r"\b([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){5})\b", re.I)

KUBECTL_CONTEXT = os.environ.get("KUBECTL_CONTEXT", "kind-eda-demo-wsl2")
KAFKA_NS = os.environ.get("KAFKA_NS", "eda-telemetry")
KAFKA_BROKER = os.environ.get("KAFKA_BROKER", "kafka.eda-telemetry.svc.cluster.local:9092")
KAFKA_TOPIC = os.environ.get("KAFKA_TOPIC", "ncp-client-networks")
KAFKA_SCAN = int(os.environ.get("KAFKA_SCAN", "100"))
_KAFKA_CACHE: dict[int, tuple[float, str]] = {}
_KAFKA_CACHE_TTL = int(os.environ.get("KAFKA_CACHE_TTL", "45"))
FABRIC_NS = os.environ.get("FABRIC_NS", "clab-3-tier-leaf-spine-dcgw")
TOOLBOX_NS = os.environ.get("TOOLBOX_NS", "eda-system")
TOOLBOX_LABEL = os.environ.get("TOOLBOX_LABEL", "eda.nokia.com/app=eda-toolbox")


def normalize_mac(mac: str) -> str:
    return mac.lower().replace("-", ":")


def iter_json_objects(blob: str) -> Iterator[dict[str, Any]]:
    dec = json.JSONDecoder()
    idx = 0
    while idx < len(blob):
        while idx < len(blob) and blob[idx].isspace():
            idx += 1
        if idx >= len(blob):
            break
        obj, end = dec.raw_decode(blob, idx)
        if isinstance(obj, dict):
            yield obj
        idx = end


def iter_entries(msg: dict[str, Any]) -> Iterator[tuple[dict[str, Any], dict[str, Any]]]:
    if msg.get("entries"):
        for ent in msg["entries"]:
            yield ent.get("keys") or {}, ent.get("fields") or {}
        return
    yield msg.get("keys") or {}, msg.get("fields") or msg


def ts_to_iso(ts_ms: int | float | None) -> str | None:
    if ts_ms is None:
        return None
    try:
        sec = float(ts_ms) / 1000.0 if float(ts_ms) > 1e12 else float(ts_ms)
        return datetime.fromtimestamp(sec, tz=timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")
    except (TypeError, ValueError, OSError):
        return None


def kubectl_json(cmd: list[str], timeout: int = 120) -> Any:
    full = ["kubectl", "--context", KUBECTL_CONTEXT, *cmd]
    raw = subprocess.check_output(full, text=True, stderr=subprocess.STDOUT, timeout=timeout)
    return json.loads(raw) if raw.strip() else None


def get_toolbox_pod() -> str:
    raw = subprocess.check_output(
        [
            "kubectl",
            "--context",
            KUBECTL_CONTEXT,
            "-n",
            TOOLBOX_NS,
            "get",
            "pods",
            "-l",
            TOOLBOX_LABEL,
            "-o",
            "jsonpath={.items[0].metadata.name}",
        ],
        text=True,
        stderr=subprocess.STDOUT,
        timeout=30,
    ).strip()
    if not raw:
        raise RuntimeError(f"no toolbox pod for label {TOOLBOX_LABEL}")
    return raw


def query_ncp_rows(ip: str | None = None, mac: str | None = None) -> list[dict[str, Any]]:
    # EQL filter by .mac alone often fails; fetch fabric rows and filter in Python.
    query = f'.namespace.clienttables.networks where (.namespace.name = "{FABRIC_NS}")'
    mac_lc = normalize_mac(mac) if mac else None
    pod = get_toolbox_pod()
    raw = subprocess.check_output(
        [
            "kubectl",
            "--context",
            KUBECTL_CONTEXT,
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
        ],
        text=True,
        stderr=subprocess.STDOUT,
        timeout=120,
    )
    data = json.loads(raw)
    if isinstance(data, list):
        rows = data
    elif isinstance(data, dict):
        rows = data.get("results") or data.get("items") or []
    else:
        rows = []
    filtered: list[dict[str, Any]] = []
    for row in rows:
        row_ip = str(row.get("ip", ""))
        row_mac = normalize_mac(str(row.get("mac", ""))) if row.get("mac") else ""
        if ip and row_ip != ip:
            continue
        if mac_lc and row_mac != mac_lc:
            continue
        if ip or mac_lc:
            filtered.append(row)
    return filtered if (ip or mac_lc) else rows


def ncp_row_to_attachment(row: dict[str, Any]) -> dict[str, Any] | None:
    mac_raw = str(row.get("mac", ""))
    if not MAC_RE.search(mac_raw):
        return None
    mac = normalize_mac(MAC_RE.search(mac_raw).group(1))  # type: ignore[union-attr]
    provider = row.get("provider-networks") or row.get("normalized") or {}
    node = str(provider.get("node", ""))
    iface = str(provider.get("interface", ""))
    return {
        "mac": mac,
        "ip": str(row.get("ip", "")),
        "bridge_domain": str(row.get("bridgeDomain", "")),
        "node": node or None,
        "interface": iface or None,
        "source": "ncp-edactl",
    }


def fetch_kafka_raw(scan: int | None = None) -> str:
    n = scan or KAFKA_SCAN
    now = time.time()
    cached = _KAFKA_CACHE.get(n)
    if cached and now - cached[0] < _KAFKA_CACHE_TTL:
        return cached[1]
    raw = subprocess.check_output(
        [
            "kubectl",
            "--context",
            KUBECTL_CONTEXT,
            "-n",
            KAFKA_NS,
            "exec",
            "deploy/kafka",
            "--",
            "rpk",
            "topic",
            "consume",
            KAFKA_TOPIC,
            "--num",
            str(n),
            "--offset",
            f"-{n}",
            "--format",
            "json",
            "--brokers",
            KAFKA_BROKER,
        ],
        text=True,
        stderr=subprocess.DEVNULL,
        timeout=90,
    )
    _KAFKA_CACHE[n] = (now, raw)
    return raw


def _kafka_records_from_blob(blob: str) -> list[tuple[int | None, dict[str, Any]]]:
    """rpk --format json emits pretty-printed JSON objects (not NDJSON)."""
    records: list[tuple[int | None, dict[str, Any]]] = []
    for rec in iter_json_objects(blob):
        if rec.get("topic") and "value" in rec:
            ts_ms = rec.get("timestamp")
            val_raw = rec.get("value")
        else:
            ts_ms = rec.get("timestamp")
            val_raw = rec
        if isinstance(val_raw, str):
            try:
                payload = json.loads(val_raw)
            except json.JSONDecodeError:
                continue
        elif isinstance(val_raw, dict):
            payload = val_raw
        else:
            continue
        records.append((ts_ms, payload))
    return records


def parse_kafka_stream(
    blob: str,
    mac: str | None = None,
    ip: str | None = None,
) -> list[dict[str, Any]]:
    mac_lc = normalize_mac(mac) if mac else None
    events: list[dict[str, Any]] = []
    for ts_ms, payload in _kafka_records_from_blob(blob):
        for keys, fields in iter_entries(payload):
            ip_f = str(keys.get("networks_ip") or keys.get("ip") or "")
            mac_f = str(keys.get("networks_mac") or keys.get("mac") or "")
            mac_norm = normalize_mac(mac_f) if mac_f else ""
            if mac_lc and mac_norm != mac_lc and (not ip or ip_f != ip):
                continue
            if ip and ip_f != ip and (not mac_lc or mac_norm != mac_lc):
                continue
            if not mac_lc and not ip:
                continue
            pn = fields.get("provider-networks") or fields.get("normalized") or {}
            node = pn.get("node")
            iface = pn.get("interface")
            kind = "attachment" if node else "keys-only"
            events.append(
                {
                    "ts_ms": ts_ms,
                    "time": ts_to_iso(ts_ms),
                    "mac": mac_norm or mac_lc,
                    "ip": ip_f,
                    "bridge_domain": str(keys.get("networks_bridgeDomain") or ""),
                    "node": node,
                    "interface": iface,
                    "kind": kind,
                }
            )
    return events


def collapse_switchovers(events: list[dict[str, Any]]) -> list[dict[str, Any]]:
    steps: list[dict[str, Any]] = []
    prev_node: str | None = None
    for ev in events:
        if ev.get("kind") != "attachment":
            continue
        node = ev.get("node")
        if not node or node == prev_node:
            continue
        from_node = prev_node
        steps.append(
            {
                "time": ev.get("time"),
                "ts_ms": ev.get("ts_ms"),
                "node": node,
                "interface": ev.get("interface"),
                "from_node": from_node,
                "mac": ev.get("mac"),
                "ip": ev.get("ip"),
            }
        )
        prev_node = node
    return steps


def build_history(mac: str | None = None, ip: str | None = None, scan: int | None = None) -> dict[str, Any]:
    mac_in = normalize_mac(mac) if mac else None
    scan_n = scan or KAFKA_SCAN
    with ThreadPoolExecutor(max_workers=2) as pool:
        ncp_future = pool.submit(query_ncp_rows, ip=ip, mac=mac_in)
        kafka_future = pool.submit(fetch_kafka_raw, scan_n)
        ncp_rows = ncp_future.result()
        raw = kafka_future.result()
    ncp_current = None
    for row in ncp_rows:
        att = ncp_row_to_attachment(row)
        if att:
            ncp_current = att
            if not mac_in:
                mac_in = att["mac"]
            if not ip:
                ip = att.get("ip") or ip
            break
    events = parse_kafka_stream(raw, mac=mac_in, ip=ip)
    attachments = [e for e in events if e.get("kind") == "attachment" and e.get("node")]
    latest = attachments[-1] if attachments else None
    switchovers = collapse_switchovers(events)

    return {
        "mac": mac_in,
        "ip": ip,
        "fabric_ns": FABRIC_NS,
        "ncp_current": ncp_current,
        "latest_kafka": latest,
        "switchovers": switchovers,
        "events": events,
        "scan": {
            "messages": scan or KAFKA_SCAN,
            "matched": len(events),
            "attachments": len(attachments),
            "switchover_steps": len(switchovers),
        },
    }
