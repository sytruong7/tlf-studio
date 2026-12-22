# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- normalisation and validation.

Two jobs, deliberately separate:

``normalize_report``
    Applies exactly the defaulting that ``macros/jm_read_tlf_meta.sas`` applies
    when it reads the workbook -- first-column width, carried-forward
    denominator conditions, block numbers, denominator ordering, indent, count
    variable, percent display and summary decimals. The generator consumes the
    normalised report, never the raw one.

``validate_report``
    Reports problems as ``errors`` (generation is refused) and ``warnings``
    (generation proceeds). Drafting incomplete metadata is expected, so the
    bar for an error is "the generated SAS would be wrong or would not run",
    not "a field is empty".

``js/tlf-validation.js`` implements the same rule set for immediate feedback in
the browser. When a rule changes here, change it there too -- the rule ids are
identical on both sides so they can be diffed.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S  # noqa: E402
import tlf_text as T  # noqa: E402

ERROR = "error"
WARNING = "warning"

#: Row variables that a SOC/PT or PT-only shell normally groups on. Used only
#: to raise a warning -- study-specific variable names are legitimate.
HIERARCHY_VARS = (
    "aebodsys", "aedecod", "cmatc4", "cmdecod", "mhbodsys", "mhdecod",
    "cmtext", "atc4", "soc", "pt",
)
SAS_NAME_RE = re.compile(r"\b[A-Za-z_][A-Za-z0-9_]*\b")


class Issue:
    """A single validation finding."""

    __slots__ = ("severity", "rule", "message", "field", "row_order")

    def __init__(self, severity, rule, message, field=None, row_order=None):
        self.severity = severity
        self.rule = rule
        self.message = message
        self.field = field
        self.row_order = row_order

    def to_dict(self) -> dict:
        d = {"severity": self.severity, "rule": self.rule,
             "message": self.message}
        if self.field:
            d["field"] = self.field
        if self.row_order is not None:
            d["row"] = self.row_order
        return d

    def __repr__(self) -> str:  # pragma: no cover - debugging aid
        where = f" row {self.row_order}" if self.row_order is not None else ""
        return f"<{self.severity} {self.rule}{where}: {self.message}>"


# ---------------------------------------------------------------------------
# SAS expressions held in metadata
#
# Generated programs resolve every piece of metadata at generation time and
# take no macro parameters, so a macro variable reference written into a
# WHERE condition or a variable list (for example ``&pop_flag.``, copied from
# a legacy template's JM_BIGN call) is emitted verbatim and fails at run time
# with "Apparent symbolic reference ... not resolved". These helpers let the
# validator refuse such metadata instead.
# ---------------------------------------------------------------------------

#: (field, label, is a WHERE condition) for row fields emitted as SAS code.
ROW_CODE_FIELDS = (
    ("row_where", "Row_Where", True),
    ("row_bign_where", "Row_BIGN_Where", True),
    ("row_var", "Row_Var", False),
    ("row_byvar", "Row_Byvar", False),
    ("row_count_var", "Row_Count_Var", False),
    ("row_fmt", "Row_Fmt", False),
    ("row_byfmt", "Row_Byfmt", False),
)
TAB_CODE_FIELDS = (
    ("tab_trtn", "Tab_TrtN"), ("tab_trt", "Tab_Trt"), ("tab_by_var", "Tab_By_Var"),
)
_MACRO_NAME_RE = re.compile(r"&+([A-Za-z_][A-Za-z0-9_]*)")
_WHERE_OPERATORS = {"and", "or", "in", "ne", "eq", "gt", "lt", "ge", "le"}
_LEADING_OPERATOR_RE = re.compile(r"^(?:[=<>]|[\^~]=|(?:%s)\b)" % "|".join(sorted(_WHERE_OPERATORS)), re.I)
_TRAILING_OPERATOR_RE = re.compile(r"(?:[=<>]|\b(?:%s|not))$" % "|".join(sorted(_WHERE_OPERATORS)), re.I)


def macro_references(text) -> tuple[list, list]:
    """Macro variable names SAS would try to resolve in ``text``.

    Returns ``(bare, quoted)``: names outside any quoted literal, and names
    inside a double-quoted literal, each upper-cased, de-duplicated and in
    first-seen order. Single-quoted literals never resolve and are ignored.
    """
    text = "" if text is None else str(text)
    bare: list = []
    quoted: list = []
    quote = ""
    index = 0
    while index < len(text):
        char = text[index]
        if quote:
            if char == quote:
                quote = ""
            elif quote == '"' and char == "&":
                match = _MACRO_NAME_RE.match(text, index)
                if match:
                    if match.group(1).upper() not in quoted:
                        quoted.append(match.group(1).upper())
                    index = match.end()
                    continue
        elif char in ("'", '"'):
            quote = char
        elif char == "&":
            match = _MACRO_NAME_RE.match(text, index)
            if match:
                if match.group(1).upper() not in bare:
                    bare.append(match.group(1).upper())
                index = match.end()
                continue
        index += 1
    return bare, quoted


def where_is_incomplete(text) -> bool:
    """True when a WHERE condition starts or ends with a dangling operator."""
    text = "" if text is None else str(text)
    text = re.sub(r"'(?:''|[^'])*'", "'x'", text)
    text = re.sub(r'"(?:""|[^"])*"', "'x'", text).strip()
    while text.startswith("(") or text.endswith(")"):
        stripped = text.lstrip("( ").rstrip(") ")
        if stripped == text:
            break
        text = stripped
    if not text:
        return False
    return bool(_LEADING_OPERATOR_RE.match(text) or _TRAILING_OPERATOR_RE.search(text))


def _expression_issues(value, label: str, field: str, is_where: bool,
                       order=None) -> list:
    issues = []
    bare, quoted = macro_references(value)
    if bare:
        names = ", ".join("&" + name for name in bare)
        issues.append(Issue(
            ERROR, "macro_reference_unresolved",
            f"{label} references macro variable {names}, which the generated "
            "program does not define. Generated SAS takes no macro parameters; "
            "enter the literal value (for example saffl = \"Y\").",
            field, order))
    if quoted:
        names = ", ".join("&" + name for name in quoted)
        issues.append(Issue(
            WARNING, "macro_reference_in_literal",
            f"{label} has {names} inside a double-quoted string, which SAS "
            "will try to resolve as a macro variable. Use single quotes for "
            "a literal ampersand.", field, order))
    if is_where and not bare and where_is_incomplete(value):
        issues.append(Issue(
            ERROR, "where_expression_incomplete",
            f"{label} is not a complete condition ({S.as_text(value).strip()}): "
            "it starts or ends with an operator.", field, order))
    return issues

# ---------------------------------------------------------------------------
# Normalisation
# ---------------------------------------------------------------------------

def _text(rec: dict, key: str) -> str:
    return S.as_text(rec.get(key, "")).strip()


def _sas_variables(text) -> set[str]:
    if isinstance(text, list):
        text = " ".join(str(part) for part in text)
    else:
        text = "" if text is None else str(text)
    text = re.sub(r"'(?:''|[^'])*'", " ", text)
    text = re.sub(r'"(?:""|[^"])*"', " ", text)
    found = set()
    for token in SAS_NAME_RE.findall(text):
        low = token.lower()
        if low not in {"and", "or", "not", "in", "ne", "eq", "gt", "lt", "ge", "le"}:
            found.add(low)
    return found


def _list(rec: dict, key: str) -> list:
    value = rec.get(key)
    keep_nbsp = key == "tab_box"
    if isinstance(value, list):
        return [str(v).strip(S.ASCII_SPACE) if keep_nbsp else str(v).strip()
                for v in value if str(v).strip()]
    return S.split_pipe(value, keep_nbsp=keep_nbsp)


def normalize_report(report: dict) -> dict:
    """Return a deep-ish copy of ``report`` with SAS defaulting applied.

    The input is never mutated: the editor holds the user's literal metadata
    and the generator holds the defaulted view, and conflating the two makes
    "why did my blank field become 55" impossible to answer.
    """
    out = dict(report)
    # The JSON omits blank fields to stay readable, so fill the gaps before
    # anything downstream indexes into the report.
    for field in S.TAB_FIELDS:
        key = field["key"]
        if key not in out:
            out[key] = [] if key in S.PIPE_TAB_FIELDS else (
                None if key in S.INT_TAB_FIELDS else "")
    out["tab_number"] = S.normalize_tlf_number(_text(report, "tab_number"))
    out["tab_program_name"] = _text(report, "tab_program_name")
    out["tab_description"] = _text(report, "tab_description")
    out["tab_baseline_visitn"] = _text(report, "tab_baseline_visitn")
    out["tab_page_by_var"] = _text(report, "tab_page_by_var")
    out["tab_by_label"] = _text(report, "tab_by_label")
    if _text(report, "tab_breakvar").lower() == "jm_aval_label":
        out["tab_breakvar"] = "aval_label"

    for key in S.PIPE_TAB_FIELDS:
        out[key] = _list(report, key)

    # Tab_FirstCol_NChar defaults to 55 (jm_read_tlf_meta.sas, spec 1).
    fcw = S.as_int(report.get("tab_firstcol_nchar"))
    out["tab_firstcol_nchar"] = 55 if fcw is None else fcw

    # JM_PGBRK falls back to 14 when the page size is blank.
    page = S.as_int(report.get("tab_page_size"))
    out["tab_page_size"] = 14 if page is None else page

    out["tab_shell_template"] = _text(report, "tab_shell_template").upper()
    out["tab_sort_ord"] = _text(report, "tab_sort_ord").upper()
    out["tab_total_trt"] = _text(report, "tab_total_trt").upper() or "N"
    out["tab_continued_text"] = _text(report, "tab_continued_text").upper()
    out["tab_event_count_yn"] = _text(report, "tab_event_count_yn").upper()
    out["tab_club_trt"] = _text(report, "tab_club_trt").upper()
    out["tab_club_trt_values"] = _text(report, "tab_club_trt_values")
    out["tab_club_trtn"] = S.as_int(report.get("tab_club_trtn"))
    out["tab_stat_layout"] = _text(report, "tab_stat_layout").upper()
    out["tab_subgrp_var"] = _text(report, "tab_subgrp_var").lower()
    out["tab_subgrp_fmt"] = _text(report, "tab_subgrp_fmt").rstrip(".")
    out["tab_subgrp_label"] = _text(report, "tab_subgrp_label")

    # FREQ sorting picks the total column when there is one, else the first.
    sort_trt = S.as_int(report.get("tab_sort_trt"))
    if out["tab_sort_ord"] == "FREQ" and sort_trt is None:
        sort_trt = 99 if out["tab_total_trt"] == "Y" else 1
    out["tab_sort_trt"] = sort_trt

    # One population filter is reused across every dataset, matching the SAS
    # step's `%if &ntab_pop. gt 1` branch.
    datasets, pops = out["tab_datasets"], out["tab_pop"]
    if datasets and len(pops) == 1:
        out["tab_pop_effective"] = [pops[0]] * len(datasets)
        out["tab_pop_reused"] = len(datasets) > 1
    else:
        out["tab_pop_effective"] = list(pops)
        out["tab_pop_reused"] = False

    out["titles"] = _normalize_ordered(
        report.get("titles") or [],
        {"title_type": "title", "title_align": "center"},
        "title_text",
    )
    out["footnotes"] = _normalize_ordered(
        report.get("footnotes") or [],
        {"footnote_type": "footnote"},
        "footnote_text",
    )
    out["rows"] = _normalize_rows(report.get("rows") or [])
    out["denominators"] = _denominators(out["rows"])
    return out


def _normalize_ordered(records: list, defaults: dict, text_key: str) -> list:
    """Renumber an ordered list (titles, footnotes) and apply its defaults.

    Position is the meaning here -- title 1 prints above title 2 -- so the
    list is sorted by its stored ``order`` and then renumbered from 1, the
    same contract ``_normalize_rows`` works to. Mirrors ``normalizeOrdered``
    in js/tlf-validation.js.
    """
    ordered = sorted(
        records,
        key=lambda r: (S.as_int(r.get("order")) is None,
                       S.as_int(r.get("order")) or 0),
    )
    out = []
    for index, raw in enumerate(ordered):
        record = dict(raw)
        record["order"] = index + 1
        for key, fallback in defaults.items():
            # Lower-cased: the vocabularies are lower case, and "Title" typed
            # into Excel should not read as a bad value.
            record[key] = _text(raw, key).lower() or fallback
        record[text_key] = _text(raw, text_key)
        out.append(record)
    return out


def _is_hierarchy_term(row: dict, all_rows) -> bool:
    """True when this row is the term level of a two-level count table."""
    by = S.as_text(row.get("row_byvar")).strip().lower()
    var = S.as_text(row.get("row_var")).lower()
    if S.as_text(row.get("row_summary")).lower() != "count":
        return False
    if not by or " " in by or by == var:
        return False
    for other in all_rows or []:
        if S.as_text(other.get("row_summary")).lower() != "count":
            continue
        if S.as_text(other.get("row_byvar")).strip():
            continue
        if S.as_text(other.get("row_var")).lower() == by:
            return True
    return False


_DICTIONARY_TERM_RE = re.compile(
    r"^(?:\w*decod|\w*bodsys|(?:ae|mh|ce)(?:soc|llt|hlt|hlgt)|cmatc[1-4]|cmclas)$",
    re.I)


def _pinned_to_one_value(variable: str, where: str) -> bool:
    """Row_Where fixes VARIABLE to one value (e.g. trtemfl='Y')."""
    name = re.escape(variable.strip())
    return bool(re.search(
        rf"(?<![\w.]){name}\s*(?:=|\beq\b)\s*(?:'[^']*'|\"[^\"]*\"|-?\d)",
        where or "", re.I))


def is_self_grouped_list(row: dict) -> bool:
    """A count that lists every value of Row_Var, grouped by Row_Var itself.

    Row_Var=PARAM with Row_Byvar=PARAM (the C-SSRS pattern): JM_AVAL_COUNT
    returns one line per value, labelled with the value. Row_Where must not
    pin the variable to a single value -- Row_Var=TRTEMFL, Row_Byvar=TRTEMFL,
    Row_Where trtemfl='Y' is a one-line flag count whose line is Row_Text.
    """
    var = S.as_text(row.get("row_var")).strip()
    by = S.as_text(row.get("row_byvar")).strip()
    return (S.as_text(row.get("row_summary")).lower() == "count"
            and bool(var) and " " not in by and by.lower() == var.lower()
            # Dictionary terms (AEBODSYS, AEDECOD, ...) grouped by themselves
            # are SOC/PT hierarchy levels, which have their own label rules.
            and not _DICTIONARY_TERM_RE.match(var)
            and not _pinned_to_one_value(var, S.as_text(row.get("row_where"))))


def is_label_line_value_list(row: dict) -> bool:
    """A count under a label line that lists the values of Row_Var.

    Row_Label_Line=Y emits a Row_Text heading above the block. A count with
    no Row_Fmt or Row_Byvar prints the values of Row_Var below that heading;
    those values are indented under it, like formatted categories.
    """
    return (S.as_text(row.get("row_summary")).lower() == "count"
            and bool(S.as_text(row.get("row_var")).strip())
            and S.as_text(row.get("row_label_line")).upper() == "Y"
            and not S.as_text(row.get("row_fmt")).strip()
            and not S.as_text(row.get("row_byvar")).strip())


def _is_multiline_block(row: dict) -> bool:
    """A block that produces several report lines under one Row_Text.

    - summ: n / Mean (SD) / Median / Q1, Q3 / Min, Max
    - count with Row_Fmt: one line per formatted category
    - count listing every value of Row_Var grouped by itself (see
      is_self_grouped_list)
    Other rows with Row_Byvar are left alone; the SOC/PT, PT-only, AE-max
    and by-group paths have their own label rules.
    """
    if not row.get("row_var"):
        return False
    if row.get("row_byvar"):
        return is_self_grouped_list(row)
    if row.get("row_summary") == "summ":
        return True
    return row.get("row_summary") == "count" and bool(row.get("row_fmt"))

def _categories_share_row_text(row: dict) -> bool:
    return (row.get("row_summary") == "count" and bool(row.get("row_var"))
            and bool(row.get("row_text")) and not row.get("row_label_line")
            and not row.get("row_fmt") and not row.get("row_where")
            and not row.get("row_byvar")
            and not _DICTIONARY_TERM_RE.match(row["row_var"].strip()))


def _has_soc_pt_shape(rows) -> bool:
    return any(_is_hierarchy_term(row, rows) for row in rows or [])


def _has_ae_max_shape(report: dict) -> bool:
    """Detect maximum-variable count rows at group and group+term levels.

    JM_AVAL_COUNT keeps the counted level in GRPVAR, while JM_AVAL_NAMEC
    holds the group value. The AE-max layout includes GRPVAR in the transpose.
    """
    maxvar = S.as_text(report.get("tab_ae_maxvar")).strip().lower()
    if not maxvar:
        return False
    counts = [row for row in report.get("rows") or []
              if row.get("row_summary") == "count" and row.get("row_var")]
    if not counts or not all(
            S.as_text(row.get("row_var")).strip().lower() == maxvar
            and S.as_text(row.get("row_byvar")).strip()
            for row in counts):
        return False
    shapes = {tuple(S.as_text(row.get("row_byvar")).lower().split())
              for row in counts}
    return any(len(longer) == len(shorter) + 1 and longer[:-1] == shorter
               for longer in shapes for shorter in shapes)


def inferred_template(report: dict) -> tuple[str, str]:
    """Suggest a shell from row structure when no explicit template is set."""
    rows = report.get("rows") or []
    if _has_ae_max_shape(report):
        return ("AE_SOC_PT_MAXSEV",
                "every count row counts Tab_AE_MaxVar within Row_Byvar groups")
    if _has_soc_pt_shape(rows):
        return "SOC_PT", "Row_Byvar links count rows into a two-level hierarchy"
    summary_rows = [row for row in rows if row.get("row_summary") == "summ"]
    if summary_rows:
        text = " ".join([S.as_text(report.get("tab_by_var"))] +
                        [S.as_text(row.get("row_byvar")) for row in summary_rows])
        variables = set(_sas_variables(text))
        if variables & {"paramn", "paramcd", "param"} and {"avisitn", "avisit"} <= variables:
            return "DESC_PARAM_VISIT", "parameter and visit by-variable shape"
    return "", ""


def _normalize_rows(rows: list) -> list:
    """Apply row defaulting in metadata order."""
    ordered = sorted(
        rows,
        key=lambda r: (S.as_int(r.get("order")) if S.as_int(r.get("order")) is not None
                       else 10**6),
    )
    carried = ""
    out = []
    for index, raw in enumerate(ordered, start=1):
        row = dict(raw)
        for field in S.ROW_FIELDS:
            key = field["key"]
            if key not in row:
                row[key] = None if key in S.INT_ROW_FIELDS else ""
        row["order"] = index
        # BLOCK_NUM is positional within the report, independent of Row_Block.
        row["block_num"] = index
        row["jm_block"] = 100 + index

        row["row_summary"] = _text(raw, "row_summary").lower()
        row["row_label_line"] = _text(raw, "row_label_line").upper()
        row["row_value_label"] = _text(raw, "row_value_label").upper()
        row["row_col_label"] = _text(raw, "row_col_label")
        row["row_pct"] = _text(raw, "row_pct").upper()
        row["row_total_only"] = _text(raw, "row_total_only").upper()
        row["row_var"] = _text(raw, "row_var")
        row["row_fmt"] = _text(raw, "row_fmt")
        row["row_byvar"] = _text(raw, "row_byvar")
        row["row_byfmt"] = _text(raw, "row_byfmt")
        row["row_where"] = _text(raw, "row_where")
        row["row_text"] = S.as_text(raw.get("row_text", ""))
        row["row_var_dsin"] = _text(raw, "row_var_dsin")

        # Carry the last non-blank denominator forward.
        bign = _text(raw, "row_bign_where")
        if bign:
            carried = bign
        row["row_bign_where"] = bign or carried

        has_var = bool(row["row_var"])
        if has_var:
            indent = S.as_int(raw.get("row_indent"))
            if indent is None:
                # Label lines that carry a format sit one level in, and so do
                # term rows of a two-level count table.
                indent = 2 if (
                    (row["row_label_line"] == "Y" and row["row_fmt"])
                    or _is_hierarchy_term(row, ordered)
                ) else 0
            row["row_indent"] = indent
            row["row_count_var"] = _text(raw, "row_count_var") or "usubjid"
        else:
            row["row_indent"] = S.as_int(raw.get("row_indent")) or 0
            row["row_count_var"] = _text(raw, "row_count_var")

        # Multi-line blocks need a heading. Legacy template programs always
        # print JM_AVAL_LABEL as a heading and list the statistics/categories
        # beneath it, but metadata harvested from them leaves Row_Label_Line
        # blank. Blank means "print Row_Text on every line", which overwrites
        # each statistic / category / value label with the block label. Infer 'Y' for
        # summaries, formatted categories and self-grouped value lists; an explicit 'N' is still honoured.
        # Inferred after the indent default, so the block keeps indent 0 and
        # prints like the legacy program (heading at 0, detail rows at 2).
        if not row["row_label_line"] and _is_multiline_block(row):
            row["row_label_line"] = "Y"

        if row["row_summary"] == "count":
            row["row_pct"] = row["row_pct"] or "Y"
        if row["row_summary"] == "summ":
            decimal = S.as_int(raw.get("row_decimal"))
            row["row_decimal"] = 0 if decimal is None else decimal
        else:
            row["row_decimal"] = S.as_int(raw.get("row_decimal"))

        row["row_block"] = S.as_int(raw.get("row_block"))
        row["row_pageno"] = S.as_int(raw.get("row_pageno"))
        row["row_label"] = row["row_text"] or "Dummy row"
        out.append(row)
    return out


def _denominators(rows: list) -> list:
    """Distinct non-blank denominator conditions, numbered from 1.

    ``jm_read_tlf_meta.sas`` builds these with ``select distinct ... order by
    row_bign_where``, so the numbering is alphabetical, not first-seen. That
    ordering decides which ``jm_bign<n>`` dataset each count row points at, so
    it is reproduced exactly rather than simplified.
    """
    conditions = sorted({r["row_bign_where"] for r in rows if r["row_bign_where"]})
    denominators = []
    for ordinal, condition in enumerate(conditions, start=1):
        denominators.append({"nbign_ord": ordinal, "where": condition})
    lookup = {d["where"]: d["nbign_ord"] for d in denominators}
    for row in rows:
        row["nbign_ord"] = lookup.get(row["row_bign_where"])
    return denominators


def normalize_document(document: dict) -> dict:
    """Normalise every report in a ``tlf_metadata.json`` document."""
    out = dict(document)
    out["reports"] = [normalize_report(r) for r in document.get("reports") or []]
    return out


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------

_WIDTH_RE = re.compile(r"^\s*(\d+(?:\.\d+)?)\s*(in|cm|mm|pt|px|%)?\s*$", re.I)


def report_width(value) -> str:
    """Return a SAS width with explicit units, or blank for an unset field."""
    text = S.as_text(value).strip()
    if not text:
        return ""
    match = _WIDTH_RE.match(text)
    if not match or float(match.group(1)) <= 0:
        raise ValueError(text)
    return match.group(1) + (match.group(2) or "in").lower()


def program_name_key(value) -> str:
    """Compare program names as generated SAS file targets, including optional .sas."""
    name = re.sub(r"\.sas$", "", S.as_text(value).strip().lower())
    return re.sub(r"[^a-z0-9_.\-]", "_", name)


def require_unique_program_names(document: dict) -> None:
    names = [program_name_key(r.get("tab_program_name", ""))
             for r in document.get("reports") or []]
    duplicates = sorted({name for name in names if name and names.count(name) > 1})
    if duplicates:
        raise ValueError("Duplicate program names (tab_program_name_unique): " + ", ".join(duplicates))


def validate_report(report: dict, all_numbers: list | None = None,
                    all_program_names: list | None = None) -> list:
    """Validate one report. Accepts a raw or already-normalised report."""
    n = report if "denominators" in report else normalize_report(report)
    issues: list[Issue] = []
    add = issues.append
    status, reason = S.study_status(report)
    if status == "not_applicable" and not reason:
        add(Issue(WARNING, "tab_study_status_reason_required",
                  "Reason is required when Study status is Not applicable.",
                  "tab_study_status_reason"))
    subgroup = S.as_text(report.get("tab_subgrp_var")).strip().lower()
    for record, field, order in [(report, "tab_by_var", None)] + [
            (row, "row_byvar", row.get("order")) for row in report.get("rows") or []]:
        variables = S.as_text(record.get(field)).lower().split()
        if len(variables) != len(set(variables)):
            add(Issue(WARNING, "byvar_duplicate", "BY variables repeat a variable.", field, order))
        if subgroup and subgroup in variables:
            add(Issue(WARNING, "byvar_contains_subgroup",
                      "BY variables contain Tab_Subgrp_Var; the generator adds the subgroup first.", field, order))
    lost = T.lost_character_paths(report)
    if lost:
        add(Issue(WARNING, "lost_character",
                  "Text contains U+FFFD (a character lost on import) in "
                  f"{', '.join(lost[:6])}. Run 'python tlf_studio.py "
                  "migrate-lost-characters' or retype the character.",
                  lost[0].split(".")[0].split("[")[0]))

    number = n["tab_number"]
    if not number:
        add(Issue(ERROR, "tab_number_required",
                  "TLF number is required.", "tab_number"))
    elif all_numbers is not None:
        duplicates = [x for x in all_numbers
                      if S.normalize_tlf_number(x).lower() == number.lower()]
        if len(duplicates) > 1:
            add(Issue(ERROR, "tab_number_unique",
                      f"TLF number {number!r} is used by "
                      f"{len(duplicates)} reports.", "tab_number"))

    if not n["tab_program_name"]:
        add(Issue(ERROR, "tab_program_name_required",
                  "Program name is required before SAS can be generated.",
                  "tab_program_name"))

    if n["tab_program_name"] and all_program_names is not None:
        key = program_name_key(n["tab_program_name"])
        count = sum(program_name_key(name) == key for name in all_program_names)
        if count > 1:
            add(Issue(ERROR, "tab_program_name_unique",
                      f"Program name {n['tab_program_name']!r} is used by {count} reports.",
                      "tab_program_name"))

    datasets, pops = n["tab_datasets"], n["tab_pop"]
    if not datasets:
        add(Issue(ERROR, "tab_datasets_required",
                  "At least one input dataset is required.", "tab_datasets"))
    if not pops:
        # Figures and template-style reports with no row metadata can carry
        # their population logic inside the hand-written SAS template.  Keep
        # the missing filter visible, but do not block generation for those
        # reports.  Ordinary row-driven tables still require a population.
        is_figure = S.as_text(number).strip().lower().startswith("figure")
        severity = WARNING if (not n["rows"] or is_figure) else ERROR
        add(Issue(severity, "tab_pop_required",
                  "At least one population filter is required.", "tab_pop"))
    elif datasets and len(pops) != len(datasets):
        if len(pops) == 1:
            add(Issue(WARNING, "tab_pop_reused",
                      f"One population filter is applied to all "
                      f"{len(datasets)} datasets.", "tab_pop"))
        else:
            add(Issue(ERROR, "tab_pop_count",
                      f"{len(pops)} population filters for {len(datasets)} "
                      f"datasets. Supply one per dataset, or exactly one to "
                      f"reuse.", "tab_pop"))

    for index, pop in enumerate(pops, start=1):
        issues.extend(_expression_issues(pop, f"Tab_Pop filter {index}",
                                         "tab_pop", True))
    for key, label in TAB_CODE_FIELDS:
        issues.extend(_expression_issues(n.get(key), label, key, False))

    # Treatment variables are required only for metadata-driven count/summary
    # rows.  Pure figures and template-style reports with no such rows may use
    # a different grouping axis or define the treatment variables internally.
    needs_trt = any(
        row.get("row_summary") in ("count", "summ") and row.get("row_var")
        for row in (n["rows"] or [])
    )
    if not n["tab_trtn"]:
        severity = ERROR if needs_trt else WARNING
        add(Issue(severity, "tab_trtn_required",
                  "Numeric treatment variable is required.", "tab_trtn"))
    if not n["tab_trt"]:
        severity = ERROR if needs_trt else WARNING
        add(Issue(severity, "tab_trt_required",
                  "Character treatment variable is required.", "tab_trt"))

    if n["tab_total_trt"] not in ("Y", "N"):
        add(Issue(ERROR, "tab_total_trt_value",
                  "Total column must be Y or N.", "tab_total_trt"))

    if n["tab_club_trt"] == "Y":
        raw_codes = n["tab_club_trt_values"]
        codes = [code for code in re.split(r"[\s,]+", raw_codes.strip()) if code]
        if not codes:
            add(Issue(ERROR, "club_values_required",
                      "Treatments to combine are required when Combined column is Y.",
                      "tab_club_trt_values"))
        elif any(not re.fullmatch(r"-?\d+", code) for code in codes):
            add(Issue(ERROR, "club_values_invalid",
                      "Combined treatment source codes must be integers.",
                      "tab_club_trt_values"))
        else:
            club_value = n["tab_club_trtn"] if n["tab_club_trtn"] is not None else 98
            if club_value == 99 or club_value in {int(code) for code in codes}:
                add(Issue(ERROR, "club_trtn_conflict",
                          "Combined treatment number must differ from the total and source treatment numbers.",
                          "tab_club_trtn"))

    template = n["tab_shell_template"]
    if template not in S.SHELL_TEMPLATES:
        add(Issue(ERROR, "tab_shell_template_value",
                  f"Unknown shell template {template!r}. Expected one of: "
                  + ", ".join(k or "(blank)" for k in S.SHELL_TEMPLATES),
                  "tab_shell_template"))

    if n["tab_sort_ord"] not in ("", "ALPHA", "FREQ"):
        add(Issue(ERROR, "tab_sort_ord_value",
                  "Sort order must be blank, ALPHA or FREQ.", "tab_sort_ord"))

    if len(_text(n, "tab_by_varfmt").split()) > len(_text(n, "tab_by_var").split()):
        add(Issue(WARNING, "tab_by_varfmt_extra",
                  "More Tab_By_VarFmt values than Tab_By_Var variables; extra formats are ignored.",
                  "tab_by_varfmt"))

    page = S.as_int(report.get("tab_page_size"))
    if page is not None and page <= 0:
        add(Issue(ERROR, "tab_page_size_positive",
                  "Page size must be a positive integer.", "tab_page_size"))
    elif page is None:
        add(Issue(WARNING, "tab_page_size_default",
                  "Page size is blank; M_PGBRK will use 14.", "tab_page_size"))

    fcw = S.as_int(report.get("tab_firstcol_nchar"))
    if fcw is not None and fcw <= 0:
        add(Issue(ERROR, "tab_firstcol_positive",
                  "First column width must be a positive integer.",
                  "tab_firstcol_nchar"))

    for key in ("tab_cellwidth", "tab_trtuidth"):
        try:
            report_width(n.get(key))
        except ValueError:
            add(Issue(ERROR, "report_width_invalid",
                      f"{key} must be a positive number with optional in, cm, mm, pt, px or % unit.",
                      key))

    issues.extend(_validate_titles(n))
    issues.extend(_validate_rows(n))
    issues.extend(_validate_max_flags(n))
    issues.extend(_validate_template(n))
    if isinstance(report.get("analysis_spec"), dict):
        import tlf_analysis_spec as A
        rebuilt = A.build_analysis_spec(n, harvest_templates=False)
        stored = report["analysis_spec"]
        if ((stored.get("population") or {}).get("filter") !=
                (rebuilt.get("population") or {}).get("filter") or
                [d.get("filter") for d in stored.get("denominators") or []] !=
                [d.get("filter") for d in rebuilt.get("denominators") or []]):
            add(Issue(WARNING, "analysis_spec_ignored_by_sas",
                      "Analysis-spec population or denominator filters differ from Tab_Pop / Row_BIGN_Where; generated SAS uses the report and row fields.",
                      "analysis_spec"))
    return issues


def _validate_max_flags(n: dict) -> list:
    issues: list[Issue] = []
    maxvar = _text(n, "tab_ae_maxvar").lower()
    referenced: set[str] = set()
    for row in n["rows"] or []:
        for key in ("row_where", "row_var", "row_byvar"):
            for variable in _sas_variables(row.get(key, "")):
                match = re.match(r"^([a-z_][a-z0-9_]*)_(subj|soc|pt)$", variable)
                if match:
                    referenced.add(variable)
                    if maxvar and match.group(1) != maxvar:
                        issues.append(Issue(
                            ERROR,
                            "tab_ae_maxvar_mismatch",
                            f"Row references {variable.upper()}, but "
                            f"Tab_AE_MaxVar is {maxvar.upper()}.",
                            "tab_ae_maxvar",
                            row.get("order"),
                        ))
    if referenced and maxvar and not n["tab_shell_template"]:
        issues.append(Issue(
            WARNING,
            "tab_ae_maxvar_generates_flags",
            "Maximum flags will be generated from Tab_AE_MaxVar.",
            "tab_ae_maxvar",
        ))
    return issues


def _validate_titles(n: dict) -> list:
    """Rules for the titles and footnotes lists.

    Both are optional everywhere: a report with none simply keeps taking them
    from the study TOC through %JM_TF. These rules only catch entries that
    exist but cannot print. Mirrors ``validateTitles`` in
    js/tlf-validation.js -- same rule ids, same severities.
    """
    issues: list[Issue] = []
    add = issues.append

    for kind, items, text_key in (("title", n["titles"], "title_text"),
                                  ("footnote", n["footnotes"], "footnote_text")):
        seen: dict[str, int] = {}
        for item in items:
            key = S.line_key(item.get(text_key))
            if not key:
                continue
            if key in seen:
                add(Issue(WARNING, f"{kind}_duplicate",
                          f"{kind.capitalize()} {item['order']} repeats "
                          f"{kind} {seen[key]}; the TOC prints each line, so it "
                          "would appear twice. Remove it (or run 'python "
                          "tlf_studio.py migrate-dedupe-titles').",
                          text_key, item["order"]))
            else:
                seen[key] = item["order"]

    for title in n["titles"]:
        order = title["order"]
        if not title["title_text"]:
            add(Issue(ERROR, "title_text_required",
                      f"Title {order} has no text, so it would print as a "
                      "blank line.", "title_text", order))
        if title["title_type"] not in S.TITLE_TYPES:
            add(Issue(ERROR, "title_type_value",
                      "Title type must be "
                      f"{' or '.join(S.TITLE_TYPES)} "
                      f"(found {title['title_type'] or 'blank'}).",
                      "title_type", order))
        if title["title_align"] not in S.TITLE_ALIGNMENTS:
            add(Issue(ERROR, "title_align_value",
                      "Title alignment must be "
                      f"{', '.join(S.TITLE_ALIGNMENTS)} "
                      f"(found {title['title_align'] or 'blank'}).",
                      "title_align", order))

    for footnote in n["footnotes"]:
        order = footnote["order"]
        if not footnote["footnote_text"]:
            add(Issue(ERROR, "footnote_text_required",
                      f"Footnote {order} has no text, so it would print as a "
                      "blank line.", "footnote_text", order))
        if footnote["footnote_type"] not in S.FOOTNOTE_TYPES:
            add(Issue(ERROR, "footnote_type_value",
                      "Footnote type must be one of "
                      f"{', '.join(S.FOOTNOTE_TYPES)} "
                      f"(found {footnote['footnote_type'] or 'blank'}).",
                      "footnote_type", order))

    # SAS allows ten of each; past that the generated program will not
    # compile, which is a worse way to find out than an error here.
    if len(n["titles"]) > 10:
        add(Issue(ERROR, "title_count",
                  "SAS supports at most ten title lines; this report has "
                  f"{len(n['titles'])}.", "title_text"))
    if len(n["footnotes"]) > 10:
        add(Issue(ERROR, "footnote_count",
                  "SAS supports at most ten footnote lines; this report has "
                  f"{len(n['footnotes'])}.", "footnote_text"))

    return issues



# Row_Var_Dsin (FX-05 option A): the row's JM_INDSN is the named working
# dataset, so every variable the row references must exist in that dataset.
_SAS_ROW_OPERATORS = {"and", "or", "not", "in", "ne", "eq", "gt", "lt", "ge",
                      "le", "between", "is", "missing", "null", "like"}
_LHS_RE = re.compile(r"(?:^|\bthen\b|\belse\b|\bdo\b)\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)",
                     re.I)


def _row_referenced_variables(row: dict) -> set[str]:
    """Variables named by Row_Var / Row_Where / Row_Byvar / Row_Count_Var.

    Function names (a token followed by '(') and operators are not variables.
    """
    found: set[str] = set()
    for key in ("row_var", "row_where", "row_byvar", "row_count_var"):
        text = S.as_text(row.get(key))
        text = re.sub(r"'(?:''|[^'])*'", " ", text)
        text = re.sub(r'"(?:""|[^"])*"', " ", text)
        for match in re.finditer(r"\b([A-Za-z_][A-Za-z0-9_]*)\b(\s*\()?", text):
            if match.group(2):
                continue
            name = match.group(1).lower()
            if name not in _SAS_ROW_OPERATORS:
                found.add(name)
    return found


def _code_statements(value) -> list[str]:
    text = "\n".join(S.as_text(v) for v in value) if isinstance(value, list) \
        else S.as_text(value)
    return [piece.strip() for piece in text.split(";") if piece.strip()]


def _row_dataset_variables(n: dict, dataset: str) -> tuple[set[str], bool]:
    """(variables available in a working dataset, inventory complete?).

    Available = the input inventory (when present) + derived_variables,
    custom-preprocessing assignments and record-expansion outputs placed on
    that dataset + the treatment variables and profile subject/study keys the
    working-dataset step always carries.
    """
    import tlf_generation_profile as GP
    import tlf_paths as P
    spec = n.get("analysis_spec") or {}
    low = dataset.lower()
    available: set[str] = {"trtn", "trt"}
    try:
        keys = GP.load_profile(P.work_dir() / "data")["keys"]
        available.update(S.as_text(keys.get(k)).lower()
                         for k in ("subject", "study") if keys.get(k))
    except (OSError, ValueError, KeyError):
        available.update({"usubjid", "studyid"})
    complete = False
    for item in spec.get("inputs") or []:
        if S.as_text(item.get("dataset")).lower() != low:
            continue
        variables = item.get("variables") or item.get("variable_inventory") or []
        available.update(S.as_text(v).lower() for v in variables if S.as_text(v))
        complete = item.get("inventory_status") == "complete"
    for item in spec.get("derived_variables") or []:
        if S.as_text(item.get("dataset")).lower() == low and item.get("variable"):
            available.add(S.as_text(item["variable"]).lower())
    for item in spec.get("preprocessing") or []:
        if S.as_text(item.get("dataset")).lower() != low:
            continue
        if item.get("operation") == "custom":
            for statement in _code_statements(item.get("sas_code")):
                available.update(m.group(1).lower() for m in _LHS_RE.finditer(statement)
                                 if m.group(1).lower() not in {"if", "then", "else", "do"})
        elif item.get("operation") == "record_expansion":
            available.update(S.as_text(v).lower() for v in item.get("creates") or [])
    return available, complete


def _validate_rows(n: dict) -> list:
    rows = n["rows"]
    issues: list[Issue] = []
    add = issues.append

    if not rows:
        add(Issue(WARNING, "rows_missing",
                  "This report has no row metadata, so nothing will be counted "
                  "or summarised."))
        return issues

    seen_orders = set()
    seen_denominators: set = set()
    unverified_by_dataset: dict[str, dict] = {}
    for row in rows:
        order = row["order"]
        source = _text(row, "row_var_dsin")
        if source and source.lower() != "target":
            matched = next((name for name in n["tab_datasets"]
                            if name.lower() == source.lower()), None)
            if matched is None:
                add(Issue(ERROR, "row_var_dsin_not_in_datasets",
                          f"Row_Var_Dsin={source} is not one of Tab_Datasets.",
                          "row_var_dsin", order))
            else:
                available, complete = _row_dataset_variables(n, matched)
                referenced = _row_referenced_variables(row)
                missing = sorted(referenced - available)
                if complete:
                    for variable in missing:
                        add(Issue(ERROR, "row_var_dsin_missing_variable",
                                  f"{variable.upper()} is not available in "
                                  f"{matched} for this row.",
                                  "row_var_dsin", order))
                elif missing:
                    entry = unverified_by_dataset.setdefault(
                        matched, {"order": order, "variables": set()})
                    entry["variables"].update(missing)
        if order in seen_orders:
            add(Issue(ERROR, "row_order_unique",
                      "Duplicate row order; row order must be stable and unique.",
                      "order", order))
        seen_orders.add(order)

        summary = row["row_summary"]
        if summary not in S.SUMMARY_TYPES:
            add(Issue(ERROR, "row_summary_value",
                      f"Summary type must be 'count' or 'summ' (found "
                      f"{summary or 'blank'!r}).", "row_summary", order))

        if not row["row_var"] and not row["row_text"]:
            add(Issue(WARNING, "row_empty",
                      "Row has neither a variable nor a label, so it will "
                      "produce nothing.", "row_var", order))

        if summary == "count" and row["row_var"] and not row["row_bign_where"]:
            add(Issue(WARNING, "row_bign_missing",
                      "No denominator condition is in effect for this count "
                      "row, so percentages have no big N.",
                      "row_bign_where", order))

        for key, label, is_where in ROW_CODE_FIELDS:
            value = row.get(key)
            if key == "row_bign_where":
                # Carried forward by normalisation: report each distinct
                # denominator once, on the first row that uses it.
                if value in seen_denominators:
                    continue
                seen_denominators.add(value)
            for found in _expression_issues(value, label, key, is_where, order):
                add(found)

        if row["row_pct"] not in ("", "Y", "N"):
            add(Issue(ERROR, "row_pct_value",
                      "Percent must be Y or N.", "row_pct", order))

        if row["row_label_line"] not in ("", "Y", "N"):
            add(Issue(ERROR, "row_label_line_value",
                      "Label line must be Y or N.", "row_label_line", order))
        if row["row_value_label"] not in ("", "VALUE", "TEXT"):
            add(Issue(ERROR, "row_value_label_invalid",
                      "First-column source must be VALUE, TEXT or blank.",
                      "row_value_label", order))

        if row["row_indent"] is not None and row["row_indent"] < 0:
            add(Issue(ERROR, "row_indent_negative",
                      "Indent cannot be negative.", "row_indent", order))

        if row["row_decimal"] is not None and not 0 <= row["row_decimal"] <= 6:
            add(Issue(ERROR, "row_decimal_range",
                      "Decimal places must be a whole number from 0 to 6.", "row_decimal", order))

        # A blank label line on a count with no format, filter or by-variable
        # prints Row_Text on every value of Row_Var. Right for a one-value
        # flag (e.g. TEAEDTH), wrong for a categorical variable (e.g. DCSREAS).
        if _categories_share_row_text(row):
            add(Issue(WARNING, "row_label_line_ambiguous",
                      "Label line is blank, so every value of "
                      f"{row['row_var']} prints this Row_Text. If the variable "
                      "has more than one value, set Label line = Y (or add a "
                      "format or where-condition).", "row_label_line", order))

        # A row with a label but no variable is a legitimate heading line --
        # jm_read_tlf_meta.sas turns it into a label row with empty cells --
        # so this is a note, not a blocker.
        if not row["row_var"] and row["row_text"]:
            add(Issue(WARNING, "row_label_only",
                      "No analysis variable, so this row renders as a heading "
                      "line with no counts.", "row_var", order))

        if row["row_byfmt"] and not row["row_byvar"]:
            add(Issue(WARNING, "row_byfmt_without_byvar",
                      "A by-format is set but there is no by-variable to apply "
                      "it to.", "row_byfmt", order))
    for dataset, entry in unverified_by_dataset.items():
        names = ", ".join(v.upper() for v in sorted(entry["variables"]))
        add(Issue(WARNING, "row_var_dsin_unverified",
                  f"Row_Var_Dsin={dataset}: confirm {names} exist in {dataset} "
                  "(no complete variable inventory, and no derivation or "
                  "preprocessing step creates them there).",
                  "row_var_dsin", entry["order"]))
    return issues


def _validate_template(n: dict) -> list:
    template = n["tab_shell_template"]
    spec = S.SHELL_TEMPLATES.get(template)
    issues: list[Issue] = []
    inferred, reason = inferred_template(n) if not template else ("", "")
    if inferred == "SOC_PT":
        issues.append(Issue(
            WARNING, "tab_shell_template_soc_pt_inferred",
            "This report has a two-level SOC/PT count shape but no shell "
            "template selected; TLF Studio will generate it with SOC/PT "
            "hierarchy handling.",
            "tab_shell_template",
        ))
    elif inferred == "AE_SOC_PT_MAXSEV":
        issues.append(Issue(
            WARNING, "tab_shell_template_ae_max_inferred",
            "Every count row counts Tab_AE_MaxVar within Row_Byvar groups but no "
            "shell template is selected; TLF Studio will generate it with the "
            "AE_SOC_PT_MAXSEV layout. Set Shell template explicitly.",
            "tab_shell_template",
        ))
    elif inferred == "DESC_PARAM_VISIT":
        issues.append(Issue(
            WARNING, "tab_shell_template_desc_inferred",
            f"DESC_PARAM_VISIT is inferred from {reason}; set Shell template explicitly.",
            "tab_shell_template",
        ))
    if spec is None:
        return issues
    add = issues.append

    if "MAX" in template and not n.get("tab_ae_maxvar"):
        add(Issue(WARNING, "ae_maxvar_missing",
                  f"Shell template {template} implies maximum severity, "
                  f"toxicity or relationship logic, but AE maximum variable "
                  f"is blank.", "tab_ae_maxvar"))

    if template in ("SOC_PT", "PT_ONLY"):
        haystack = " ".join(
            f"{r['row_var']} {r['row_byvar']}".lower() for r in n["rows"]
        )
        if not any(v in haystack for v in HIERARCHY_VARS):
            add(Issue(WARNING, "hierarchy_vars_missing",
                      f"No row uses a recognised grouping or term variable "
                      f"({', '.join(HIERARCHY_VARS[:6])}...), which a "
                      f"{template} shell normally needs.", "tab_shell_template"))

    if template == "SOC_PT" and len([r for r in n["rows"]
                                     if r["row_summary"] == "count"]) < 2:
        add(Issue(WARNING, "soc_pt_needs_two_levels",
                  "A SOC/PT shell collapses the last two count blocks into one "
                  "reporting block, so it expects at least two count rows.",
                  "tab_shell_template"))

    if template == "DESC_PARAM_VISIT" and not n.get("tab_by_var"):
        add(Issue(WARNING, "desc_by_var_missing",
                  "A parameter/visit shell normally sets by variables such as "
                  "'paramn paramcd param avisitn avisit'.", "tab_by_var"))
    if template == "DESC_PARAM_VISIT":
        summary_denominators = {row.get("nbign_ord") or 1
                                for row in n["rows"]
                                if row.get("row_summary") == "summ"
                                and row.get("row_var")}
        if len(summary_denominators) > 1:
            add(Issue(ERROR, "desc_single_denominator",
                      "DESC_PARAM_VISIT summary columns require one shared denominator.",
                      "row_bign_where"))
        byvars = set(_sas_variables(n.get("tab_by_var", "")))
        for required in S.SHELL_TEMPLATES[template]["expects_byvars"]:
            if required not in byvars:
                add(Issue(ERROR, "desc_by_var_required",
                          f"DESC_PARAM_VISIT requires {required.upper()} in Tab_By_Var.",
                          "tab_by_var"))
        page_by = _sas_variables(n.get("tab_page_by_var", ""))
        if page_by - byvars:
            add(Issue(ERROR, "desc_page_by_subset",
                      "Tab_Page_By_Var must be a subset of Tab_By_Var.",
                      "tab_page_by_var"))

    if spec.get("partial"):
        add(Issue(WARNING, "template_partial",
                  f"Shell template {template} is generated on a best-effort "
                  f"basis; review the output against "
                  f"{spec['reference_program']}.", "tab_shell_template"))
    return issues


def validate_document(document: dict) -> dict:
    """Validate every report. Returns ``{tab_number: [Issue, ...]}``."""
    reports = document.get("reports") or []
    numbers = [S.normalize_tlf_number(r.get("tab_number", "")) for r in reports]
    programs = [r.get("tab_program_name", "") for r in reports]
    out = {}
    for index, report in enumerate(reports):
        key = S.as_text(report.get("tab_number", "")) or f"(report {index + 1})"
        out[key] = validate_report(report, numbers, programs)
    return out


def summarize(issues: list) -> dict:
    """Counts plus an overall status for a list of issues."""
    errors = sum(1 for i in issues if i.severity == ERROR)
    warnings = sum(1 for i in issues if i.severity == WARNING)
    return {
        "errors": errors,
        "warnings": warnings,
        "status": "error" if errors else ("warning" if warnings else "ok"),
        "can_generate": errors == 0,
    }
