#!/usr/bin/env python3
"""Insert path/where/regex limitations section into combined Word doc (in-place)."""
from __future__ import annotations

from pathlib import Path

from docx import Document
from docx.enum.text import WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.text.paragraph import Paragraph

ROOT = Path(__file__).resolve().parents[1]
DOC_STYLED = ROOT / "docs" / "EDA-MAC-Mobility-Lab.docx"
DOC_PLAIN = ROOT / "docs" / "EDA-MAC-Mobility-Lab-plain.docx"

SECTION_HEADING = "Path vs where vs regex — what you can and cannot filter (26.8.1)"
ANCHOR_HEADING = "Verify"

BLOCKS: list[tuple[str, str]] = [
    (
        "normal",
        "Remote Write and the platform Prometheus Exporter app (prom.eda.nokia.com) share the same mental model: "
        "path picks the table, where picks rows; regex in the CR does not select paths or row types.",
    ),
    (
        "bullet",
        "path — which EDB table/view to read. Full EQL path only (no wildcards). Discover in Queries UI / edactl.",
    ),
    (
        "bullet",
        "where — row filter within that path (EQL predicates). The right place for type = learnt when EQL works.",
    ),
    (
        "bullet",
        "fields — which columns become numeric samples; not a row-type filter.",
    ),
    (
        "bullet",
        "metricName.regex — renames the Prometheus __name__ only; does not filter learnt vs EVPN or destination.",
    ),
    (
        "bullet",
        "mappings — transforms field values; does not drop rows.",
    ),
    (
        "bullet",
        "labels.dynamic — maps row fields to Prom labels; does not filter rows.",
    ),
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


def insert_paragraph_after(paragraph: Paragraph, text: str = "", style: str | None = None) -> Paragraph:
    new_p = OxmlElement("w:p")
    paragraph._p.addnext(new_p)
    new_para = Paragraph(new_p, paragraph._parent)
    if style:
        new_para.style = style
    if text:
        new_para.add_run(text)
    return new_para


def find_verify_heading(doc: Document) -> Paragraph | None:
    in_part6 = False
    for p in doc.paragraphs:
        t = p.text.strip()
        if t.startswith("Part 6 — Remote Write"):
            in_part6 = True
            continue
        if in_part6 and t.startswith("Part 7 —"):
            return None
        if in_part6 and t == ANCHOR_HEADING and p.style.name.startswith("Heading"):
            return p
    return None


def section_exists(doc: Document) -> bool:
    return any(p.text.strip() == SECTION_HEADING for p in doc.paragraphs)


def style_for(kind: str) -> str:
    if kind == "bullet":
        return "List Bullet"
    return "Normal"


def patch_doc(path: Path) -> bool:
    if not path.is_file():
        print(f"skip missing: {path}")
        return False
    doc = Document(path)
    if section_exists(doc):
        print(f"already patched: {path.name}")
        return False
    anchor = find_verify_heading(doc)
    if anchor is None:
        print(f"Verify heading not found in Part 6: {path.name}", file=__import__("sys").stderr)
        return False

    def insert_paragraph_before(paragraph: Paragraph, text: str = "", style: str | None = None) -> Paragraph:
        new_p = OxmlElement("w:p")
        paragraph._p.addprevious(new_p)
        new_para = Paragraph(new_p, paragraph._parent)
        if style:
            try:
                new_para.style = style
            except KeyError:
                new_para.style = "Normal"
        if text:
            new_para.add_run(text)
        return new_para

    cursor = anchor
    h = insert_paragraph_before(cursor, SECTION_HEADING, "Heading 3")
    cursor = h
    for kind, text in BLOCKS:
        cursor = insert_paragraph_after(cursor, text, style_for(kind))

    doc.save(path)
    print(f"patched {path.name}")
    return True


def main() -> int:
    changed = False
    # User-edited combined doc — always patch styled first.
    if patch_doc(DOC_STYLED):
        changed = True
    # Plain copy only if user did not hand-edit it; still add section for parity.
    if patch_doc(DOC_PLAIN):
        changed = True
    return 0 if changed or section_exists(Document(DOC_STYLED)) else 1


if __name__ == "__main__":
    raise SystemExit(main())
