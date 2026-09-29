#!/usr/bin/env python3
"""Concatenate eda-mac-mobility markdown docs into Word document(s).

WARNING: Regenerating overwrites hand-edited combined docs (especially
docs/EDA-MAC-Mobility-Lab.docx). For small in-doc additions after manual
Word edits, use scripts/patch-word-regex-section.py as a model (in-place
python-docx patch) instead of a full rebuild.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
REF = Path("/mnt/c/Users/darrenri/Documents/netbox-eda-lab/docs/nokia-reference.docx")
BORDERS = Path(
    "/mnt/c/Users/darrenri/Documents/netbox-eda-lab/scripts/apply-word-table-borders.py"
)
TMP = DOCS / ".pandoc-mac-mobility-build.md"
OUT_STYLED = DOCS / "EDA-MAC-Mobility-Lab.docx"
OUT_PLAIN = DOCS / "EDA-MAC-Mobility-Lab-plain.docx"

PARTS = [
    (
        "TEST-RUNBOOK.md",
        "Part 1 — Test runbook (numbered script order)",
        "Lab-already-up steps including the InfluxDB history check.",
    ),
    (
        "LAB-STATUS.md",
        "Part 2 — Lab status and known gaps",
        "InfluxDB history live 2026-09-28. Prom dynamic-label gap is optional.",
    ),
    (
        "attachment-alignment.md",
        "Part 3 — Attachment alignment (NCP vs SRL EVPN)",
        "Attachment history is InfluxDB. Unfiltered srl_mac_table is not attachment.",
    ),
    (
        "ncp-kafka-vs-remote-write.md",
        "Part 4 — NCP Kafka vs Remote Write (why node differs)",
        "Switch time and history are InfluxDB. Prometheus and Kafka are optional.",
    ),
    (
        "architecture.md",
        "Part 5 — Architecture",
        "InfluxDB path, optional Remote Write and Kafka, spoof toggle.",
    ),
    (
        "ui-interpretation-guide.md",
        "Part 6 — UI interpretation guide",
        "InfluxDB Table and Mosaic, then optional Prometheus and Kafka.",
    ),
    (
        "remote-write-exports.md",
        "Part 7 — Remote Write export CR reference",
        "ncp-client-networks and srl-mac-table Export/Destination CR fields (v1 API).",
    ),
    (
        "kafka-exports.md",
        "Part 8 — Kafka export reference",
        "ClusterProducer eda-oss-streams, topics, MAC-move diff pattern.",
    ),
    (
        "prometheus-tsdb.md",
        "Part 9 — Prometheus TSDB access",
        "Port-forward, live NCP MAC from spoof-status, starter PromQL.",
    ),
    (
        "wsl-lab.md",
        "Part 10 — WSL #3 lab reference",
        "Topology, clients, recovery, troubleshooting.",
    ),
    (
        "mac-history-viewer.md",
        "Part 11 — MAC history viewer (search by MAC)",
        "Optional Kafka UI. History is the InfluxDB mosaic.",
    ),
    (
        "customer-integration.md",
        "Part 12 — Customer integration (InfluxDB history)",
        "InfluxDB for switch time and history. Kafka and Prometheus optional.",
    ),
    (
        "influxdb-install.md",
        "Part 13 — InfluxDB install",
        "OSS 2.7, EDA app, Server before Export, UI and credentials.",
    ),
]

LINK_REWRITE = {fname: f"Part {i + 1} of this document" for i, (fname, _, _) in enumerate(PARTS)}
LINK_REWRITE.update(
    {
        "README.md": "eda-mac-mobility README",
        "LAB-STATUS.md": "Part 2 of this document",
        "TEST-RUNBOOK.md": "Part 1 of this document",
        "attachment-alignment.md": "Part 3 of this document",
        "ncp-kafka-vs-remote-write.md": "Part 4 of this document",
        "architecture.md": "Part 5 of this document",
        "ui-interpretation-guide.md": "Part 6 of this document",
        "remote-write-exports.md": "Part 7 of this document",
        "kafka-exports.md": "Part 8 of this document",
        "prometheus-tsdb.md": "Part 9 of this document",
        "wsl-lab.md": "Part 10 of this document",
        "mac-history-viewer.md": "Part 11 of this document",
    }
)


def demote_headings(text: str) -> str:
    lines = []
    for line in text.splitlines():
        if line.startswith("#"):
            line = "#" + line
        lines.append(line)
    return "\n".join(lines)


def rewrite_md_links(text: str) -> str:
    for fname, label in LINK_REWRITE.items():
        text = re.sub(rf"\[[^\]]*\]\({re.escape(fname)}\)", label, text)
        text = re.sub(rf"\[[^\]]*\]\(\.\./{re.escape(fname)}\)", label, text)
        text = re.sub(rf"\[[^\]]*\]\(docs/{re.escape(fname)}\)", label, text)
    return text


def readme_overview() -> str:
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    cut = readme.find("## Project layout")
    if cut > 0:
        readme = readme[:cut]
    return demote_headings(rewrite_md_links(readme))


def build_markdown() -> str:
    cover = """# Nokia EDA MAC Mobility Lab

**Combined lab reference for review and validation**

- **Lab:** EDA 26.8.1, WSL #3, context `kind-eda-demo-wsl2`, fabric NS `clab-3-tier-leaf-spine-dcgw`
- **Service IP:** `172.16.101.1` (toggles leaf-1 ↔ leaf-4)
- **Start testing:** Part 1 — `./scripts/run-on-wsl.sh spoof-status` for live NCP MAC + leaf
- **Repo:** `C:\\Users\\darrenri\\Projects\\eda-mac-mobility`
- **Generated:** 28 September 2026
- **History:** InfluxDB. Prometheus and Kafka are optional.

## Document map

| Part | Source | Contents |
|------|--------|----------|
"""
    for fname, title, blurb in PARTS:
        cover += f"| {title.split('—')[0].strip()} | `{fname}` | {blurb} |\n"

    cover += "\n---\n\n# Overview (from README)\n\n"
    chunks = [cover, readme_overview(), "\n"]

    for fname, title, _blurb in PARTS:
        src = DOCS / fname
        body = rewrite_md_links(src.read_text(encoding="utf-8"))
        body = demote_headings(body)
        chunks.append(f"\n# {title}\n\n")
        chunks.append(f"*From `docs/{fname}`.*\n\n")
        chunks.append(body)
        chunks.append("\n")

    return "".join(chunks)


def pandoc_to_docx(src: Path, dst: Path, reference: Path | None) -> None:
    cmd = [
        "pandoc",
        str(src),
        "-o",
        str(dst),
        "--from",
        "markdown",
        "--to",
        "docx",
        "--toc",
        "--toc-depth=3",
        "--standalone",
    ]
    if reference and reference.is_file():
        cmd.append(f"--reference-doc={reference}")
    subprocess.run(cmd, check=True)


def main() -> int:
    for fname, _, _ in PARTS:
        if not (DOCS / fname).is_file():
            print(f"missing: {DOCS / fname}", file=sys.stderr)
            return 1

    md = build_markdown()
    TMP.write_text(md, encoding="utf-8")

    # Plain docx — best Word compatibility (no reference template, no post-process).
    pandoc_to_docx(TMP, OUT_PLAIN, reference=None)
    print(f"wrote {OUT_PLAIN} ({OUT_PLAIN.stat().st_size} bytes)")

    # Styled docx — Nokia reference template + table borders (optional).
    if REF.is_file():
        pandoc_to_docx(TMP, OUT_STYLED, reference=REF)
        if BORDERS.is_file():
            subprocess.run(["python3", str(BORDERS), str(OUT_STYLED)], check=True)
        print(f"wrote {OUT_STYLED} ({OUT_STYLED.stat().st_size} bytes)")
    else:
        print(f"skip styled output — missing reference: {REF}", file=sys.stderr)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
