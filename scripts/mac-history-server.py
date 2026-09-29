#!/usr/bin/env python3
"""Single-page MAC attachment history viewer (Kafka ncp-client-networks + NCP edactl)."""
from __future__ import annotations

import argparse
import json
import os
import sys
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

from mac_history_lib import build_history, normalize_mac  # noqa: E402

HOST = os.environ.get("MAC_HISTORY_HOST", "0.0.0.0")
PORT = int(os.environ.get("MAC_HISTORY_PORT", "8765"))
STATIC_HTML = SCRIPT_DIR / "mac-history.html"


class Handler(BaseHTTPRequestHandler):
    server_version = "mac-history-viewer/1.0"

    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def _send_json(self, code: int, payload: dict) -> None:
        body = json.dumps(payload, indent=2).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def _send_html(self, code: int, body: bytes) -> None:
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path in ("/", "/index.html"):
            if STATIC_HTML.is_file():
                self._send_html(200, STATIC_HTML.read_bytes())
            else:
                self._send_html(500, b"<h1>missing mac-history.html</h1>")
            return

        if parsed.path == "/api/health":
            self._send_json(200, {"ok": True})
            return

        if parsed.path == "/api/history":
            qs = parse_qs(parsed.query)
            mac = (qs.get("mac") or [""])[0].strip() or None
            ip = (qs.get("ip") or [""])[0].strip() or None
            scan_raw = (qs.get("scan") or [""])[0].strip()
            scan = int(scan_raw) if scan_raw.isdigit() else None
            if not mac and not ip:
                self._send_json(400, {"error": "provide mac= or ip= query parameter"})
                return
            if mac:
                mac = normalize_mac(mac)
            try:
                data = build_history(mac=mac, ip=ip, scan=scan)
                self._send_json(200, data)
            except Exception as exc:  # noqa: BLE001
                self._send_json(
                    500,
                    {"error": str(exc), "trace": traceback.format_exc()},
                )
            return

        self._send_json(404, {"error": "not found"})


def main() -> int:
    parser = argparse.ArgumentParser(description="MAC attachment history viewer")
    parser.add_argument("--host", default=HOST)
    parser.add_argument("--port", type=int, default=PORT)
    args = parser.parse_args()

    httpd = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"MAC history viewer: http://127.0.0.1:{args.port}/")
    print("API: /api/history?mac=aa:bb:cc:dd:ee:ff")
    print("Ctrl+C to stop")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
