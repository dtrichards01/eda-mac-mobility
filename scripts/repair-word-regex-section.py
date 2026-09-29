#!/usr/bin/env python3
"""Rebuild regex section in correct order before Verify (Part 6)."""
from pathlib import Path

from docx import Document
from docx.oxml import OxmlElement
from docx.text.paragraph import Paragraph

DOC = Path(__file__).resolve().parents[1] / "docs" / "EDA-MAC-Mobility-Lab.docx"
SECTION_HEADING = "Path vs where vs regex — what you can and cannot filter (26.8.1)"

BLOCKS: list[tuple[str, str]] = [
    (
        "normal",
        "Remote Write and the platform Prometheus Exporter app (prom.eda.nokia.com) share the same mental model: "
        "path picks the table, where picks rows; regex in the CR does not select paths or row types.",
    ),
    ("bullet", "path — which EDB table/view to read. Full EQL path only (no wildcards). Discover in Queries UI / edactl."),
    ("bullet", "where — row filter within that path (EQL predicates). The right place for type = learnt when EQL works."),
    ("bullet", "fields — which columns become numeric samples; not a row-type filter."),
    ("bullet", "metricName.regex — renames the Prometheus __name__ only; does not filter learnt vs EVPN or destination."),
    ("bullet", "mappings — transforms field values; does not drop rows."),
    ("bullet", "labels.dynamic — maps row fields to Prom labels; does not filter rows."),
    (
        "normal",
        "Not supported: path wildcards such as .namespace.node.srl.*.mac-table.mac. "
        "Use multiple exports: entries, each with its own full path.",
    ),
    (
        "normal",
        "In our lab, metricName.regex (regex: \".*\" → srl_mac_table / ncp_client_networks) only gives one stable "
        "metric name for everything that passes path + where. It does not restrict to type = learnt, filter "
        "destination to subinterfaces, or split learnt and EVPN into separate metrics.",
    ),
    (
        "normal",
        "Row restriction for learnt-only belongs in where, e.g. where: (... and type = learnt). On 26.8.1 that EQL "
        "returns empty for the SRL MAC path in Export (and Kafka where) even when Queries UI returns rows — filter "
        "in the Kafka consumer (fields.type == \"learnt\") or PromQL downstream if labels exist.",
    ),
    (
        "normal",
        "On the SRL MAC path, path keys (mac_address, node_name, network_instance_name) land as Prom labels; row "
        "attributes type and destination do not land in Remote Write today. Listing them in fields breaks export.",
    ),
    (
        "normal",
        "Until where + dynamic labels work, use Kafka ncp-client-networks (attachment leaf + port) and "
        "srl-mac-table (full row JSON including type / destination).",
    ),
    (
        "normal",
        "Test any where in Queries UI first: "
        ".namespace.node.srl.network-instance.bridge-table.mac-table.mac "
        "where (.namespace.name = \"clab-3-tier-leaf-spine-dcgw\" and type = learnt). "
        "If Queries returns rows but Export where is empty, that is an export operator / EQL field gap, not missing path regex.",
    ),
]


def insert_after(anchor: Paragraph, text: str, style: str) -> Paragraph:
    new_p = OxmlElement("w:p")
    anchor._p.addnext(new_p)
    para = Paragraph(new_p, anchor._parent)
    try:
        para.style = style
    except KeyError:
        para.style = "Normal"
    if text:
        para.add_run(text)
    return para


def insert_before(target: Paragraph, text: str, style: str) -> Paragraph:
    new_p = OxmlElement("w:p")
    target._p.addprevious(new_p)
    para = Paragraph(new_p, target._parent)
    try:
        para.style = style
    except KeyError:
        para.style = "Normal"
    if text:
        para.add_run(text)
    return para


def delete_paragraph(p: Paragraph) -> None:
    p._element.getparent().remove(p._element)


def is_section_paragraph(p: Paragraph) -> bool:
    t = p.text.strip()
    if t == SECTION_HEADING:
        return True
    if p.style.name == "List Bullet" and any(
        t.startswith(x)
        for x in ("path —", "where —", "fields —", "metricName", "mappings —", "labels.dynamic")
    ):
        return True
    markers = (
        "Prometheus Exporter app",
        "Not supported: path wildcards",
        "metricName.regex (regex:",
        "Row restriction for learnt-only",
        "On the SRL MAC path, path keys",
        "Until where + dynamic labels",
        "Test any where in Queries UI",
    )
    return any(m in t for m in markers)


def main() -> int:
    doc = Document(DOC)
    verify: Paragraph | None = None
    in_part6 = False
    for p in doc.paragraphs:
        t = p.text.strip()
        if t.startswith("Part 6 — Remote Write"):
            in_part6 = True
            continue
        if in_part6 and t.startswith("Part 7 —"):
            break
        if in_part6 and t == "Verify" and p.style.name.startswith("Heading"):
            verify = p
            break

    if verify is None:
        print("Verify not found")
        return 1

    while True:
        prev = verify._p.getprevious()
        if prev is None:
            break
        prev_para = Paragraph(prev, verify._parent)
        if not is_section_paragraph(prev_para):
            break
        delete_paragraph(prev_para)

    cursor = insert_before(verify, SECTION_HEADING, "Heading 3")
    for kind, text in BLOCKS:
        style = "List Bullet" if kind == "bullet" else "Normal"
        cursor = insert_after(cursor, text, style)

    doc.save(DOC)
    print(f"rebuilt section before Verify in {DOC.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
