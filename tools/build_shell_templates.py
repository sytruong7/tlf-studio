# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Build the neutral Word shell templates in templates/."""
from __future__ import annotations

from pathlib import Path

from docx import Document
from docx.enum.section import WD_ORIENT
from docx.enum.style import WD_STYLE_TYPE
from docx.enum.text import WD_BREAK
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "templates"
HEADING = "TLF Heading"
TABLE_STYLE = "Table Grid"
BODY_FONT = "Courier New"
PROTOCOL = "XYZ-ABC25-301"
AUTHOR = "John Smith"
LAST_UPDATE = "16JUN2026"
TOC_TITLE = "List of Tables, Listings and Figures"
INSERT_BOOKMARK = "TLF_SHELL_INSERT"


def _outline_level_zero(style) -> None:
    p_pr = style.element.get_or_add_pPr()
    level = OxmlElement("w:outlineLvl")
    level.set(qn("w:val"), "0")
    p_pr.append(level)


def _bookmark(paragraph, name: str, bookmark_id: str) -> None:
    start = OxmlElement("w:bookmarkStart")
    start.set(qn("w:id"), bookmark_id)
    start.set(qn("w:name"), name)
    end = OxmlElement("w:bookmarkEnd")
    end.set(qn("w:id"), bookmark_id)
    paragraph._p.append(start)
    paragraph._p.append(end)


def _table(container, rows, header=False):
    if header:
        table = container.add_table(rows=len(rows), cols=4, width=Inches(9))
    else:
        table = container.add_table(rows=len(rows), cols=4)
    table.style = TABLE_STYLE
    for r, values in enumerate(rows):
        for c, value in enumerate(values):
            table.cell(r, c).text = value
    return table


def base_document():
    doc = Document()
    doc.core_properties.author = "TLF Studio"
    doc.core_properties.last_modified_by = "TLF Studio"
    normal = doc.styles["Normal"]
    normal.font.name = BODY_FONT
    normal.font.size = Pt(9)

    section = doc.sections[-1]
    section.orientation = WD_ORIENT.LANDSCAPE
    section.page_width, section.page_height = Inches(11), Inches(8.5)
    for side in ("left_margin", "right_margin", "top_margin", "bottom_margin"):
        setattr(section, side, Inches(1))

    heading = doc.styles.add_style(HEADING, WD_STYLE_TYPE.PARAGRAPH)
    heading.base_style = normal
    heading.font.bold = True
    heading.font.size = Pt(10)
    _outline_level_zero(heading)

    _table(section.header, [
        ["Protocol:", PROTOCOL, "Author:", AUTHOR],
        ["Document:", "TLF Shells", "Last Update:", LAST_UPDATE],
    ], header=True)

    doc.add_paragraph("TLF Shells", style="Title")
    doc.add_paragraph(f"Protocol: {PROTOCOL}")
    doc.add_paragraph(f"Author: {AUTHOR}")
    doc.add_paragraph(f"Last Update: {LAST_UPDATE}")
    doc.add_paragraph("Approvals")
    _table(doc, [["Role", "Name", "Signature", "Date"],
                 ["Statistician", "", "", ""],
                 ["Programmer", "", "", ""]])
    doc.add_paragraph("Abbreviations")
    _table(doc, [["Abbreviation", "Meaning", "", ""],
                 ["TLF", "Tables, Listings and Figures", "", ""]])
    doc.add_paragraph("Revision History")
    _table(doc, [["Version", "Date", "Author", "Change"],
                 ["0.1", "", "", "Initial draft"]])
    doc.add_paragraph().add_run().add_break(WD_BREAK.PAGE)
    doc.add_paragraph(TOC_TITLE, style=HEADING)
    doc.add_paragraph("Table of Contents")
    return doc


def build_blank() -> Path:
    doc = base_document()
    anchor = doc.add_paragraph()
    _bookmark(anchor, INSERT_BOOKMARK, "100")
    path = OUT / "template_shells_blank.docx"
    doc.save(path)
    return path


def build_reference() -> Path:
    doc = base_document()
    for number, title in (("Table 14.1.1", "Example Shell One"),
                          ("Table 14.1.2", "Example Shell Two")):
        doc.add_paragraph().add_run().add_break(WD_BREAK.PAGE)
        doc.add_paragraph(f"{number} {title}", style=HEADING)
        table = doc.add_table(rows=2, cols=3)
        table.style = TABLE_STYLE
        for c, text in enumerate(("Parameter", "Treatment 1", "Treatment 2")):
            table.cell(0, c).text = text
    path = OUT / "template_shells.docx"
    doc.save(path)
    return path


if __name__ == "__main__":
    for built in (build_blank(), build_reference()):
        print(f"wrote {built.relative_to(ROOT)}")
