# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- metadata schema.

Single source of truth for:

  * the report-level (Tab_Parameters) and row-level (Row_Parameters) fields,
  * the mapping between the JSON keys used by TLF Studio and the original
    Excel column names in ``templates/TLF_Spec_Template.xlsx`` (so import/export can
    round-trip cleanly),
  * allowed values, defaults and the editor type the browser UI should use,
  * the known shell-template definitions and their generator hints.

Nothing in this module reads or writes files. ``tlf_import_excel`` builds
``data/tlf_schema.json`` from the definitions here plus the descriptions on
the workbook's ``Info`` sheet, and the browser loads that JSON.

The semantics encoded here mirror ``macros/m_read_tlf_meta.sas``. Where a
default exists only inside that macro (rather than in the workbook) it is
noted in the field's ``sas_note``.
"""

from __future__ import annotations

import re

SCHEMA_VERSION = 2
ANALYSIS_SPEC_VERSION = "2.0"
SOURCE_WORKBOOK = "TLF_Spec_Template.xlsx"

# Sheet names in the source workbook.
SHEET_INFO = "Info"
SHEET_TAB = "Tab_Parameters"
SHEET_ROW = "Row_Parameters"

# The pipe character splits multi-valued cells (datasets, populations, box
# header lines) in the workbook.
PIPE = "|"


def normalize_tlf_number(value) -> str:
    """Canonical TLF number padding.

    The first numeric component is left alone. Numeric components after it are
    zero-padded to at least two digits, so ``Table 9.10.2.5`` becomes
    ``Table 9.10.02.05`` while ``Table 9.10.2.114`` keeps ``114`` intact.
    """
    original = as_text(value).strip()
    match = re.match(r"^([^\d]*)(\d+(?:\.\d+)*)$", original)
    if not match:
        return original
    prefix, number = match.groups()
    parts = number.split(".")
    padded = [
        part if index == 0 or len(part) >= 2 else "0" + part
        for index, part in enumerate(parts)
    ]
    return prefix + ".".join(padded)

# ---------------------------------------------------------------------------
# Controlled vocabularies
# ---------------------------------------------------------------------------

YES_NO = ["", "Y", "N"]
SORT_ORDERS = ["", "ALPHA", "FREQ"]
SUMMARY_TYPES = ["count", "summ"]

#: Shell templates the generator knows about. ``blank`` (the empty string) is
#: the generic mixed count/summary shell used by most tables.
SHELL_TEMPLATES = {
    "": {
        "id": "",
        "label": "Generic (count / summary)",
        "category": "generic",
        "description": (
            "Default shell. Rows are emitted in metadata order as M_AVAL_COUNT "
            "and M_AVAL_SUM calls with no hierarchical grouping. Covers simple "
            "count tables, disposition tables and mixed summary/count tables."
        ),
        "reference_program": "t_demog_001.sas, t_pop_001.sas",
        "generator": "generic",
        "supported": True,
        "requires": [],
        "expects_byvars": ["aperiod", "aperiodc", "avisitn", "avisit"],
    },
    "SOC_PT": {
        "id": "SOC_PT",
        "label": "System organ class / preferred term",
        "category": "hierarchical count",
        "description": (
            "Two-level count table: a grouping level (SOC, ATC class, body "
            "system) with a nested term level (preferred term, drug name). "
            "The last two count blocks are collapsed into one reporting block "
            "and the term rows are indented beneath their group."
        ),
        "reference_program": "t_ae_soc_pt_001.sas",
        "generator": "soc_pt",
        "supported": True,
        "requires": [],
        "expects_byvars": [
            "aebodsys", "aedecod", "cmatc4", "cmdecod", "mhbodsys", "mhdecod",
        ],
    },
    "PT_ONLY": {
        "id": "PT_ONLY",
        "label": "Preferred term only",
        "category": "flat count",
        "description": (
            "Single-level count table of terms with no grouping level. Sorting "
            "is normally by descending frequency in the total column."
        ),
        "reference_program": "t_ae_pt_001.sas",
        "generator": "pt_only",
        "supported": True,
        "requires": [],
        "expects_byvars": ["aedecod", "cmdecod", "mhdecod"],
    },
    "AE_SOC_PT_MAXSEV": {
        "id": "AE_SOC_PT_MAXSEV",
        "label": "AE SOC / PT by maximum severity or relationship",
        "category": "hierarchical count",
        "description": (
            "Adverse-event table where the treatment axis is replaced by the "
            "severity, toxicity, relationship or outcome variable named in "
            "Tab_AE_MaxVar. Per-subject maximum flags are derived at subject, "
            "subject/SOC and subject/SOC/PT level before counting."
        ),
        "reference_program": "t_ae_soc_pt_sev_001.sas",
        "generator": "ae_soc_pt_max",
        "supported": True,
        "requires": ["tab_ae_maxvar"],
        "expects_byvars": ["aebodsys", "aedecod"],
    },
    "DESC_PARAM_VISIT": {
        "id": "DESC_PARAM_VISIT",
        "label": "Descriptive statistics by parameter and visit",
        "category": "summary",
        "description": (
            "Descriptive-statistics table for lab, vitals or ECG data, grouped "
            "by parameter and visit through Tab_By_Var. Generation emits the "
            "metadata-driven skeleton; parameter/visit page handling still "
            "needs review against t_lab_dsum_001.sas."
        ),
        "reference_program": "t_lab_dsum_001.sas",
        "generator": "desc_param_visit",
        "supported": True,
        "partial": True,
        "requires": ["tab_by_var"],
        "expects_byvars": [],
    },
}

#: Templates whose generated SAS is a stub plus warnings rather than a
#: runnable program. Nothing is here today; kept so specialised shells (for
#: example the efficacy tables in t_eff_resp_001a.sas) can be registered as
#: known-but-unsupported without being mistaken for a typo.
STUB_TEMPLATES: set[str] = set()

# ---------------------------------------------------------------------------
# Report-level fields (Tab_Parameters)
# ---------------------------------------------------------------------------
#
# key         JSON key used everywhere in TLF Studio
# excel       original workbook column, preserved for round-tripping
# label       friendly label for the UI
# type        editor hint: text | textarea | code | select | int | pipe
# choices     allowed values for select fields
# default     applied by tlf_validate.normalize when the value is blank
# required    blocks generation when blank
# sas_note    where the behaviour comes from in m_read_tlf_meta.sas

def study_status(report) -> tuple[str, str]:
    """Blank or missing status means active for this study."""
    status = as_text(report.get("tab_study_status")).strip().lower()
    reason = as_text(report.get("tab_study_status_reason")).strip()
    return ("not_applicable" if status == "not_applicable" else "active", reason)


TAB_FIELDS = [
    {
        "key": "tab_number", "excel": "Tab_Number", "label": "TLF number",
        "type": "text", "required": True, "group": "identity",
        "placeholder": "Table 9.1.1.1",
        "help": "Unique identifier for the report. Rows join to it.",
    },
    {
        "key": "tab_program_name", "excel": "Tab_Program_Name",
        "label": "Program name", "type": "text", "required": True,
        "group": "identity", "placeholder": "t-disp-ENR",
        "help": "Target SAS program name. The generated file is named from it.",
        "sas_note": "Matched against %m_get_pgmname to pick the running report.",
    },
    {
        "key": "tab_study_status", "excel": "Tab_Study_Status",
        "label": "Study status", "type": "select", "group": "identity",
        "choices": ["", "active", "not_applicable"],
        "help": "Not applicable: kept in the catalogue but never generated, saved, "
                "added to the TOC or shells for this study. Blank means active.",
    },
    {
        "key": "tab_study_status_reason", "excel": "Tab_Study_Status_Reason",
        "label": "Reason not applicable", "type": "text", "group": "identity",
        "help": "Required when Study status is Not applicable.",
    },
    {
        "key": "tab_datasets", "excel": "Tab_Datasets", "label": "Input datasets",
        "type": "pipe", "required": True, "group": "data",
        "placeholder": "ADSL|ADAE",
        "help": "Pipe-delimited list. The first dataset drives the merge.",
    },
    {
        "key": "tab_pop", "excel": "Tab_Pop", "label": "Population filters",
        "type": "pipe", "required": True, "group": "data", "editor": "code",
        "placeholder": "SAFFL='Y'|SAFFL='Y' and TRTEMFL='Y'",
        "help": "One WHERE clause per input dataset, in the same order.",
        "sas_note": "A single filter is reused for every dataset.",
    },
    {
        "key": "tab_trtn", "excel": "Tab_TrtN", "label": "Treatment variable (numeric)",
        "type": "text", "required": False, "group": "treatment",
        "placeholder": "BLMEDGRN",
    },
    {
        "key": "tab_trt", "excel": "Tab_Trt", "label": "Treatment variable (character)",
        "type": "text", "required": False, "group": "treatment",
        "placeholder": "BLMEDGR",
    },
    {
        "key": "tab_box", "excel": "Tab_Box", "label": "First column header",
        "type": "pipe", "group": "layout",
        "placeholder": "System Organ Class|Preferred Term, n (%)",
        "help": "Pipe separates header lines.",
        "sas_note": "Becomes _DEFAULT_BOX with '|' expanded to a line break.",
    },
    {
        "key": "tab_span_header", "excel": "Tab_Span_Header",
        "label": "Spanning header", "type": "text", "group": "layout",
        "placeholder": "Baseline Medication Group",
    },
    {
        "key": "tab_total_trt", "excel": "Tab_Total_Trt", "label": "Total column",
        "type": "select", "choices": YES_NO, "default": "N", "group": "treatment",
        "help": "Adds an imputed total treatment column with TRTN = 99.",
    },
    {
        "key": "tab_total_trtlab", "excel": "Tab_Total_TrtLab",
        "label": "Total column label", "type": "text", "group": "treatment",
        "placeholder": "SAF",
        "sas_note": "Defaults to 'Total' inside the SAS step when blank.",
    },
    {
        "key": "tab_club_trt", "excel": "Tab_Club_Trt", "label": "Combined column",
        "type": "select", "choices": YES_NO, "group": "treatment",
    },
    {
        "key": "tab_club_trtlab", "excel": "Tab_Club_TrtLab",
        "label": "Combined column label", "type": "text", "group": "treatment",
        "placeholder": "Combined SAF",
    },
    {
        "key": "tab_club_trt_values", "excel": "Tab_Club_Trt_Values",
        "label": "Treatments to combine", "type": "text", "group": "treatment",
        "help": "Space- or comma-separated numeric TRTN codes copied into a combined column.",
        "sas_note": "Used by Tab_Club_Trt=Y to select source records.",
    },
    {
        "key": "tab_club_trtn", "excel": "Tab_Club_TrtN",
        "label": "Combined treatment number", "type": "int", "group": "treatment",
        "help": "TRTN code for the combined column; blank uses the generation-profile default.",
        "sas_note": "Defaults to generation profile treatment.club_value (98).",
    },
    {
        "key": "tab_by_var", "excel": "Tab_By_Var", "label": "By variables",
        "type": "text", "group": "layout",
        "placeholder": "paramn paramcd param avisitn avisit",
    },
    {
        "key": "tab_page_by_var", "excel": "Tab_Page_By_Var",
        "label": "Page by variables", "type": "text", "group": "layout",
        "help": "Report-level BY variables for DESC_PARAM_VISIT, drawn from Tab_By_Var.",
        "sas_note": "Controls M_AVAL_REPORT BYVAR=, page grouping and visit ordering.",
    },
    {
        "key": "tab_by_label", "excel": "Tab_By_Label",
        "label": "Page title prefix", "type": "text", "group": "layout",
        "help": "Title prefix for the last page by variable; blank uses the generation profile.",
        "sas_note": "Controls the DESC parameter BY title.",
    },
    {
        "key": "tab_by_varfmt", "excel": "Tab_By_VarFmt", "label": "By variable formats",
        "type": "text", "group": "layout", "placeholder": "paramft",
        "help": "Formats for Tab_By_Var in the same order; use . or blank for no format.",
        "sas_note": "Supplies BYVARFMT= when the row has one by variable and no Row_ByFmt.",
    },
    {
        "key": "tab_subgrp_var", "excel": "Tab_Subgrp_Var",
        "label": "Subgroup variable", "type": "text", "group": "layout",
        "placeholder": "sexn",
        "help": "Subgroup for *_grp tables. Drives M_BIGN SUBGRP=, the "
                "leading sort/BY key and the subgroup title line.",
    },
    {
        "key": "tab_subgrp_fmt", "excel": "Tab_Subgrp_Fmt",
        "label": "Subgroup format", "type": "text", "group": "layout",
        "placeholder": "sex",
        # Fallback when the workbook's Info sheet has no row for this column.
        "description": "SAS format applied to the subgroup variable so subgroup "
                       "titles show its label rather than the coded value "
                       "(e.g. SEX, without the period)",
    },
    {
        "key": "tab_subgrp_label", "excel": "Tab_Subgrp_Label",
        "label": "Subgroup title prefix", "type": "text", "group": "layout",
        "placeholder": "Sex",
        # Fallback when the workbook's Info sheet has no row for this column.
        "description": "Text placed before the subgroup value in the subgroup "
                       "title line (e.g. Sex)",
    },
    {
        "key": "tab_stat_layout", "excel": "Tab_Stat_Layout",
        "label": "Summary block layout", "type": "select",
        "choices": ["", "ROWS", "COLUMNS"], "group": "layout",
        "help": "COLUMNS puts each summary block (Actual, Change, ...) in its "
                "own column under a treatment spanning header (dsum_003). "
                "ROWS stacks the blocks under each visit (dsum_002). Blank "
                "follows the reference template.",
    },
    {
        "key": "tab_sort_ord", "excel": "Tab_Sort_Ord", "label": "Sort order",
        "type": "select", "choices": SORT_ORDERS, "group": "layout",
        "help": "Blank or ALPHA sorts by label; FREQ sorts by descending count.",
    },
    {
        "key": "tab_sort_trt", "excel": "Tab_Sort_Trt", "label": "Sort treatment column",
        "type": "int", "group": "layout", "placeholder": "99",
        "sas_note": "Defaults to 99 with a total column, otherwise 1, when FREQ sorting.",
    },
    {
        "key": "tab_shell_template", "excel": "Tab_Shell_Template",
        "label": "Shell template", "type": "select",
        "choices": list(SHELL_TEMPLATES.keys()), "group": "identity",
        "help": "Drives which post-processing block the generator emits.",
    },
    {
        "key": "tab_description", "excel": "Tab_Description",
        "label": "Program description", "type": "text", "group": "identity",
        "help": "Description printed in the generated program header.",
        "sas_note": "Used for the header DESCRIPTION; generation never reads the template header.",
    },
    {
        "key": "tab_page_size", "excel": "Tab_Page_Size", "label": "Page size",
        "type": "int", "group": "layout", "default": 14, "placeholder": "14",
        "sas_note": "M_PGBRK falls back to 14 when blank.",
    },
    {
        "key": "tab_baseline_visitn", "excel": "Tab_Baseline_VisitN",
        "label": "Baseline visit number", "type": "text", "group": "layout",
        "help": "AVISITN value for baseline. Blank uses a summary Row_Where condition when available; otherwise no baseline handling is emitted.",
        "sas_note": "Controls baseline separation in DESC_PARAM_VISIT reports.",
    },
    {
        "key": "tab_continued_text", "excel": "Tab_Continued_Text",
        "label": "Continued text", "type": "select", "choices": YES_NO,
        "group": "layout",
    },
    {
        "key": "tab_breakvar", "excel": "Tab_BreakVar", "label": "Page break variable",
        "type": "text", "group": "layout", "placeholder": "aval_label",
        "sas_note": "Falls back to pageno when blank.",
        "description": "Variable for breaking page (i.e. AVAL_LABEL)",
    },
    {
        "key": "tab_ae_maxvar", "excel": "Tab_AE_MaxVar", "label": "AE maximum variable",
        "type": "text", "group": "data", "placeholder": "AETOXGRN",
        "help": "Numeric severity/toxicity/relationship/outcome variable.",
    },
    {
        "key": "tab_event_count_yn", "excel": "Tab_Event_Count_YN",
        "label": "Event counts", "type": "select", "choices": YES_NO,
        "group": "layout",
        "help": "Appends [n] event counts beside each subject count.",
    },
    {
        "key": "tab_firstcol_nchar", "excel": "Tab_FirstCol_NChar",
        "label": "First column width", "type": "int", "default": 55,
        "group": "layout", "placeholder": "55",
        "sas_note": "m_read_tlf_meta.sas defaults this to 55.",
    },
    {
        "key": "tab_cellwidth", "excel": "Tab_CellWidth", "label": "Cell width",
        "type": "text", "group": "layout", "placeholder": "2.5in",
    },
    {
        # Misspelled in the workbook. Kept verbatim so a round-trip does not
        # silently rename a column somebody's SAS may still reference.
        "key": "tab_trtuidth", "excel": "Tab_TrtUidth", "label": "Treatment cell width",
        "type": "text", "group": "layout", "placeholder": "1in",
        "help": "Original workbook spelling retained for compatibility.",
    },
]

# ---------------------------------------------------------------------------
# Row-level fields (Row_Parameters)
# ---------------------------------------------------------------------------

ROW_FIELDS = [
    {
        "key": "row_block", "excel": "Row_Block", "label": "Block",
        "type": "int", "width": 62, "group": "structure",
        "help": "Logical block number. Rows in a block report together.",
    },
    {
        "key": "row_text", "excel": "Row_Text", "label": "Row label",
        "type": "text", "width": 260, "group": "structure",
        "placeholder": "Number of Subjects with at Least One TEAE",
    },
    {
        "key": "row_var", "excel": "Row_Var", "label": "Variable",
        "type": "text", "width": 120, "group": "analysis",
        "placeholder": "aedecod",
    },
    {
        "key": "row_fmt", "excel": "Row_Fmt", "label": "Format",
        "type": "text", "width": 96, "group": "analysis", "placeholder": "aetoxgr",
    },
    {
        "key": "row_var_dsin", "excel": "Row_Var_Dsin", "label": "Dataset",
        "type": "text", "width": 92, "group": "analysis", "placeholder": "adae",
        "datalist": ["adsl", "adae", "adcm", "admh", "adlb", "addv", "adexsum"],
        "help": "Input dataset for this row. Blank or 'target' counts from "
                "TARGET; any other value must be one of Tab_Datasets, and "
                "every variable the row uses must exist in that dataset.",
        "sas_note": "Becomes INDSN= on this row's M_AVAL_COUNT / "
                    "M_AVAL_SUM call (the filtered working dataset, with "
                    "TRTN/TRT and the total column).",
    },
    {
        "key": "row_label_line", "excel": "Row_Label_Line", "label": "Label line",
        "type": "select", "choices": YES_NO, "width": 86, "group": "display",
    },
    {
        "key": "row_value_label", "excel": "Row_Value_Label",
        "label": "First-column source", "type": "select",
        "choices": ["", "VALUE", "TEXT"], "group": "display",
        "help": "VALUE prints the coded variable value; TEXT prints Row_Text. Blank uses the documented inference.",
        "sas_note": "Controls whether the first report column comes from Row_Var or Row_Text.",
    },
    {
        "key": "row_col_label", "excel": "Row_Col_Label",
        "label": "Summary column header", "type": "text", "group": "display",
        "help": "Column header for this summary block when Tab_Stat_Layout=COLUMNS.",
        "sas_note": "Used as the descriptive summary column label.",
    },
    {
        "key": "row_where", "excel": "Row_Where", "label": "Where clause",
        "type": "code", "width": 280, "group": "analysis",
        "placeholder": "trtemfl='Y'",
    },
    {
        "key": "row_pct", "excel": "Row_PCT", "label": "Percent",
        "type": "select", "choices": YES_NO, "width": 82, "group": "display",
        "default": "Y",
        "sas_note": "Blank becomes Y for count rows.",
    },
    {
        "key": "row_indent", "excel": "Row_Indent", "label": "Indent",
        "type": "int", "width": 72, "group": "display", "default": 0,
        "sas_note": "Label lines with a format use an effective indent of 2.",
    },
    {
        "key": "row_stat", "excel": "Row_Stat", "label": "Status",
        "type": "select", "choices": ["", "Draft", "Validating", "Final"],
        "width": 100, "group": "structure",
    },
    {
        "key": "row_summary", "excel": "Row_Summary", "label": "Summary type",
        "type": "select", "choices": SUMMARY_TYPES, "width": 96,
        "group": "analysis", "required": True,
    },
    {
        "key": "row_decimal", "excel": "Row_Decimal", "label": "Decimal places",
        "type": "int", "width": 82, "group": "decimals",
        "help": "Count rows: decimals of the percent (blank = 1). "
                "Summary rows: decimals of Min/Max; Mean/Median +1, SD +2 (blank = 0).",
        "sas_note": "Passed as SIGD to the count and summary macros.",
    },
    {
        "key": "row_count_var", "excel": "Row_Count_Var", "label": "Count variable",
        "type": "text", "width": 110, "group": "analysis", "default": "usubjid",
        "sas_note": "Blank becomes usubjid when Row_Var is populated.",
    },
    {
        "key": "row_bign_where", "excel": "Row_BIGN_Where", "label": "Denominator where",
        "type": "code", "width": 200, "group": "analysis",
        "placeholder": "saffl='Y'",
        "sas_note": "Carried forward from the last non-blank value in the report.",
    },
    {
        "key": "row_byvar", "excel": "Row_Byvar", "label": "By variables",
        "type": "text", "width": 170, "group": "analysis",
        "placeholder": "aebodsys aedecod",
    },
    {
        "key": "row_byfmt", "excel": "Row_byFmt", "label": "By format",
        "type": "text", "width": 96, "group": "analysis", "placeholder": "advcat",
    },
    {
        "key": "row_total_only", "excel": "Row_Total_Only", "label": "Total only",
        "type": "select", "choices": YES_NO, "width": 88, "group": "display",
    },
    {
        "key": "row_pageno", "excel": "Row_PageNo", "label": "Page",
        "type": "int", "width": 66, "group": "display",
    },
]

# ---------------------------------------------------------------------------
# Title and footnote fields
# ---------------------------------------------------------------------------
#
# Titles and footnotes are per-report lists, like rows, so they live on the
# report as ``titles`` and ``footnotes`` arrays and get their own worksheets in
# the Excel interchange rather than being crammed into pipe-delimited cells.
#
# A caveat worth knowing before filling these in: printed SAS titles come from
# the study TOC through %JM_TF, including the table number and population line.
# TLF Studio stores title text for Preview, shells, Excel/TOC interchange and
# traceability, but the generated program does not write literal TITLE
# statements after %JM_TF. Correct the TOC when the printed title is wrong.
# TLF Studio footnotes may still be emitted below the footnote block reserved by
# the standard macro header.

TITLE_TYPES = ["title", "subtitle"]
TITLE_ALIGNMENTS = ["center", "left", "right"]
FOOTNOTE_TYPES = ["footnote", "source", "abbreviation"]

TITLE_FIELDS = [
    {
        "key": "title_type", "excel": "Title_Type", "label": "Type",
        "type": "select", "choices": TITLE_TYPES, "default": "title",
        "width": 96, "group": "display",
        "help": "Titles print above subtitles, each in the order given here.",
    },
    {
        "key": "title_text", "excel": "Title_Text", "label": "Title text",
        "type": "text", "required": True, "width": 320, "group": "display",
        "placeholder": "Summary of Subject Disposition",
    },
    {
        "key": "title_align", "excel": "Title_Align", "label": "Alignment",
        "type": "select", "choices": TITLE_ALIGNMENTS, "default": "center",
        "width": 96, "group": "display",
    },
]

FOOTNOTE_FIELDS = [
    {
        "key": "footnote_type", "excel": "Footnote_Type", "label": "Type",
        "type": "select", "choices": FOOTNOTE_TYPES, "default": "footnote",
        "width": 110, "group": "display",
        "help": "Labels the intent only; all three print as footnote lines.",
    },
    {
        "key": "footnote_text", "excel": "Footnote_Text",
        "label": "Footnote text", "type": "text", "required": True,
        "width": 320, "group": "display",
        "placeholder": "Percentages are based on the number of subjects in "
                       "the safety population.",
    },
]

# Columns shown by default in the grid; the rest sit behind "all columns".
ROW_DEFAULT_COLUMNS = [
    "row_block", "row_text", "row_decimal", "row_var", "row_fmt", "row_var_dsin",
    "row_summary", "row_where", "row_label_line", "row_pct", "row_indent",
    "row_byvar", "row_bign_where",
]

# ---------------------------------------------------------------------------
# Lookups
# ---------------------------------------------------------------------------

TAB_BY_KEY = {f["key"]: f for f in TAB_FIELDS}
ROW_BY_KEY = {f["key"]: f for f in ROW_FIELDS}
TITLE_BY_KEY = {f["key"]: f for f in TITLE_FIELDS}
FOOTNOTE_BY_KEY = {f["key"]: f for f in FOOTNOTE_FIELDS}
TAB_EXCEL_TO_KEY = {f["excel"].lower(): f["key"] for f in TAB_FIELDS}
ROW_EXCEL_TO_KEY = {f["excel"].lower(): f["key"] for f in ROW_FIELDS}
TITLE_EXCEL_TO_KEY = {f["excel"].lower(): f["key"] for f in TITLE_FIELDS}
FOOTNOTE_EXCEL_TO_KEY = {f["excel"].lower(): f["key"] for f in FOOTNOTE_FIELDS}

#: Row-level fields that are stored as integers rather than strings.
INT_ROW_FIELDS = {"row_block", "row_indent", "row_decimal", "row_pageno"}
INT_TAB_FIELDS = {"tab_page_size", "tab_sort_trt", "tab_firstcol_nchar"}
#: Report-level fields stored as arrays after splitting on "|".
PIPE_TAB_FIELDS = {"tab_datasets", "tab_pop", "tab_box"}

FIELD_GROUPS = {
    "decimals": "Decimal places",
    "identity": "Identification",
    "data": "Data and population",
    "treatment": "Treatment columns",
    "layout": "Layout and reporting",
    "structure": "Structure",
    "analysis": "Analysis",
    "display": "Display",
}


def blank(value) -> bool:
    """True for None, empty string or whitespace-only string."""
    return value is None or (isinstance(value, str) and not value.strip())


def as_text(value) -> str:
    """Workbook cell to trimmed string. Integral floats lose the '.0'."""
    if value is None:
        return ""
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value).strip()


def as_int(value):
    """Best-effort integer, or None when the value is blank or non-numeric."""
    if blank(value):
        return None
    try:
        return int(float(str(value).strip()))
    except (TypeError, ValueError):
        return None


ASCII_SPACE = " \t\r\n"


def split_pipe(value, keep_nbsp: bool = False) -> list:
    """Split pipe text; preserve header indentation when requested."""
    if blank(value):
        return []
    parts = str(value).split(PIPE)
    if keep_nbsp:
        return [p.strip(ASCII_SPACE) for p in parts if p.strip()]
    return [p.strip() for p in parts if p.strip()]


def join_pipe(values) -> str:
    """Inverse of :func:`split_pipe`, for export back to the workbook."""
    if not values:
        return ""
    if isinstance(values, str):
        return values
    return PIPE.join(str(v) for v in values)


def schema_document(info_descriptions: dict | None = None) -> dict:
    """Build the JSON document written to ``data/tlf_schema.json``.

    ``info_descriptions`` maps an Excel column name (lowercased) to the
    description text on the workbook's ``Info`` sheet. When supplied, those
    descriptions win over anything hard-coded here, so the workbook stays the
    documentation of record. A field the Info sheet does not describe keeps the
    ``description`` written in its definition above.
    """
    info = {k.lower(): v for k, v in (info_descriptions or {}).items()}

    def emit(fields):
        out = []
        for f in fields:
            d = dict(f)
            described = info.get(f["excel"].lower())
            if described:
                if f["key"] == "tab_breakvar":
                    described = described.replace("JM_AVAL_LABEL", "AVAL_LABEL")
                d["description"] = described
            out.append(d)
        return out

    return {
        "version": SCHEMA_VERSION,
        "analysis_spec_version": ANALYSIS_SPEC_VERSION,
        "source": SOURCE_WORKBOOK,
        "field_groups": FIELD_GROUPS,
        "vocabularies": {
            "yes_no": YES_NO,
            "sort_orders": SORT_ORDERS,
            "summary_types": SUMMARY_TYPES,
            "shell_templates": list(SHELL_TEMPLATES.keys()),
            "title_types": TITLE_TYPES,
            "title_alignments": TITLE_ALIGNMENTS,
            "footnote_types": FOOTNOTE_TYPES,
            "filter_operators": [
                "=", "!=", ">", ">=", "<", "<=", "IN", "NOT IN",
                "MISSING", "NOT_MISSING", "BETWEEN", "CONTAINS",
                "STARTS_WITH",
            ],
            "preprocessing_operations": [
                "filter", "derive", "row_number", "constant", "copy",
                "rename", "recode", "categorize", "join", "aggregate",
                "sort", "deduplicate", "first_record", "last_record",
                "custom",
            ],
            "ordering_methods": [
                "ascending", "descending", "formatted",
                "frequency_descending", "explicit", "analysis_defined",
            ],
        },
        "tab_fields": emit(TAB_FIELDS),
        "row_fields": emit(ROW_FIELDS),
        "title_fields": emit(TITLE_FIELDS),
        "footnote_fields": emit(FOOTNOTE_FIELDS),
        "row_default_columns": list(ROW_DEFAULT_COLUMNS),
    }


def templates_document() -> dict:
    """Build the JSON document written to ``data/tlf_templates.json``."""
    return {
        "version": SCHEMA_VERSION,
        "templates": [dict(v) for v in SHELL_TEMPLATES.values()],
    }


def line_key(text) -> str:
    """Comparison key for title/footnote lines: case- and spacing-insensitive."""
    return " ".join(as_text(text).split()).casefold()


def unique_lines(texts) -> list:
    """Drop repeated title/footnote lines, keeping the first occurrence.

    A repeated line is never intended: JM_TF prints every TOC title column,
    so a title held three times prints three times.
    """
    seen = set()
    out = []
    for text in texts:
        key = line_key(text)
        if key and key not in seen:
            seen.add(key)
            out.append(text)
    return out
