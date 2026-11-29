# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
Build the Word shell package from selected TLF Studio preview metadata.

The generator starts from ``templates/template_shells_blank.docx`` so the
cover, introductory material, Word TOC field, headers/footers, page setup and
template styles remain intact. Selected TLF previews are inserted at the template
bookmark that follows the Table of Contents area, matching the completed
reference document's structure.
"""

from __future__ import annotations

from datetime import date
import io
import re
import sys
from pathlib import Path
from typing import Any

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S          # noqa: E402
import tlf_validate as V        # noqa: E402
import tlf_paths as P           # noqa: E402

ROOT = P.resource_dir()
BLANK_TEMPLATE = P.template_file("template_shells_blank.docx")
REFERENCE_TEMPLATE = P.template_file("template_shells.docx")
FILE_NAME = "tlf_shells.docx"
HEADING_STYLE_CANDIDATES = ("TLF Heading",)
HEADING_STYLE = HEADING_STYLE_CANDIDATES[0]
INSERT_BOOKMARK = "TLF_SHELL_INSERT"
PROTOCOL_PLACEHOLDERS = ("XYZ-ABC25-301", "XYZ - AB 25-301", "XYZ-AB25-301")
BODY_FONT = "Courier New"


class ShellError(RuntimeError):
    """Raised when the Word shell package cannot be created safely."""


class ReferenceSpec(dict):
    """Formatting expectations read from the completed reference document."""


def as_text(value: Any) -> str:
    return S.as_text(value).strip()


def shell_date(value: date | None = None) -> str:
    return (value or date.today()).strftime("%d%b%Y").upper()


def preview_columns(report: dict) -> list[str]:
    columns = ["Treatment 1", "Treatment 2"]
    if report.get("tab_total_trt") == "Y":
        columns.append(report.get("tab_total_trtlab") or "Total")
    return columns


def preview_row_values(row: dict, columns: list[str], label: str,
                       indent: int, is_label_row: bool, block_start: bool,
                       is_stat: bool = False) -> dict:
    cells = []
    for index, _column in enumerate(columns):
        if is_label_row:
            value = ""
        elif row.get("row_total_only") == "Y" and index != len(columns) - 1:
            value = ""
        elif row.get("row_summary") == "summ":
            value = "xx.x" if is_stat else ""
        else:
            value = "xx" if row.get("row_pct") == "N" else "xx (xx.x)"
        cells.append(value)
    return {
        "label": label,
        "indent": indent,
        "isLabelRow": is_label_row,
        "blockStart": block_start,
        "isStat": is_stat,
        "cells": cells,
    }


def build_preview(report: dict) -> dict | None:
    n = V.normalize_report(report)
    if not n["rows"]:
        return None

    columns = preview_columns(n)
    rows = []
    last_block = None
    for row in n["rows"]:
        is_label = row.get("row_label_line") == "Y" or not row.get("row_var")
        if is_label and row.get("row_text"):
            rows.append(preview_row_values(
                row, columns, row["row_text"], 0, True,
                row.get("row_block") != last_block
            ))
        if row.get("row_var"):
            indent = row.get("row_indent") or 0
            if is_label:
                indent += 2
            if row.get("row_text") and not is_label:
                label = row["row_text"]
            elif row.get("row_fmt"):
                label = f"<{row['row_fmt']} categories>"
            elif row.get("row_byvar"):
                label = f"<{row['row_byvar']} values>"
            else:
                label = row["row_var"]
            rows.append(preview_row_values(
                row, columns, label, indent, False,
                (not is_label) and row.get("row_block") != last_block
            ))
            if row.get("row_summary") == "summ":
                for stat in ["n", "Mean (SD)", "Median", "Q1, Q3", "Min, Max"]:
                    rows.append(preview_row_values(
                        row, columns, stat, indent + 2, False, False, True
                    ))
        last_block = row.get("row_block")

    if not rows:
        return None
    return {
        "report": n,
        "columns": columns,
        "rows": rows,
    }


def load_document():
    if not BLANK_TEMPLATE.exists():
        raise ShellError(f"Word shell blank template not found: {BLANK_TEMPLATE.name}")
    if not REFERENCE_TEMPLATE.exists():
        raise ShellError(
            f"Word shell reference template not found: {REFERENCE_TEMPLATE.name}"
        )
    try:
        from docx import Document
    except ImportError as exc:  # pragma: no cover - environment dependent
        raise ShellError("python-docx is required to create shell documents.") from exc
    return Document(BLANK_TEMPLATE)


def _style_id(document, style_name: str) -> str:
    try:
        return document.styles[style_name].style_id
    except KeyError as exc:
        raise ShellError(f"The shell template is missing {style_name}.") from exc


def heading_style(document) -> str:
    names = {style.name for style in document.styles}
    for name in HEADING_STYLE_CANDIDATES:
        if name in names:
            return name
    raise ShellError(f"The shell template is missing the {HEADING_STYLE} style.")


def _text(element) -> str:
    from docx.oxml.ns import qn

    return "".join(node.text or "" for node in element.iter(qn("w:t"))).strip()


def _has_page_break(element) -> bool:
    from docx.oxml.ns import qn

    return any(node.tag == qn("w:br") and node.get(qn("w:type")) == "page"
               for node in element.iter())


def _p_style(element) -> str:
    from docx.oxml.ns import qn

    p_pr = element.find(qn("w:pPr"))
    if p_pr is None:
        return ""
    p_style = p_pr.find(qn("w:pStyle"))
    return p_style.get(qn("w:val")) if p_style is not None else ""


def _style_outline_level(document, style_name: str) -> str | None:
    from docx.oxml.ns import qn

    style = document.styles[style_name]
    p_pr = style.element.find(qn("w:pPr"))
    if p_pr is None:
        return None
    outline = p_pr.find(qn("w:outlineLvl"))
    return outline.get(qn("w:val")) if outline is not None else None


def _set_style_outline_level(document, style_name: str, level: int = 0) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    style = document.styles[style_name]
    p_pr = style.element.find(qn("w:pPr"))
    if p_pr is None:
        p_pr = OxmlElement("w:pPr")
        style.element.append(p_pr)
    outline = p_pr.find(qn("w:outlineLvl"))
    if outline is None:
        outline = OxmlElement("w:outlineLvl")
        p_pr.append(outline)
    outline.set(qn("w:val"), str(level))


def _body_children(document) -> list:
    return list(document.element.body)


def _table_style_name(document, table_element) -> str:
    for table in document.tables:
        if table._tbl is table_element:
            return table.style.name if table.style is not None else ""
    return ""


def reference_spec() -> ReferenceSpec:
    try:
        from docx import Document
    except ImportError as exc:  # pragma: no cover - environment dependent
        raise ShellError("python-docx is required to inspect shell templates.") from exc

    if not REFERENCE_TEMPLATE.exists():
        raise ShellError(
            f"Word shell reference template not found: {REFERENCE_TEMPLATE.name}"
        )

    reference = Document(REFERENCE_TEMPLATE)
    style = heading_style(reference)
    heading_id = _style_id(reference, style)
    children = _body_children(reference)
    toc_index = None
    first_shell = None
    second_shell = None

    for index, child in enumerate(children):
        if child.tag.endswith("}p") and _p_style(child) == heading_id:
            text = _text(child)
            if "List of Tables, Listings and Figures" in text:
                toc_index = index
                continue
            if toc_index is not None and text:
                if first_shell is None:
                    first_shell = index
                elif second_shell is None:
                    second_shell = index
                    break

    if toc_index is None or first_shell is None:
        raise ShellError(
            "The shell reference document does not define the expected "
            "TOC-to-shell structure."
        )
    if not any(_has_page_break(child) for child in children[toc_index:first_shell]):
        raise ShellError(
            "The shell reference document does not start the first shell "
            "after a page break."
        )
    if second_shell is not None and not any(
        _has_page_break(child) for child in children[first_shell:second_shell]
    ):
        raise ShellError(
            "The shell reference document does not separate shells with "
            "a page break."
        )

    table_style = ""
    for child in children[first_shell + 1:]:
        if child.tag.endswith("}tbl"):
            table_style = _table_style_name(reference, child)
            break
    if not table_style:
        raise ShellError("The shell reference document has no reference shell table.")

    section = reference.sections[-1]
    return ReferenceSpec({
        "heading_style": style,
        "heading_style_id": heading_id,
        "table_style": table_style,
        "page_width": section.page_width,
        "page_height": section.page_height,
        "left_margin": section.left_margin,
        "right_margin": section.right_margin,
        "top_margin": section.top_margin,
        "bottom_margin": section.bottom_margin,
    })


def validate_blank_against_reference(document, spec: ReferenceSpec) -> None:
    _style_id(document, spec["heading_style"])
    if _style_outline_level(document, spec["heading_style"]) != "0":
        raise ShellError(
            "Word heading style is not configured for TOC generation. "
            "Please update template_shells_blank.docx."
        )
    section = document.sections[-1]
    for key in ("page_width", "page_height", "left_margin", "right_margin",
                "top_margin", "bottom_margin"):
        if getattr(section, key) != spec[key]:
            raise ShellError(
                f"The blank shell template {key} does not match the "
                "reference document."
            )
    if not any(style.name == spec["table_style"] for style in document.styles):
        raise ShellError(
            f"The blank shell template is missing table style "
            f"{spec['table_style']}."
        )


def bookmark_anchor(document, name: str = INSERT_BOOKMARK):
    from docx.oxml.ns import qn

    for node in document.element.body.iter():
        if node.tag == qn("w:bookmarkStart") and node.get(qn("w:name")) == name:
            parent = node.getparent()
            while parent is not None and parent.tag != qn("w:p"):
                parent = parent.getparent()
            if parent is not None:
                return parent
    raise ShellError(
        f"The blank TLF shell template is missing bookmark {name}."
    )


def require_styles(document) -> None:
    heading_style(document)


def request_field_update(document) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    settings = document.settings.element
    update_fields = settings.find(qn("w:updateFields"))
    if update_fields is None:
        update_fields = OxmlElement("w:updateFields")
        settings.append(update_fields)
    update_fields.set(qn("w:val"), "true")


def ensure_toc_field(document) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    instr = 'TOC \\o "1-1" \\h \\z \\u'
    toc_heading = None

    for child in document.element.body.iter(qn("w:p")):
        if child.tag == qn("w:p") and _text(child).strip() == "Table of Contents":
            toc_heading = child
            parent = child.getparent()
            siblings = list(parent)
            remove_index = siblings.index(child) + 1
            while remove_index < len(siblings):
                next_child = siblings[remove_index]
                if next_child.tag != qn("w:p") or _p_style(next_child) != "TOC1":
                    break
                parent.remove(next_child)
                siblings.pop(remove_index)
            break

    if toc_heading is None:
        return

    next_node = toc_heading.getnext()
    if next_node is not None and next_node.tag == qn("w:p"):
        instr_nodes = [node for node in next_node.iter(qn("w:instrText"))]
        for node in instr_nodes:
            if node.text and "TOC" in node.text:
                node.text = instr
                return

    p = OxmlElement("w:p")
    p_pr = OxmlElement("w:pPr")
    p_style = OxmlElement("w:pStyle")
    p_style.set(qn("w:val"), "TOC1")
    p_pr.append(p_style)
    p.append(p_pr)

    for field_type, text in (
        ("begin", None),
        (None, instr),
        ("separate", None),
        (None, "Right-click and update field to refresh the generated TOC."),
        ("end", None),
    ):
        run = OxmlElement("w:r")
        if field_type:
            char = OxmlElement("w:fldChar")
            char.set(qn("w:fldCharType"), field_type)
            run.append(char)
        else:
            node = OxmlElement("w:instrText" if text == instr else "w:t")
            node.text = text
            if text == instr:
                node.set("{http://www.w3.org/XML/1998/namespace}space",
                         "preserve")
            run.append(node)
        p.append(run)

    toc_heading.addnext(p)


def set_paragraph_text_preserve_first_run(paragraph, text: str) -> None:
    runs = paragraph.runs
    if runs:
        runs[0].text = text
        for run in runs[1:]:
            run.text = ""
    else:
        paragraph.add_run(text)


def update_inline_metadata(paragraph, author_name: str, current_date: date | None,
                           in_history: bool) -> bool:
    text = paragraph.text
    lowered = text.strip().lower()
    if "revision history" in lowered or "modification history" in lowered:
        return True
    if in_history:
        return True

    for label, value in (
        ("Author:", author_name),
        ("Last Update:", shell_date(current_date)),
    ):
        if text.startswith(label):
            set_paragraph_text_preserve_first_run(paragraph, label + " " + value)
            break
    return False


def update_table_metadata(table, author_name: str, current_date: date | None) -> None:
    values = {
        "author:": author_name,
        "last update:": shell_date(current_date),
    }
    for row in table.rows:
        cells = row.cells
        for index, cell in enumerate(cells):
            label = cell.text.strip().lower()
            if label in values and index + 1 < len(cells):
                target = cells[index + 1].paragraphs[0]
                set_paragraph_text_preserve_first_run(target, values[label])
            for paragraph in cell.paragraphs:
                text = paragraph.text
                for prefix, value in (("Author:", author_name),
                                      ("Last Update:", shell_date(current_date))):
                    if text.startswith(prefix) and text.strip().lower() != prefix.lower():
                        set_paragraph_text_preserve_first_run(
                            paragraph, prefix + " " + value)


def story_parts(document) -> list:
    parts = [document]
    for section in document.sections:
        parts.extend([
            section.header,
            section.first_page_header,
            section.even_page_header,
            section.footer,
            section.first_page_footer,
            section.even_page_footer,
        ])
    return parts


def story_blocks(part) -> list:
    from docx.oxml.ns import qn
    from docx.table import Table
    from docx.text.paragraph import Paragraph

    element = getattr(part, "element", None)
    if element is None:
        element = getattr(part, "_element")
    parent = element.body if hasattr(element, "body") else element
    blocks = []
    for child in parent.iterchildren():
        if child.tag == qn("w:p"):
            blocks.append(Paragraph(child, part))
        elif child.tag == qn("w:tbl"):
            blocks.append(Table(child, part))
    return blocks


def update_document_metadata(document, author_name: str = "",
                             current_date: date | None = None) -> None:
    author = as_text(author_name)
    if not author:
        return

    for part in story_parts(document):
        in_history = False
        for block in story_blocks(part):
            if hasattr(block, "rows"):
                if not in_history:
                    update_table_metadata(block, author, current_date)
                continue
            in_history = update_inline_metadata(
                block, author, current_date, in_history)


def _replace_in_paragraph(paragraph, new: str) -> None:
    if not any(old in paragraph.text for old in PROTOCOL_PLACEHOLDERS):
        return
    for run in paragraph.runs:
        for old in PROTOCOL_PLACEHOLDERS:
            if old in run.text:
                run.text = run.text.replace(old, new)
    if any(old in paragraph.text for old in PROTOCOL_PLACEHOLDERS):
        text = paragraph.text
        for old in PROTOCOL_PLACEHOLDERS:
            text = text.replace(old, new)
        set_paragraph_text_preserve_first_run(
            paragraph, text)


def replace_protocol_placeholder(document, protocol_number: str) -> None:
    protocol = as_text(protocol_number)
    if not protocol:
        return
    for part in story_parts(document):
        for block in story_blocks(part):
            if hasattr(block, "rows"):
                for row in block.rows:
                    for cell in row.cells:
                        for paragraph in cell.paragraphs:
                            _replace_in_paragraph(paragraph, protocol)
                continue
            _replace_in_paragraph(block, protocol)


def heading_text(report: dict) -> str:
    parts = [S.normalize_tlf_number(report.get("tab_number"))]
    parts.extend(S.unique_lines(
        as_text(title.get("title_text")) for title in report.get("titles") or []))
    if not any(parts):
        parts.append(as_text(report.get("tab_program_name")) or "TLF Shell")
    return "\n".join(part for part in parts if part)


def set_table_width(table, width_dxa: int) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    tbl_pr = table._tbl.tblPr
    tbl_w = tbl_pr.find(qn("w:tblW"))
    if tbl_w is None:
        tbl_w = OxmlElement("w:tblW")
        tbl_pr.append(tbl_w)
    tbl_w.set(qn("w:type"), "dxa")
    tbl_w.set(qn("w:w"), str(width_dxa))


def set_cell_width(cell, width_dxa: int) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    tc_pr = cell._tc.get_or_add_tcPr()
    tc_w = tc_pr.find(qn("w:tcW"))
    if tc_w is None:
        tc_w = OxmlElement("w:tcW")
        tc_pr.append(tc_w)
    tc_w.set(qn("w:type"), "dxa")
    tc_w.set(qn("w:w"), str(width_dxa))


def set_cell_text(cell, text: str, bold: bool = False,
                  italic: bool = False) -> None:
    paragraph = cell.paragraphs[0]
    paragraph.text = ""
    run = paragraph.add_run(text or "")
    run.bold = False
    run.italic = italic
    apply_body_run_font(run)


def apply_body_run_font(run) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    run.font.name = BODY_FONT
    run.bold = False
    r_pr = run._element.get_or_add_rPr()
    r_fonts = r_pr.rFonts
    if r_fonts is None:
        r_fonts = OxmlElement("w:rFonts")
        r_pr.append(r_fonts)
    for key in ("w:ascii", "w:hAnsi", "w:eastAsia", "w:cs"):
        r_fonts.set(qn(key), BODY_FONT)


def format_cell(cell, align: str | None = None) -> None:
    from docx.enum.text import WD_ALIGN_PARAGRAPH
    from docx.shared import Pt

    for paragraph in cell.paragraphs:
        paragraph.paragraph_format.space_after = Pt(0)
        if align == "center":
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
        for run in paragraph.runs:
            apply_body_run_font(run)
            run.font.size = Pt(8)


def available_width_dxa(document) -> int:
    section = document.sections[-1]
    # python-docx lengths are EMUs; one DXA is 635 EMUs.
    return int((section.page_width - section.left_margin - section.right_margin) / 635)


def move_after(anchor, element):
    anchor.addnext(element)
    return element


def add_shell_table(document, preview: dict, table_style: str):
    from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
    from docx.shared import Pt

    columns = preview["columns"]
    report = preview["report"]
    table = document.add_table(rows=0, cols=len(columns) + 1)
    table.style = table_style
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    table.autofit = False

    width = available_width_dxa(document)
    first_width = int(width * 0.38)
    other_width = int((width - first_width) / max(len(columns), 1))
    set_table_width(table, width)

    if report.get("tab_span_header"):
        row = table.add_row()
        cells = row.cells
        set_cell_text(cells[0], "")
        set_cell_width(cells[0], first_width)
        merged = cells[1]
        for idx in range(2, len(cells)):
            merged = merged.merge(cells[idx])
        set_cell_text(cells[1], report.get("tab_span_header"), bold=True)
        set_cell_width(cells[1], width - first_width)
        format_cell(cells[1], "center")

    header = table.add_row()
    first_header = "\n".join(report.get("tab_box") or []) or " "
    set_cell_text(header.cells[0], first_header, bold=True)
    set_cell_width(header.cells[0], first_width)
    format_cell(header.cells[0])
    for index, column in enumerate(columns, start=1):
        set_cell_text(header.cells[index], column, bold=True)
        set_cell_width(header.cells[index], other_width)
        format_cell(header.cells[index], "center")

    for entry in preview["rows"]:
        row = table.add_row()
        for cell in row.cells:
            cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
        if entry["blockStart"]:
            for cell in row.cells:
                cell.paragraphs[0].paragraph_format.space_before = Pt(5)
        label = (" " * int(entry["indent"] or 0)) + entry["label"]
        set_cell_text(row.cells[0], label, bold=entry["isLabelRow"],
                      italic=entry["isStat"])
        set_cell_width(row.cells[0], first_width)
        format_cell(row.cells[0])
        for index, value in enumerate(entry["cells"], start=1):
            set_cell_text(row.cells[index], value)
            set_cell_width(row.cells[index], other_width)
            format_cell(row.cells[index], "center")
    return table


def add_footnotes(document, report: dict, anchor):
    from docx.shared import Pt

    for footnote in report.get("footnotes") or []:
        text = as_text(footnote.get("footnote_text"))
        if not text:
            continue
        paragraph = document.add_paragraph(text)
        anchor = move_after(anchor, paragraph._p)
        paragraph.paragraph_format.space_before = Pt(4)
        paragraph.paragraph_format.space_after = Pt(0)
        for run in paragraph.runs:
            apply_body_run_font(run)
            run.font.size = Pt(8)
    return anchor


def next_bookmark_id(document) -> int:
    from docx.oxml.ns import qn

    values = []
    for node in document.element.body.iter(qn("w:bookmarkStart")):
        value = node.get(qn("w:id"))
        if value and value.isdigit():
            values.append(int(value))
    return (max(values) + 1) if values else 1


def bookmark_name_for(report: dict, index: int) -> str:
    base = S.normalize_tlf_number(report.get("tab_number")) or \
        as_text(report.get("tab_program_name"))
    base = "TLF_" + "".join(ch if ch.isalnum() else "_" for ch in base.upper())
    base = re.sub(r"_+", "_", base).strip("_") or "TLF_SHELL"
    suffix = f"_{index + 1}"
    return (base[:40 - len(suffix)] + suffix)


def add_heading_bookmark(paragraph, name: str, bookmark_id: int) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    start = OxmlElement("w:bookmarkStart")
    start.set(qn("w:id"), str(bookmark_id))
    start.set(qn("w:name"), name)
    end = OxmlElement("w:bookmarkEnd")
    end.set(qn("w:id"), str(bookmark_id))
    insert_at = 1 if paragraph._p.find(qn("w:pPr")) is not None else 0
    paragraph._p.insert(insert_at, start)
    paragraph._p.append(end)


def set_paragraph_outline_level(paragraph, level: int = 0) -> None:
    from docx.oxml import OxmlElement
    from docx.oxml.ns import qn

    p_pr = paragraph._p.get_or_add_pPr()
    outline = p_pr.find(qn("w:outlineLvl"))
    if outline is None:
        outline = OxmlElement("w:outlineLvl")
        p_pr.append(outline)
    outline.set(qn("w:val"), str(level))


def add_shell(document, preview: dict, first: bool, anchor, spec: ReferenceSpec,
              index: int = 0):
    if not first:
        anchor = move_after(anchor, document.add_page_break()._p)
    heading = document.add_heading(level=1)
    heading.style = spec["heading_style"]
    set_paragraph_outline_level(heading, 0)
    add_heading_bookmark(
        heading,
        bookmark_name_for(preview["report"], index),
        next_bookmark_id(document),
    )
    anchor = move_after(anchor, heading._p)
    for index, line in enumerate(heading_text(preview["report"]).split("\n")):
        if index:
            heading.add_run().add_break()
        heading.add_run(line)
    table = add_shell_table(document, preview, spec["table_style"])
    anchor = move_after(anchor, table._tbl)
    return add_footnotes(document, preview["report"], anchor)


def generate(metadata: dict, author_name: str = "",
             current_date: date | None = None,
             protocol_number: str = "") -> dict[str, Any]:
    if not isinstance(metadata, dict):
        raise ShellError("The current TLF Studio selection was not provided.")
    protocol = as_text(protocol_number or metadata.get("project_id"))
    if not protocol or protocol.lower() == "default":
        raise ShellError(
            "Protocol Number is required before generating TLF shells."
        )
    reports = metadata.get("reports") or []
    if not isinstance(reports, list):
        raise ShellError("The current TLF Studio selection has no readable reports.")

    previews = []
    for report in reports:
        if S.study_status(report)[0] == "not_applicable":
            continue
        preview = build_preview(report)
        if preview:
            previews.append(preview)
    if not previews:
        raise ShellError("No selected TLFs have Preview content to download.")

    spec = reference_spec()
    document = load_document()
    require_styles(document)
    validate_blank_against_reference(document, spec)
    update_document_metadata(document, author_name, current_date)
    anchor = bookmark_anchor(document)
    ensure_toc_field(document)
    request_field_update(document)
    for index, preview in enumerate(previews):
        anchor = add_shell(document, preview, index == 0, anchor, spec, index)
    replace_protocol_placeholder(document, protocol)

    buffer = io.BytesIO()
    document.save(buffer)
    return {
        "fileName": FILE_NAME,
        "content": buffer.getvalue(),
        "count": len(previews),
    }
