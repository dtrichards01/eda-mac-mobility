#!/usr/bin/env python3
"""Insert Known gap detail section into Part 2 of combined Word doc (in-place)."""
from __future__ import annotations

from pathlib import Path

from docx import Document
from docx.oxml import OxmlElement
from docx.text.paragraph import Paragraph

DOC = Path(__file__).resolve().parents[1] / "docs" / "EDA-MAC-Mobility-Lab.docx"
SECTION_HEADING = "Known gap detail (26.8.1)"
ANCHOR_HEADING = "Verification checklist"
MARKER = "Gap 1 (labels.dynamic)"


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


def delete_paragraph(p: Paragraph) -> None:
    p._element.getparent().remove(p._element)


def is_detail_paragraph(p: Paragraph) -> bool:
    t = p.text.strip()
    if t == SECTION_HEADING:
        return True
    if t.startswith("1. labels.dynamic") or t.startswith("2. SRL type=learnt") or t.startswith("3. Prom attachment"):
        return True
    if t == "How the three gaps relate" or t == "Ownership summary":
        return True
    markers = (
        "What it is.",
        "What actually happens.",
        "Who should fix.",
        MARKER,
        "Gap 2 (where type=learnt)",
        "Gap 3 (Prom without Kafka)",
        "What is not broken:",
        "NCP operator / Client Table",
        "eda-prw operator",
        "Root cause owner",
        "Lab workaround",
        "ncp_client_networks lands in Prometheus",
        "Operational consequence",
    )
    return any(m in t for m in markers)


def find_part2_anchor(doc: Document) -> Paragraph | None:
    in_part2 = False
    for p in doc.paragraphs:
        t = p.text.strip()
        if t.startswith("Part 2 — Lab status"):
            in_part2 = True
            continue
        if in_part2 and t.startswith("Part 3 —"):
            break
        if in_part2 and t == ANCHOR_HEADING and p.style.name.startswith("Heading"):
            return p
    return None


def section_exists(doc: Document) -> bool:
    return any(p.text.strip() == SECTION_HEADING for p in doc.paragraphs)


def build_blocks() -> list[tuple[str, str]]:
    return [
        ("heading3", SECTION_HEADING),
        (
            "normal",
            "The Known gap (26.8.1) table above is the short form. Below: what each item means, where the break is in the stack, and who should fix it.",
        ),
        ("heading4", "1. labels.dynamic (node, interface) on NCP Remote Write export"),
        (
            "normal",
            "What it is. The NCP Client Table row in EDB already carries attachment data (node, interface in Queries UI / edactl; "
            "provider-networks.node/interface in Kafka JSON). The Export CR export-ncp-client-networks.yaml configures labels.dynamic "
            "to map field: node and field: interface onto Prometheus series.",
        ),
        (
            "normal",
            "Expected: ncp_client_networks{networks_mac=\"…\", node=\"leaf-4\", interface=\"ethernet-1/5\"} so PromQL can answer which leaf and port from TSDB history.",
        ),
        (
            "normal",
            "What actually happens. ncp_client_networks lands with MAC/IP/BD labels but node and interface are missing from series labels. "
            "Data exists in NCP → EDB → Queries UI. The break is eda-prw (Remote Write operator) not applying labels.dynamic to the remote-write payload.",
        ),
        (
            "bullet",
            "NCP / EDB / Export CR YAML — OK",
        ),
        (
            "bullet",
            "eda-prw operator — gap (dynamic labels not on samples)",
        ),
        (
            "normal",
            "Who should fix. Nokia / EDA platform (eda-prw). Lab workaround: Kafka ncp-client-networks, spoof-status, edactl, or optional correlator. "
            "Confirm: kubectl -n eda-system logs deploy/eda-prw",
        ),
        ("heading4", "2. SRL type=learnt filter in Export where"),
        (
            "normal",
            "What it is. SRL MAC table path holds every FDB row on every leaf: one type=learnt on the access leaf plus type=evpn on remote leaves. "
            "Intended: where: (... and type = learnt) at export time so Prom does not get N−1 EVPN ghosts.",
        ),
        (
            "normal",
            "What actually happens. Fabric where works. Adding and type = learnt returns empty in Export (and Kafka where) even when Queries UI returns rows — "
            "EQL valid in EDB but broken/unsupported in export where for this view. metricName.regex cannot help (rename only).",
        ),
        (
            "normal",
            "Who should fix. Nokia export/EQL (eda-prw, eda-kx). Lab workaround: Kafka consumer filter fields.type == \"learnt\". "
            "NCP remains the authoritative attachment source even if SRL where worked.",
        ),
        ("heading4", "3. Prom attachment (leaf + port) without Kafka"),
        (
            "normal",
            "What it is. Not a third separate bug — operational consequence of gap #1 (+ SRL Prom semantics). "
            "Desired: ncp_client_networks with node and interface labels in Prom. Reality: ncp_client_networks has MAC/IP/BD only; "
            "srl_mac_table has node_name but is misleading (EVPN copies on every leaf).",
        ),
        (
            "normal",
            "Who should fix. Primary: Nokia eda-prw dynamic labels. Until then: Kafka, Queries/edactl, spoof-status / kafka-verify attachment. "
            "Optional lab correlator (mac_on_leaf) is a lab bridge, not native EDA.",
        ),
        ("heading4", "How the three gaps relate"),
        (
            "normal",
            "Gap 1 (labels.dynamic) → NCP attachment not in Prom labels. "
            "Gap 2 (where type=learnt) → cannot trim SRL FDB at export; filter in Kafka consumer. "
            "Gap 3 (Prom without Kafka) → symptom of Gap 1 (+ SRL semantics).",
        ),
        (
            "bullet",
            "Dynamic node/interface on RW — owner: Nokia eda-prw — workaround: Kafka NCP, edactl, spoof-status",
        ),
        (
            "bullet",
            "type=learnt in Export where — owner: Nokia export/EQL — workaround: Kafka consumer fields.type",
        ),
        (
            "bullet",
            "Prom attachment without Kafka — owner: consequence of above — workaround: Kafka + verify scripts",
        ),
        (
            "normal",
            "What is not broken: NCP, EDB, Kafka onChange, Export CR YAML, or Prometheus ingestion. "
            "Gaps are in what export operators emit (labels and row filters) on 26.8.1.",
        ),
    ]


def patch_doc(path: Path) -> bool:
    if not path.is_file():
        print(f"skip missing: {path}")
        return False

    doc = Document(path)
    if section_exists(doc):
        print(f"already patched: {path.name}")
        return False

    anchor = find_part2_anchor(doc)
    if anchor is None:
        print(f"anchor '{ANCHOR_HEADING}' not found in Part 2: {path.name}")
        return False

    blocks = build_blocks()
    style0 = "Heading 3" if blocks[0][0] == "heading3" else "Normal"
    cursor = insert_before(anchor, blocks[0][1], style0)
    for kind, text in blocks[1:]:
        if kind == "heading4":
            style = "Heading 4"
        elif kind == "bullet":
            style = "List Bullet"
        else:
            style = "Normal"
        cursor = insert_after(cursor, text, style)

    doc.save(path)
    print(f"patched {path.name} ({len(blocks)} paragraphs)")
    return True


def main() -> int:
    return 0 if patch_doc(DOC) or section_exists(Document(DOC)) else 1


if __name__ == "__main__":
    raise SystemExit(main())
