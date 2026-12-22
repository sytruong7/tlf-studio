# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- import ``templates/TLF_Spec_Template.xlsx`` into the TLF Studio file.

Reads the three sheets of the source workbook and writes the TLF Studio file
and its companion documents under ``data/``. Safe to re-run: it rewrites the metadata, schema and
template documents, and appends one entry to the change log.

    python tlf_studio.py import
    python python/tlf_import_excel.py --workbook templates/TLF_Spec_Template.xlsx

To rebuild only ``data/tlf_schema.json`` (field labels and the Info-sheet
descriptions) without touching the study metadata:

    python python/tlf_import_excel.py --schema-only --data-dir data

Row order inside a report is the workbook's row order, and it is preserved as
an explicit ``order`` field so nothing downstream depends on JSON array order
surviving an edit.
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S  # noqa: E402
import tlf_analysis_spec as A  # noqa: E402
import tlf_paths as P  # noqa: E402
import tlf_text as T  # noqa: E402


class ImportError_(RuntimeError):
    """Raised when the workbook cannot be read or is missing a sheet."""


# ---------------------------------------------------------------------------
# Workbook reading
# ---------------------------------------------------------------------------

def _load_workbook(path: Path):
    try:
        import openpyxl
    except ImportError as exc:  # pragma: no cover - environment dependent
        raise ImportError_(
            "openpyxl is required to import the workbook. Install it with "
            "`pip install openpyxl`."
        ) from exc

    if not path.exists():
        raise ImportError_(f"Workbook not found: {path}")

    import warnings
    with warnings.catch_warnings():
        # openpyxl warns about the workbook's data-validation extension, which
        # we neither read nor rewrite.
        warnings.simplefilter("ignore")
        return openpyxl.load_workbook(path, data_only=True)


def _sheet_rows(wb, name: str) -> list[dict]:
    if name not in wb.sheetnames:
        raise ImportError_(f"Sheet '{name}' not found in workbook.")
    ws = wb[name]
    rows = list(ws.iter_rows(values_only=True))
    if not rows:
        return []
    header = [S.as_text(h) for h in rows[0]]
    out = []
    for raw in rows[1:]:
        record = {}
        for col, value in zip(header, raw):
            if col:
                record[col] = value
        if any(not S.blank(v) for v in record.values()):
            out.append(record)
    return out


def read_info_descriptions(wb) -> dict:
    """Column-name -> description text, from both halves of the Info sheet.

    The sheet lays the two field sets out side by side: columns A/B document
    Tab_Parameters, columns C/D document Row_Parameters.
    """
    if S.SHEET_INFO not in wb.sheetnames:
        return {}
    ws = wb[S.SHEET_INFO]
    out: dict[str, str] = {}
    for row in list(ws.iter_rows(values_only=True))[1:]:
        cells = [S.as_text(c) for c in row]
        for name_idx, desc_idx in ((0, 1), (2, 3)):
            if len(cells) > desc_idx and cells[name_idx] and cells[desc_idx]:
                # Collapse stray double spaces and line breaks for the UI.
                out[cells[name_idx]] = " ".join(cells[desc_idx].split())
    return out


# ---------------------------------------------------------------------------
# Cell -> JSON value
# ---------------------------------------------------------------------------

def _tab_value(key: str, raw):
    if key in S.PIPE_TAB_FIELDS:
        return S.split_pipe(raw, keep_nbsp=(key == "tab_box"))
    if key in S.INT_TAB_FIELDS:
        return S.as_int(raw)
    return S.as_text(raw)


def _row_value(key: str, raw):
    if key in S.INT_ROW_FIELDS:
        return S.as_int(raw)
    text = S.as_text(raw)
    if key == "row_summary":
        # The workbook has trailing spaces on several 'count ' cells.
        return text.strip().lower()
    return text


def _tab_record(raw: dict) -> dict:
    out = {}
    for excel_col, value in raw.items():
        key = S.TAB_EXCEL_TO_KEY.get(excel_col.strip().lower())
        if key:
            out[key] = _tab_value(key, value)
    # Trailing spaces and unpadded components in Tab_Number are common in the
    # workbook and would break the join to Row_Parameters.
    out["tab_number"] = S.normalize_tlf_number(out.get("tab_number", ""))
    # Program names are lower-cased on the way in. The workbook's mixed case
    # (t-TEAE-DBRW-SAF) carries no meaning, and it is what generated filenames
    # and macro names are derived from. Dataset names, population flags,
    # shell templates and Tab_Number keep their case -- those are real SAS and
    # clinical identifiers.
    out["tab_program_name"] = S.as_text(
        out.get("tab_program_name", "")).strip().lower()
    for f in S.TAB_FIELDS:
        out.setdefault(f["key"], [] if f["key"] in S.PIPE_TAB_FIELDS
                       else (None if f["key"] in S.INT_TAB_FIELDS else ""))
    return out


def _row_record(raw: dict, order: int) -> dict:
    out = {"order": order}
    for excel_col, value in raw.items():
        key = S.ROW_EXCEL_TO_KEY.get(excel_col.strip().lower())
        if key:
            out[key] = _row_value(key, value)
    for f in S.ROW_FIELDS:
        out.setdefault(f["key"], None if f["key"] in S.INT_ROW_FIELDS else "")
    return out


def _strip_empty(record: dict, int_fields: set) -> dict:
    """Drop keys that carry no information, keeping the JSON readable.

    ``order``, ``tab_number`` and ``row_summary`` are always kept so a row is
    still identifiable at a glance in the file.
    """
    keep_always = {"order", "tab_number", "row_summary", "row_block"}
    out = {}
    for k, v in record.items():
        if k in keep_always:
            out[k] = v
        elif isinstance(v, list):
            if v:
                out[k] = v
        elif k in int_fields:
            if v is not None:
                out[k] = v
        elif not S.blank(v):
            out[k] = v
    return out


# ---------------------------------------------------------------------------
# Import
# ---------------------------------------------------------------------------

def build_metadata(wb, source_name: str) -> dict:
    """Assemble the ``tlf_metadata.json`` document from an open workbook."""
    tab_rows = _sheet_rows(wb, S.SHEET_TAB)
    row_rows = _sheet_rows(wb, S.SHEET_ROW)

    reports: list[dict] = []
    index: dict[str, dict] = {}
    for raw in tab_rows:
        rec = _tab_record(raw)
        if not rec["tab_number"]:
            continue
        rec["rows"] = []
        reports.append(rec)
        index[rec["tab_number"].lower()] = rec

    orphans: list[dict] = []
    counters: dict[str, int] = {}
    for raw in row_rows:
        tab_number = S.normalize_tlf_number(raw.get("Tab_Number", ""))
        target = index.get(tab_number.lower())
        if target is None:
            orphans.append({"tab_number": tab_number,
                            "row_text": S.as_text(raw.get("Row_Text", ""))})
            continue
        key = tab_number.lower()
        counters[key] = counters.get(key, 0) + 1
        rec = _row_record(raw, counters[key])
        rec.pop("tab_number", None)  # implied by nesting
        target["rows"].append(_strip_empty(rec, S.INT_ROW_FIELDS))

    clean_reports = []
    for rec in reports:
        rows = rec.pop("rows")
        out = _strip_empty(rec, S.INT_TAB_FIELDS)
        out["rows"] = rows
        clean_reports.append(out)

    for report in clean_reports:
        # Import old workbooks without carrying their replacement characters
        # into newly generated SAS programs.
        name = report.get("tab_program_name") or ""
        path = P.template_dir() / (name if name.endswith(".sas") else name + ".sas")
        source = T.read_sas_source(path) if path.is_file() else ""
        T.repair_report_text(report, source)

    return {
        "version": S.SCHEMA_VERSION,
        "source": source_name,
        "project_id": "default",
        "reports": clean_reports,
        "_import_warnings": orphans,
    }


def write_json(path: Path, document: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(document, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )


def write_bootstrap(data_dir: Path, documents: dict) -> None:
    """Write ``data/tlf_bootstrap.js``, the file:// fallback for the browser.

    ``fetch()`` refuses ``file://`` URLs in every current browser, and opening
    index.html straight off disk is a normal way to use this tool. Mirroring
    the JSON into a plain script tag costs one generated file and removes the
    need for a local web server. When the folder is served over HTTP the JSON
    is fetched and wins; this is only the fallback.
    """
    payload = json.dumps(documents, indent=2, ensure_ascii=False)
    # REUSE-IgnoreStart
    (data_dir / "tlf_bootstrap.js").write_text(
        "/* SPDX-License-Identifier: Apache-2.0\n"
        " * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.\n"
        # REUSE-IgnoreEnd
        " * Generated by python/tlf_import_excel.py -- do not edit.\n"
        " * Fallback copies of data/*.json for opening index.html over\n"
        " * file://, where fetch() cannot read a local file. Regenerate with\n"
        " *   python tlf_studio.py import\n"
        " */\n"
        "window.TLF_BOOTSTRAP = " + payload + ";\n",
        encoding="utf-8",
    )


def append_change_log(path: Path, entry: dict, limit: int = 200) -> None:
    """Prepend an entry to the change log, keeping the newest ``limit``."""
    if path.exists():
        try:
            doc = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            doc = {}
    else:
        doc = {}
    entries = doc.get("entries") or []
    entries.insert(0, entry)
    write_json(path, {"version": S.SCHEMA_VERSION, "entries": entries[:limit]})


def write_schema_only(workbook: Path, data_dir: Path) -> Path:
    """Rebuild ``data/tlf_schema.json`` from the workbook's Info sheet only.

    The metadata, templates and change log are left alone. The file://
    fallback ``tlf_bootstrap.js`` is refreshed with the new schema.
    """
    wb = _load_workbook(workbook)
    descriptions = read_info_descriptions(wb)
    schema = S.schema_document(descriptions)
    path = data_dir / "tlf_schema.json"
    write_json(path, schema)

    def existing(name, default):
        try:
            return json.loads((data_dir / name).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return default
    write_bootstrap(data_dir, {
        "metadata": existing("tlf_metadata.json", {"reports": []}),
        "schema": schema,
        "templates": existing("tlf_templates.json", {}),
        "projects": existing("tlf_projects.json", {}),
    })
    return path


def import_workbook(workbook: Path, data_dir: Path, log: bool = True) -> dict:
    """Read ``workbook`` and write every JSON document under ``data_dir``."""
    wb = _load_workbook(workbook)
    metadata = A.migrate_document(
        build_metadata(wb, workbook.name),
        workbook.parent,
    )
    descriptions = read_info_descriptions(wb)
    schema = S.schema_document(descriptions)
    templates = S.templates_document()

    write_json(data_dir / "tlf_metadata.json", metadata)
    write_json(data_dir / "tlf_schema.json", schema)
    write_json(data_dir / "tlf_templates.json", templates)

    projects_path = data_dir / "tlf_projects.json"
    if not projects_path.exists():
        write_json(projects_path, {
            "version": S.SCHEMA_VERSION,
            "active": "default",
            "projects": [{
                "id": "default",
                "label": "TLF Spec Template",
                "description": "Imported from templates/TLF_Spec_Template.xlsx.",
                "metadata_file": "tlf_metadata.json",
            }],
        })
    projects = json.loads(projects_path.read_text(encoding="utf-8"))

    write_bootstrap(data_dir, {
        "metadata": metadata,
        "schema": schema,
        "templates": templates,
        "projects": projects,
    })

    if log:
        append_change_log(data_dir / "tlf_change_log.json", {
            "timestamp": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "actor": "tlf_import_excel",
            "action": "import",
            "detail": (
                f"Imported {len(metadata['reports'])} reports and "
                f"{sum(len(r['rows']) for r in metadata['reports'])} rows "
                f"from {workbook.name}."
            ),
        })

    return metadata


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main(argv=None) -> int:
    root = P.work_dir()
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    ap.add_argument("--workbook", type=Path,
                    default=P.template_file(S.SOURCE_WORKBOOK),
                    help="Path to the source Excel workbook.")
    ap.add_argument("--data-dir", type=Path, default=root / "data",
                    help="Directory to write the TLF Studio file into.")
    ap.add_argument("--no-log", action="store_true",
                    help="Skip appending to tlf_change_log.json.")
    ap.add_argument("--schema-only", action="store_true",
                    help="Rebuild only tlf_schema.json (and the bootstrap); "
                         "leave the study metadata unchanged.")
    args = ap.parse_args(argv)

    if args.schema_only:
        try:
            path = write_schema_only(args.workbook, args.data_dir)
        except ImportError_ as exc:
            print(f"error: {exc}", file=sys.stderr)
            return 2
        print(f"Rebuilt {path}")
        return 0

    try:
        metadata = import_workbook(args.workbook, args.data_dir,
                                   log=not args.no_log)
    except ImportError_ as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    reports = metadata["reports"]
    rows = sum(len(r["rows"]) for r in reports)
    print(f"Imported {len(reports)} reports / {rows} rows -> {args.data_dir}")
    for warn in metadata.get("_import_warnings", []):
        print(f"  warning: row references unknown report "
              f"{warn['tab_number']!r} ({warn['row_text']!r})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
