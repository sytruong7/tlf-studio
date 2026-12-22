# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
Build the TOC workbook from the current TLF Studio session.

The workbook is a real template, so this module starts with
``templates/toc_blank.xlsx`` and only edits the Outputs sheet values.
Column widths, styles, sheets and workbook structure stay with the template.
"""

from __future__ import annotations

import io
import re
import sys
import warnings
from copy import copy
from pathlib import Path
from typing import Any

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S
import tlf_paths as P
import tlf_text as T

ROOT = P.resource_dir()
TEMPLATE_PATH = P.template_file("toc_blank.xlsx")
SAMPLE_PATH = P.template_file("toc_sample.xlsx")
OUTPUT_SHEET = "Outputs"
HEADER_ROW = 1
DISPLAY_HEADER_ROW = 2
OUTPUT_START_ROW = 3
FILE_NAME = "TLF_TOC.xlsx"


def find_study_toc(program_dir: Path) -> Path | None:
    """Find the closest utilities TOC in the same order as the SAS autoexec."""
    folder = Path(program_dir)
    for _ in range(5):
        candidate = folder / "utilities" / FILE_NAME
        if candidate.is_file():
            return candidate
        folder = folder.parent
    return None

DEVELOPER_VERIFIER_KEYS = {"dev1", "dev2", "qc1", "qc2"}

# These columns exist in the TOC Outputs sheet, but TLF Studio does not have
# source metadata for them today. They are intentionally left blank rather than
# guessed from program prefixes or study-specific assumptions.
INTENTIONALLY_BLANK_KEYS = {
    "intext",
    "status",
    "selectrungroup",
}

VALID_CLASSES = {"Safety", "Efficacy"}

DOMAIN_CLASS = {
    "AE": "Safety",
    "LB": "Safety",
    "VS": "Safety",
    "EG": "Safety",
    "PE": "Safety",
    "RS": "Efficacy",
    "QS": "Efficacy",
    "FT": "Efficacy",
}

SUPPORTING_DOMAIN_CLASS = {
    "CM": "Safety",
    "MH": "Safety",
    "EX": "Safety",
    "DS": "Safety",
    "DM": "Safety",
    "SE": "Safety",
    "SV": "Safety",
}

SAFETY_KEYWORDS = {
    "adverse event",
    "adverse events",
    "treatment emergent adverse event",
    "treatment emergent adverse events",
    "treatment-emergent adverse event",
    "treatment-emergent adverse events",
    "laboratory",
    "hematology",
    "chemistry",
    "urinalysis",
    "vital sign",
    "vital signs",
    "blood pressure",
    "electrocardiogram",
    "ecg",
    "physical examination",
    "concomitant medication",
    "concomitant medications",
    "prior medication",
    "prior medications",
    "medical history",
    "exposure",
    "disposition",
}

EFFICACY_KEYWORDS = {
    "tumor response",
    "disease response",
    "response evaluation",
    "questionnaire",
    "questionnaires",
    "patient reported",
    "patient-reported",
    "functional test",
    "functional tests",
    "overall response rate",
    "objective response rate",
    "progression free survival",
    "progression-free survival",
    "overall survival",
    "duration of response",
    "time to response",
    "disease control rate",
    "clinical benefit rate",
    "efficacy analysis",
    "best overall response",
    "progression",
}

EFFICACY_ABBREVIATIONS = {"PFS", "OS", "DOR", "ORR"}

SUPPORTED_HEADERS = {
    "program",
    "suffix",
    "name",
    "class",
    "type",
    "number",
    "title1",
    "title2",
    "title3",
    "title4",
    "title5",
    "title6",
    "title7",
    "title8",
    "foot1",
    "foot2",
    "foot3",
    "foot4",
    "foot5",
    "foot6",
    "foot7",
    "foot8",
    "foot9",
    "foot10",
    "intext",
    "sourceadam",
    "sourcesdtm",
    "dev1",
    "dev2",
    "qc1",
    "qc2",
    "qcname",
    "status",
    "selectrungroup",
    "template",
}


class TocError(RuntimeError):
    """Raised when the TOC workbook cannot be created safely."""


def normalize_header(value: Any) -> str:
    return re.sub(r"[^a-z0-9]", "", str(value or "").strip().lower())


def as_text(value: Any) -> str:
    if value is None:
        return ""
    text = str(value).strip()
    if text.endswith(".0") and text[:-2].isdigit():
        return text[:-2]
    return text


def list_text(value: Any) -> str:
    if isinstance(value, list):
        return "|".join(as_text(item) for item in value if as_text(item))
    return as_text(value)


def split_source_datasets(report: dict) -> tuple[str, str]:
    adam = []
    sdtm = []
    datasets = report.get("tab_datasets") or []
    if not isinstance(datasets, list):
        datasets = [datasets]
    for dataset in datasets:
        value = as_text(dataset)
        if not value:
            continue
        if value.upper().startswith("AD"):
            adam.append(value)
        else:
            sdtm.append(value)
    return "|".join(adam), "|".join(sdtm)


def program_name(report: dict) -> str:
    return as_text(report.get("tab_program_name"))


def program_tokens(program: str) -> set[str]:
    return {
        token.upper()
        for token in re.split(r"[^A-Za-z0-9]+", program)
        if token
    }


def program_stem(report: dict) -> str:
    name = program_name(report)
    return re.sub(r"\.sas$", "", name, flags=re.IGNORECASE)


def output_name(report: dict) -> str:
    return program_stem(report)


def output_number(report: dict) -> str:
    value = S.normalize_tlf_number(report.get("tab_number"))
    return re.sub(r"^(table|listing|figure)\s+", "", value,
                  flags=re.IGNORECASE).strip()


def output_type(report: dict) -> str:
    prefix = program_name(report).strip().lower()[:1]
    if prefix == "t":
        return "Table"
    if prefix == "l":
        return "Listing"
    if prefix == "f":
        return "Figure"
    return ""


def contains_keyword(text: str, keywords: set[str]) -> bool:
    normalized = re.sub(r"[^a-z0-9]+", " ", text.lower())
    padded = f" {normalized} "
    return any(f" {keyword.replace('-', ' ')} " in padded
               for keyword in keywords)


def title_text_for_classification(report: dict) -> str:
    return " ".join(ordered_lines(report, "titles", "title_text")[:2])


def classify_report(report: dict) -> str:
    program = program_name(report)
    if "eff" in program.lower():
        return "Efficacy"

    tokens = program_tokens(program)
    for token in tokens:
        if token in DOMAIN_CLASS:
            return DOMAIN_CLASS[token]

    for token in tokens:
        if token in SUPPORTING_DOMAIN_CLASS:
            return SUPPORTING_DOMAIN_CLASS[token]

    title_text = title_text_for_classification(report)
    if contains_keyword(title_text, SAFETY_KEYWORDS):
        return "Safety"

    combined_text = " ".join([program_stem(report), title_text])
    combined_tokens = program_tokens(combined_text)
    if (contains_keyword(combined_text, EFFICACY_KEYWORDS) or
            any(token in EFFICACY_ABBREVIATIONS for token in combined_tokens)):
        return "Efficacy"

    return "Safety"


def ordered_lines(report: dict, key: str, text_key: str) -> list[str]:
    rows = report.get(key) or []
    if not isinstance(rows, list):
        return []

    def row_order(row: Any) -> int:
        if not isinstance(row, dict):
            return 999999
        try:
            return int(row.get("order") or 999999)
        except (TypeError, ValueError):
            return 999999

    out = []
    for row in sorted(rows, key=row_order):
        if isinstance(row, dict):
            text = as_text(row.get(text_key))
        else:
            text = as_text(row)
        if text:
            out.append(text)
    # JM_TF prints every title column; never write a line twice.
    return S.unique_lines(out)


def qc_program_name(report: dict) -> str:
    name = program_name(report)
    if not name:
        return ""
    return "v_" + name


# Match tlf_generate_sas._FOLD_SKIP so TOC rows and the SAS title guard agree.
_FOLD_SKIP = frozenset("–—‒−‘’“” …")


def _rtf_lines(report: dict, key: str, text_key: str) -> list[str]:
    return [T.sas_inline_text(line, _FOLD_SKIP)
            for line in ordered_lines(report, key, text_key)]


def build_toc_row(report: dict) -> dict[str, Any]:
    titles = _rtf_lines(report, "titles", "title_text")
    footnotes = _rtf_lines(report, "footnotes", "footnote_text")
    source_adam, source_sdtm = split_source_datasets(report)
    values: dict[str, Any] = {
        "program": program_name(report),
        "suffix": "",
        "name": output_name(report),
        "class": classify_report(report),
        "type": output_type(report),
        "number": output_number(report),
        "intext": "",
        "sourceadam": source_adam,
        "sourcesdtm": source_sdtm,
        "dev1": "",
        "dev2": "",
        "qc1": "",
        "qc2": "",
        "qcname": qc_program_name(report),
        "status": "",
        "selectrungroup": "",
        "template": as_text(report.get("tab_shell_template")),
    }
    for index in range(1, 9):
        values[f"title{index}"] = titles[index - 1] if len(titles) >= index else ""
    for index in range(1, 11):
        values[f"foot{index}"] = (
            footnotes[index - 1] if len(footnotes) >= index else ""
        )
    return values


def load_workbook_safely(path: Path):
    if not path.exists():
        raise TocError(f"TOC workbook not found: {path.name}")
    try:
        from openpyxl import load_workbook
    except ImportError as exc:  # pragma: no cover - environment dependent
        raise TocError(
            "openpyxl is required to create the TOC workbook."
        ) from exc

    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        return load_workbook(path)


def load_blank_template():
    return load_workbook_safely(TEMPLATE_PATH)


def read_output_headers(ws) -> dict[str, int]:
    headers: dict[str, int] = {}
    for cell in ws[HEADER_ROW]:
        key = normalize_header(cell.value)
        if key:
            headers[key] = cell.column
    if not headers:
        raise TocError("The Outputs sheet does not contain a header row.")

    unknown = sorted(key for key in headers if key not in SUPPORTED_HEADERS)
    if unknown:
        raise TocError(
            "The Outputs sheet contains unsupported TOC columns: " +
            ", ".join(unknown)
        )
    return headers


def output_header_order(ws) -> list[str]:
    return [normalize_header(cell.value) for cell in ws[HEADER_ROW]
            if normalize_header(cell.value)]


def inspect_sample_outputs() -> list[str]:
    sample = load_workbook_safely(SAMPLE_PATH)
    if OUTPUT_SHEET not in sample.sheetnames:
        raise TocError(f"{SAMPLE_PATH.name} has no Outputs sheet.")
    ws = sample[OUTPUT_SHEET]
    headers = read_output_headers(ws)
    order = output_header_order(ws)
    if len(order) != len(headers):
        raise TocError(f"{SAMPLE_PATH.name} Outputs headers are not unique.")
    for row in range(OUTPUT_START_ROW, ws.max_row + 1):
        value = as_text(ws.cell(row=row, column=headers.get("type", 0)).value)
        if value and value not in {"ADaM", "SDTM", "Table", "Listing", "Figure"}:
            raise TocError(
                f"{SAMPLE_PATH.name} contains an unsupported Output Type: " +
                value
            )
    return order


def validate_blank_against_sample(ws, sample_order: list[str]) -> None:
    blank_order = output_header_order(ws)
    if blank_order != sample_order:
        raise TocError(
            f"{TEMPLATE_PATH.name} Outputs columns do not match " +
            f"{SAMPLE_PATH.name}."
        )


def clear_output_rows(ws, max_column: int) -> None:
    for row in range(OUTPUT_START_ROW, ws.max_row + 1):
        for col in range(1, max_column + 1):
            ws.cell(row=row, column=col).value = None


def copy_row_format(ws, source_row: int, target_row: int, max_column: int) -> None:
    if target_row == source_row:
        return
    ws.row_dimensions[target_row].height = ws.row_dimensions[source_row].height
    for col in range(1, max_column + 1):
        source = ws.cell(row=source_row, column=col)
        target = ws.cell(row=target_row, column=col)
        if source.has_style:
            target._style = copy(source._style)
        if source.number_format:
            target.number_format = source.number_format
        if source.alignment:
            target.alignment = copy(source.alignment)
        if source.protection:
            target.protection = copy(source.protection)


def populate_outputs(ws, headers: dict[str, int], reports: list[dict]) -> None:
    reports = [r for r in reports if S.study_status(r)[0] == "active"]
    max_column = max(headers.values())
    clear_output_rows(ws, max_column)
    for index, report in enumerate(reports):
        row_number = OUTPUT_START_ROW + index
        copy_row_format(ws, OUTPUT_START_ROW, row_number, max_column)
        values = build_toc_row(report)
        for key, col in headers.items():
            value = "" if key in DEVELOPER_VERIFIER_KEYS else values.get(key, "")
            ws.cell(row=row_number, column=col).value = value or None

    end_row = max(OUTPUT_START_ROW + len(reports) - 1, DISPLAY_HEADER_ROW)
    if ws.auto_filter and ws.auto_filter.ref:
        from openpyxl.utils import get_column_letter
        ws.auto_filter.ref = f"A{HEADER_ROW}:{get_column_letter(max_column)}{end_row}"


def validate_outputs(ws, headers: dict[str, int], count: int) -> None:
    if OUTPUT_SHEET != ws.title:
        raise TocError("The Outputs sheet could not be prepared.")
    if ws.max_column < len(headers):
        raise TocError("The Outputs sheet does not contain the expected columns.")

    if "class" in headers:
        col = headers["class"]
        for row in range(OUTPUT_START_ROW, OUTPUT_START_ROW + count):
            value = ws.cell(row=row, column=col).value
            if value not in VALID_CLASSES:
                raise TocError(
                    f"Invalid Class value at row {row}: {value!r}"
                )

    for key in DEVELOPER_VERIFIER_KEYS:
        if key in headers:
            col = headers[key]
            for row in range(OUTPUT_START_ROW, OUTPUT_START_ROW + count):
                if ws.cell(row=row, column=col).value not in (None, ""):
                    raise TocError("Developer and verifier cells must be blank.")


def generate(metadata: dict) -> dict[str, Any]:
    if not isinstance(metadata, dict):
        raise TocError("The current TLF Studio session was not provided.")
    reports = metadata.get("reports") or []
    if not isinstance(reports, list):
        raise TocError("The current TLF Studio session has no readable reports.")

    reports = [r for r in reports if S.study_status(r)[0] == "active"]
    sample_order = inspect_sample_outputs()
    wb = load_blank_template()
    if OUTPUT_SHEET not in wb.sheetnames:
        raise TocError(f"{TEMPLATE_PATH.name} has no Outputs sheet.")
    ws = wb[OUTPUT_SHEET]
    validate_blank_against_sample(ws, sample_order)
    headers = read_output_headers(ws)
    populate_outputs(ws, headers, reports)
    validate_outputs(ws, headers, len(reports))

    buffer = io.BytesIO()
    wb.save(buffer)
    return {
        "fileName": FILE_NAME,
        "content": buffer.getvalue(),
        "count": len(reports),
    }

# Existing study TOCs: audit and refresh only title/footnote cells.
TITLE_KEYS = [f"title{i}" for i in range(1, 9)]
FOOT_KEYS = [f"foot{i}" for i in range(1, 11)]
JM_TF_MAX_FOOTNOTES = 8


def _program_key(value: Any) -> str:
    text = as_text(value).lower()
    return text[:-4] if text.endswith(".sas") else text


def _headers_lenient(ws) -> dict[str, int]:
    """Read an existing TOC's headers, allowing columns from other tools."""
    headers = {}
    for cell in ws[HEADER_ROW]:
        key = normalize_header(cell.value)
        if key:
            if key in headers:
                raise TocError(f"The Outputs sheet has duplicate {key} columns.")
            headers[key] = cell.column
    if "program" not in headers:
        raise TocError("The Outputs sheet has no Program column in its header row.")
    return headers


def _toc_rows(ws, headers):
    for row in range(OUTPUT_START_ROW, ws.max_row + 1):
        program = _program_key(ws.cell(row=row, column=headers["program"]).value)
        if program:
            yield row, program


def _cells(ws, headers, row, keys) -> list[str]:
    return [as_text(ws.cell(row=row, column=headers[key]).value)
            for key in keys if key in headers]


def _master_workbook(path):
    try:
        wb = load_workbook_safely(Path(path))
    except TocError:
        raise
    except Exception as exc:
        raise TocError(f"Could not read the TOC workbook: {exc}") from exc
    if OUTPUT_SHEET not in wb.sheetnames:
        wb.close()
        raise TocError("The TOC workbook has no Outputs sheet.")
    return wb


def _metadata_programs(metadata):
    return {_program_key(program_name(r)): r
            for r in (metadata or {}).get("reports") or [] if program_name(r) and S.study_status(r)[0] == "active"}


def audit_toc(path: Path, metadata: dict | None = None) -> list[dict]:
    """Find repeated lines, stale titles/footnotes, overflow and missing rows."""
    wb = _master_workbook(path)
    try:
        ws = wb[OUTPUT_SHEET]
        headers = _headers_lenient(ws)
        by_program = _metadata_programs(metadata)
        findings, seen_programs = [], set()
        for row, program in _toc_rows(ws, headers):
            if program in seen_programs:
                findings.append({"row": row, "program": program,
                                 "rule": "toc_program_repeated",
                                 "detail": "Program occurs more than once in this TOC"})
            seen_programs.add(program)
            report = by_program.get(program)
            for kind, keys, list_key, text_key in (
                    ("title", TITLE_KEYS, "titles", "title_text"),
                    ("footnote", FOOT_KEYS, "footnotes", "footnote_text")):
                current = _cells(ws, headers, row, keys)
                lines = [line for line in current if line]
                unique = S.unique_lines(lines)
                if len(unique) != len(lines):
                    findings.append({"row": row, "program": program,
                                     "rule": f"toc_{kind}_repeated",
                                     "detail": f"{len(lines)} {kind} lines, {len(unique)} distinct"})
                if kind == "footnote" and any(
                        as_text(ws.cell(row=row, column=headers[key]).value)
                        for key in FOOT_KEYS[JM_TF_MAX_FOOTNOTES:] if key in headers):
                    findings.append({"row": row, "program": program,
                                     "rule": "toc_footnote_overflow",
                                     "detail": f"Footnotes after Foot{JM_TF_MAX_FOOTNOTES} are not printed by %JM_TF"})
                expected = _rtf_lines(report, list_key, text_key) if report else []
                if expected and unique != expected:
                    findings.append({"row": row, "program": program,
                                     "rule": f"toc_{list_key}_differ",
                                     "detail": f"TOC {unique!r} vs TLF Studio {expected!r}"})
                if expected and len(expected) > len(current):
                    findings.append({"row": row, "program": program,
                                     "rule": f"toc_{kind}_capacity",
                                     "detail": f"{len(expected)} metadata lines, but only {len(current)} TOC columns"})
        for program in sorted(set(by_program) - seen_programs):
            findings.append({"row": None, "program": program, "rule": "toc_row_missing",
                             "detail": "report is not in this TOC"})
        return findings
    finally:
        wb.close()


def refresh_toc(path: Path, metadata: dict | None, out_path: Path, *,
                programs: set[str] | None = None, identity: bool = False) -> dict:
    """Refresh known rows from metadata; deduplicate other rows' own lines.

    Preserve empty metadata lists' master text. Keep all rows, other cells,
    sheets and styles. Reject insufficient columns rather than dropping text.
    With programs, touch only those rows and never delete rows. Identity also
    refreshes their Type and Number from metadata.
    """
    import os
    import tempfile

    wb = _master_workbook(path)
    temporary = None
    try:
        ws = wb[OUTPUT_SHEET]
        headers = _headers_lenient(ws)
        by_program = _metadata_programs(metadata)
        excluded = {_program_key(program_name(r)) for r in (metadata or {}).get("reports", [])
                    if S.study_status(r)[0] == "not_applicable"}
        if programs is None:
            for row, program in reversed(list(_toc_rows(ws, headers))):
                if program in excluded:
                    ws.delete_rows(row)
        changed_rows = set()
        kept = set()
        for row, program in _toc_rows(ws, headers):
            if programs is not None and program not in programs:
                continue
            report = by_program.get(program)
            if programs is not None and report is None:
                continue
            if identity and report:
                values = build_toc_row(report)
                for key in ("type", "number"):
                    if key not in headers:
                        continue
                    cell = ws.cell(row, headers[key])
                    current = as_text(cell.value)
                    if not values[key]:
                        if current:
                            kept.add(f"{program} {key}")
                    elif current != values[key]:
                        cell.value = values[key]
                        changed_rows.add(row)
            for keys, list_key, text_key in ((TITLE_KEYS, "titles", "title_text"),
                                             (FOOT_KEYS, "footnotes", "footnote_text")):
                present = [key for key in keys if key in headers]
                current = _cells(ws, headers, row, present)
                wanted = _rtf_lines(report, list_key, text_key) if report else []
                if programs is not None and not wanted:
                    if any(current):
                        kept.add(f"{program} {list_key}")
                    continue
                lines = wanted or S.unique_lines([value for value in current if value])
                if len(lines) > len(present):
                    raise TocError(f"{program}: {len(lines)} {list_key} need more than the "
                                   f"{len(present)} available TOC columns; nothing was written.")
                new = lines + [""] * (len(present) - len(lines))
                if new != current:
                    for key, value in zip(present, new):
                        ws.cell(row=row, column=headers[key]).value = value or None
                    changed_rows.add(row)
        out_path = Path(out_path)
        # Saving via a sibling temporary file also supports --out = --refresh.
        with tempfile.NamedTemporaryFile(dir=out_path.parent, suffix=".xlsx", delete=False) as handle:
            temporary = Path(handle.name)
        wb.save(temporary)
        os.replace(temporary, out_path)
        return {"changedRows": len(changed_rows), "path": str(out_path), "kept": sorted(kept)}
    finally:
        wb.close()
        if temporary is not None:
            temporary.unlink(missing_ok=True)
