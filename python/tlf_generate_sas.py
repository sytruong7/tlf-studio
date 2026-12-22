# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- SAS program generation.

Replaces the code-generation half of ``macros/m_read_tlf_meta.sas``. That
macro read the Excel workbook at run time, built ROW_META/TAB_META datasets,
turned every column into a macro variable and then branched on those macro
variables while the program ran. Here the metadata is already resolved: the
branches are taken at generation time and only the surviving code is written
out, so the generated program is a plain SAS program with no metadata
dependency and nothing to resolve at run time.

The generated program still calls the production macros in ``macros/`` --
JM_BIGN, JM_AVAL_COUNT, JM_AVAL_SUM, JM_AVAL_ALLDATA, JM_AVAL_SUM_TRANS,
JM_PGBRK, JM_AVAL_REPORT and friends. None of the statistics are
reimplemented in Python.

Reports with no ``Row_Parameters`` metadata are a different case: those
entries are template-driven and already have a complete hand-written program
under ``templates/``.  For them the generator copies the matching template
program with dataset preflight instead of forcing it through the metadata-driven
JM_AVAL_* path. Registered direct analysis calls bind study metadata and carry
runtime dataset, variable and format guards.

One thing is still emitted as a dataset: ``row_meta``. The presentation logic
ported from ``%update_trans`` merges row attributes onto the transposed data
by block number, and rebuilding that merge as three hundred lines of inline
IF statements would be far less readable than writing the same small table as
explicit assignment statements. It is resolved metadata, not a lookup of an
external file.

Output is deterministic: the same TLF Studio file in gives byte-identical SAS
out unless ``include_timestamp`` is set.
"""

from __future__ import annotations

from datetime import date
import math
import re
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S  # noqa: E402
import tlf_validate as V  # noqa: E402
import tlf_analysis_spec as A  # noqa: E402
import tlf_paths as P  # noqa: E402
import tlf_toc as TOC  # noqa: E402
import tlf_text as T  # noqa: E402
import tlf_generation_profile as GP  # noqa: E402

GENERATOR_NAME = "TLF Studio"
GENERATOR_VERSION = "1.20"
GENERATOR_LABEL = f"{GENERATOR_NAME} {GENERATOR_VERSION}"
PACKAGE_ROOT = P.resource_dir()
TEMPLATE_DIR = P.template_dir()

#: BY variables that shape a parameter/visit table rather than subgroup it.
DESC_LAYOUT_BYVARS = {
    "paramn", "paramcd", "param", "parcat1", "parcat1n", "aperiod",
    "aperiodc", "avisitn", "avisit", "atptn", "atpt",
}

# ---------------------------------------------------------------------------
# Lines reserved by the standard report header and footer.
#
# %JM_TF builds the site's title block from the study TOC. It writes the
# standard header as TITLE1-TITLE2, then the TOC report title as TITLE3 in the
# form "<Type> <Number>^n <Title_Text>", then the population line and any
# further TOC title lines below that. The macro publishes the highest title
# line it used in &lasttitlenum.
#
#     title1    j=l "&company" j=r " Page ^{pageof}"
#     title2    j=l "Protocol &protocol"
#     footnote1 "^{style [outputwidth=100% bordertopcolor=black ...]}"
#
# TLF Studio does not emit literal TITLE statements after %JM_TF. A literal
# TITLE3 would replace the TOC title, drop the table number and clear every
# title below it. Extra generated title lines, such as a BY-value line, must be
# numbered at run time from &lasttitlenum.
#
# FOOTNOTE1 is the fixed program/date line and border rule in the standard
# macro output. TLF Studio footnotes are numbered below it.
# ---------------------------------------------------------------------------
JM_TF_HEADER_FOOTNOTES = 1

# Dictionary-coded variables whose *values* are the row labels of a count
# block (SOC, PT, LLT/HLT/HLGT, ATC class). On such a row Row_Text names the
# block; it must never replace the coded value in the first column.
DICTIONARY_TERM_RE = re.compile(
    r"^(?:\w*decod|\w*bodsys|(?:ae|mh|ce)(?:soc|llt|hlt|hlgt)|cmatc[1-4]|cmclas)$",
    re.I,
)


def is_dictionary_term_var(name: str) -> bool:
    return bool(DICTIONARY_TERM_RE.match((name or "").strip()))


# Row attribute variables written into the generated row_meta dataset, with
# the length each needs. Order is the order they are assigned in.
ROW_META_CHAR = [
    ("row_text", 2000), ("row_var", 60), ("row_fmt", 60), ("row_var_dsin", 60),
    ("row_label_line", 2), ("row_where", 1000), ("row_pct", 2),
    ("row_summary", 10), ("row_count_var", 32), ("row_bign_where", 1000),
    ("row_byvar", 200), ("row_byfmt", 60), ("row_total_only", 2),
]
ROW_META_NUM = ["block_num", "row_block", "row_indent", "row_decimal",
                "row_pageno", "nbign_ord"]


class GenerationError(RuntimeError):
    """Raised when a report cannot be generated at all."""


# ---------------------------------------------------------------------------
# Small SAS emitters
# ---------------------------------------------------------------------------

def q(value) -> str:
    """A SAS single-quoted literal, with embedded quotes doubled."""
    text = "" if value is None else str(value)
    return "'" + text.replace("'", "''") + "'"

_BOX_INDENT = ("\u00a0", " ", "\ufffd")


def box_expression(segments) -> str:
    """Emit header indentation as byte(160), keeping generated SAS ASCII."""
    if isinstance(segments, str):
        segments = S.split_pipe(segments, keep_nbsp=True)
    segments = ["" if value is None else str(value) for value in segments or []]
    if not any(seg[:1] in _BOX_INDENT for seg in segments):
        return q(S.join_pipe(segments))
    parts = []
    text = ""
    for index, segment in enumerate(segments):
        if index:
            text += "|"
        body = segment.lstrip("".join(_BOX_INDENT))
        indent = len(segment) - len(body)
        if indent:
            if text:
                parts.append(q(text))
                text = ""
            parts.append("||".join(["byte(160)"] * indent))
        text += body
    if text:
        parts.append(q(text))
    return "||".join(parts)


def sas_literal(value, datatype: str = "", variable: str = "",
                dataset: str = "", operation: str = "",
                provenance: dict | None = None) -> str:
    """Render a Python metadata value as an explicit SAS literal."""
    context = " / ".join(
        part for part in (
            S.as_text(dataset).upper(),
            S.as_text(variable).upper(),
            S.as_text(operation),
        ) if part)
    prov = provenance or {}
    source = ""
    if prov.get("source_program") or prov.get("source_line"):
        source = (
            f" (source {prov.get('source_program', 'unknown')}:"
            f"{prov.get('source_line', 'unknown')})"
        )

    def fail(reason: str) -> None:
        raise GenerationError(
            f"Generation error: cannot render {context or 'derivation'} as "
            f"a SAS literal: {reason}{source}."
        )

    if value is None:
        fail("value is missing")
    if isinstance(value, bool):
        fail("boolean values are not valid SAS literals")
    if isinstance(value, str):
        if not value.strip():
            fail("value is blank")
        return q(value)
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        if not math.isfinite(value):
            fail("value is not finite")
        return repr(value)
    if isinstance(value, (list, dict)):
        fail(f"{type(value).__name__} values are not valid SAS literals")
    fail(f"{type(value).__name__} values are not valid SAS literals")
    return ""


def fmt_ref(name: str) -> str:
    """Format reference with exactly one trailing dot: ``aetoxgr`` -> ``aetoxgr.``"""
    name = (name or "").strip()
    if not name:
        return ""
    return name if name.endswith(".") else name + "."


def macro_name(program_name: str) -> str:
    """A legal SAS macro name derived from the program name.

    Program names in the workbook use hyphens (``t-TEAE-SOC-SAF``), which a
    macro name cannot contain, so they become underscores. A leading digit
    gets an underscore prefix for the same reason.
    """
    stem = re.sub(r"\.sas$", "", (program_name or "").strip(), flags=re.I)
    name = re.sub(r"[^A-Za-z0-9_]", "_", stem).strip("_") or "tlf_report"
    if name[0].isdigit():
        name = "_" + name
    return name.lower()[:32]


def file_name(program_name: str) -> str:
    """Output file name for a program, always lower-case and ending in ``.sas``.

    Program names are lower-cased everywhere -- the workbook's mixed case
    (``t-TEAE-DBRW-SAF``) was incidental, and a filename that differs from its
    metadata only by case is the kind of thing that works on macOS and breaks
    on a case-sensitive filesystem.
    """
    stem = re.sub(r"\.sas$", "", (program_name or "").strip(), flags=re.I).lower()
    stem = re.sub(r"[^a-z0-9_.\-]", "_", stem) or "tlf_report"
    return stem + ".sas"


def generated_date(today: date | None = None) -> str:
    return (today or date.today()).strftime("%m/%d/%Y")


def sas_comment(text: str) -> str:
    """A complete SAS asterisk-statement comment."""
    body = str(text or "").strip()
    if body.startswith("***"):
        body = body[3:].strip()
    if body.endswith("***;"):
        body = body[:-4].rstrip()
    elif body.endswith("***"):
        body = body[:-3].rstrip()
    elif body.endswith(";"):
        body = body[:-1].rstrip()
    return f"*** {_comment_safe(body)} ***;"


def _is_triple_comment_line(text: str) -> bool:
    stripped = text.lstrip()
    return stripped.startswith("***") and (
        len(stripped) == 3 or stripped[3].isspace() or stripped[3] == ";"
    )


def normalize_generated_comment_line(line: str) -> str:
    """Complete generated ``***`` comments without touching block dividers."""
    if not _is_triple_comment_line(line):
        return line
    ending = "\n" if line.endswith("\n") else ""
    core = line[:-1] if ending else line
    indent = core[:len(core) - len(core.lstrip())]
    return indent + sas_comment(core.strip()) + ending


def normalize_generated_comments(sas: str) -> str:
    return "".join(
        normalize_generated_comment_line(line)
        for line in sas.splitlines(keepends=True)
    )


def normalize_jm_tf_tocver(sas: str) -> str:
    """Generated programs always call the title-footnote macro as TOC v2."""
    return re.sub(r"(JM_TOCVER\s*=\s*)&TOCVER\.?", r"\g<1>2",
                  str(sas or ""), flags=re.I)


M_MACRO_NAMES = (
    "aval_alldata", "aval_count", "aval_report", "aval_sum", "aval_sum_trans",
    "bign", "dataprep", "del_dt_end", "del_dt_start", "fmt", "gen_trt_fmt",
    "get_pgmname", "init", "odsclose", "odsopen", "pgbrk", "prec_decm",
    "read_tlf_meta", "read_tlf_meta2", "templates", "tf", "utl_varcheck",
)
_LEGACY_M_MACRO = re.compile(
    r"%j(m)_(" + "|".join(sorted(M_MACRO_NAMES, key=len, reverse=True))
    + r")(?![A-Za-z0-9_])", re.I)
_LEGACY_PRE_MACRO = re.compile(r"(?<![A-Za-z0-9_])j(m)(_tlf_pre)(?![A-Za-z0-9_])", re.I)
_MACRO_ARGUMENT_KEYWORD = re.compile(r"([A-Za-z_]\w*)\s*=\s*$")


def to_m_macros(sas: str) -> str:
    """Translate public macro calls at the output boundary."""
    names = {match[2].lower() for match in _LEGACY_M_MACRO.finditer(sas)}
    if names:
        # Use the same mask as the parser so quoted values and intervening
        # comments can be skipped without shifting the keyword offsets.
        clean = strip_sas_comments_and_literals(sas)
        deletions = set()
        for name in names:
            for start, _, arguments in _call_arguments(sas, "jm_" + name):
                for keyword, value_start, _ in arguments:
                    if keyword.startswith("jm_"):
                        match = _MACRO_ARGUMENT_KEYWORD.search(clean, start, value_start)
                        if match:
                            deletions.add(match.start(1))
        for offset in sorted(deletions, reverse=True):
            sas = sas[:offset] + sas[offset + 3:]
        sas = _LEGACY_M_MACRO.sub(lambda match: f"%{match[1]}_{match[2]}", sas)

    return _LEGACY_PRE_MACRO.sub(lambda match: f"{match[1]}{match[2]}", sas)


LEGACY_PREFIX_MACROS = M_MACRO_NAMES + ("tlf_pre",)
_LEGACY_COMMENT_MACRO = re.compile(
    r"(?<![A-Za-z0-9_%&])j(m)_("
    + "|".join(sorted((*LEGACY_PREFIX_MACROS, "pbgrk"), key=len, reverse=True))
    + r")(?![A-Za-z0-9_]|\s*\(n\))", re.I)
_LEGACY_IDENTIFIER_PREFIX = re.compile(r"(?<![A-Za-z0-9_%])(_*)jm_", re.I)
_LEGACY_OLD_PREFIX = re.compile(r"(old)jm_", re.I)


def strip_legacy_prefix(sas: str) -> str:
    """Rename legacy identifiers while preserving macro calls and private names."""
    comments = strip_sas_comments_and_literals(sas, keep_literals=True)

    def rename_comment_macro(match: re.Match) -> str:
        if not comments[match.start():match.end()].isspace():
            return match[0]
        name = match[2]
        if name.lower() == "pbgrk":
            name = name[0] + name[2] + name[1] + name[3:]
        return f"{match[1]}_{name}"

    sas = _LEGACY_COMMENT_MACRO.sub(rename_comment_macro, sas)
    while True:
        updated = _LEGACY_IDENTIFIER_PREFIX.sub(r"\1", sas)
        updated = _LEGACY_OLD_PREFIX.sub(r"\1", updated)
        if updated == sas:
            return updated
        sas = updated


# ---------------------------------------------------------------------------
# TOC title guard
#
# JM_TF prints the titles of the TOC row that SAS reads at run time
# (&tocpath.), not the titles held in TLF Studio. The inline guard reads
# SASHELP.VTITLE, drops repeated TITLE4+ lines, renumbers the rest and resets
# &lasttitlenum. It warns so the server TOC still gets refreshed.
# TITLE1-TITLE3 (header block and "<Type> <Number>^n <Title>") stay untouched.
# A macro supports both generated programs and open-code pass-throughs.
# ---------------------------------------------------------------------------
REQUIRE_VARS_DEFINITION = r"""
%macro _tlf_require_vars(ds=,vars=,source_ds=,rptflg=,rptflg_default=);
   %local _i _j _v _d _dsid _found _miss _checkds;
   %let _miss=;
   %if %length(&rptflg_default.) %then %do;
      %if %length(&rptflg.) eq 0 %then %do;
         %put %str(ER)ROR: [TLF Studio] RPTFLG must name an existing study category variable on &source_ds..;
         %abort cancel;
      %end;
   %end;
   %let _checkds=&ds.;
   %if %length(&source_ds.) %then %let _checkds=&source_ds.;
   %do _i=1 %to %sysfunc(countw(&vars.,%str( )));
      %let _v=%scan(&vars.,&_i.,%str( ));
      %let _found=0;
      %do _j=1 %to %sysfunc(countw(&_checkds.,%str( )));
         %let _d=%scan(&_checkds.,&_j.,%str( ));
         %let _dsid=%sysfunc(open(&_d.));
         %if &_dsid. gt 0 %then %do;
            %if %sysfunc(varnum(&_dsid.,&_v.)) gt 0 %then %let _found=1;
            %let _dsid=%sysfunc(close(&_dsid.));
         %end;
      %end;
      %if &_found. eq 0 %then %let _miss=&_miss. &_v.;
   %end;
   %if %length(&_miss.) %then %do;
      %put %str(ER)ROR: [TLF Studio] These variables are not on any of &_checkds. after %nrstr(%m_tlf_pre):&_miss..;
      %if %length(&source_ds.) %then %do;
         %do _i=1 %to %sysfunc(countw(&_miss.,%str( )));
            %let _v=%scan(&_miss.,&_i.,%str( ));
            %put %str(ER)ROR: [TLF Studio] &_v. is expected on &source_ds..;
            %if %length(&rptflg.) %then %do;
               %if %upcase(&_v.) = %upcase(&rptflg.) %then %do;
                  %if %upcase(&_v.) = %upcase(&rptflg_default.) %then
                     %put %str(ER)ROR: [TLF Studio] &_v. is the default RPTFLG for this table.;
                  %else
                     %put %str(ER)ROR: [TLF Studio] &_v. is the selected RPTFLG for this table.;
                  %put %str(ER)ROR: [TLF Studio] Create the study-approved category in &source_ds. or %nrstr(%m_tlf_pre), or pass rptflg= an existing study category variable.;
               %end;
            %end;
         %end;
      %end;
      %put %str(ER)ROR: [TLF Studio] Add the derivation to m_tlf_pre.sas on the SAS server (it is loaded from the autocall folder), then rerun.;
      %abort cancel;
   %end;
%mend _tlf_require_vars;
""".strip()


# A mapped variable must not already be on the working dataset: the variable
# map would overwrite real study data. The generator checks the inventory;
# this stops the run when the inventory is out of date.
MAP_GUARD_DEFINITION = r"""
%macro _tlf_map_guard(ds=,vars=);
   %local _i _v _dsid _hit;
   %let _hit=;
   %let _dsid=%sysfunc(open(&ds.));
   %if &_dsid. gt 0 %then %do;
      %do _i=1 %to %sysfunc(countw(&vars.,%str( )));
         %let _v=%scan(&vars.,&_i.,%str( ));
         %if %sysfunc(varnum(&_dsid.,&_v.)) gt 0 %then %let _hit=&_hit. &_v.;
      %end;
      %let _dsid=%sysfunc(close(&_dsid.));
   %end;
   %if %length(&_hit.) %then %do;
      %put %str(ER)ROR: [TLF Studio] &ds. already carries:&_hit.. The variable map would overwrite study data.;
      %put %str(ER)ROR: [TLF Studio] Refresh the data dictionary, remove these variable_map entries and regenerate.;
      %abort cancel;
   %end;
%mend _tlf_map_guard;
""".strip()


TITLE_GUARD_MACRO = "_tlf_title_guard"

TITLE_GUARD_DEFINITION = r"""
*** TLF Studio TOC title guard: prints each TOC title line once. ***;
*** Called right after the M_TF call. See the TOC section of the manual. ***;
%macro _tlf_title_guard(expected=,mode=fix);
   %local _dup _last _kept _long _line _toc _expected _toc_number;
   %let _dup=0;
   %let _kept=0;
   %let _long=0;
   %let _line=0;
   %let _toc_number=;
   filename _tlftitl temp;
   data _tlf_toc_title(keep=text key);
      set sashelp.vtitle(where=(type='T' and number>=3)) end=eof;
      length key prefix $1000 seen $4000 line $1200;
      retain seen '|' next 3 kept 0 dup 0 long 0;
      file _tlftitl;
      if _n_=1 then put 'title4;';
      if lengthn(text)>=255 then long=1;
      key=text;
      if number=3 and index(key,'^n') then do;
         prefix=compbl(strip(prxchange('s/\^S=\{[^}]*\}//i',-1,substrn(key,1,index(key,'^n')-1))));
         call symputx('_toc_number',scan(prefix,-1,' '),'L');
         key=substr(key,index(key,'^n')+2);
      end;
      key=upcase(compbl(strip(prxchange('s/\^S=\{[^}]*\}//i',-1,key))));
      if key ne '' and index(seen,'|'||strip(key)||'|') then dup+1;
      else do;
         seen=strip(seen)||strip(key)||'|';
         kept+1;
         output;
         if number>3 then do;
            next+1;
            line='title'||strip(put(next,best.))||' j=c '||quote(strip(text),"'")||';';
            put line;
         end;
      end;
      if eof then do;
         call symputx('_dup',dup);
         call symputx('_last',next);
         call symputx('_kept',kept);
         call symputx('_long',long);
      end;
   run;
   %if %symexist(_tlf_exp_number) %then %do;
      %if %length(%superq(_tlf_exp_number)) and "%qupcase(%superq(_tlf_exp_number))" ne "%qupcase(%superq(_toc_number))" %then
         %put %str(WAR)NING: [TLF Studio] TOC number for %jm_get_pgmname is "%superq(_toc_number)" but TLF Studio has "%superq(_tlf_exp_number)". Save Programs in TLF Studio to update the TOC at &tocpath..;
   %end;
   %if %sysfunc(exist(work._tlf_exp_title)) %then %do;
      data _null_;
         length expected expected_key $1000;
         merge work._tlf_toc_title(rename=(text=toc key=toc_key))
               work._tlf_exp_title(rename=(text=expected));
         expected_key=upcase(compbl(strip(prxchange('s/\^S=\{[^}]*\}//i',-1,expected))));
         if toc_key ne expected_key then do;
            call symputx('_line',_n_,'L');
            call symputx('_toc',toc,'L');
            call symputx('_expected',expected,'L');
            stop;
         end;
      run;
      %if &_line. > 0 %then
         %put %str(WAR)NING: [TLF Studio] TOC title line &_line. for %jm_get_pgmname is "%superq(_toc)" but TLF Studio has "%superq(_expected)". Save Programs in TLF Studio to update the TOC at &tocpath..;
   %end;
   %else %if %length(&expected.) %then
      %put NOTE: [TLF Studio] TOC title text check skipped for %jm_get_pgmname: expected titles were not in WORK.;
   %if &_long. %then %do;
      %let mode=warn;
      %put %str(WAR)NING: [TLF Studio] The TOC row for %jm_get_pgmname has a title at the SASHELP.VTITLE text limit - titles were not rewritten. Refresh the TOC at &tocpath. (python tlf_studio.py toc-check).;
   %end;
   %if &_dup. > 0 %then %do;
      %if %upcase(&mode.) = FIX %then %do;
         %include _tlftitl;
         %let lasttitlenum=&_last.;
      %end;
      %if %upcase(&mode.) = FIX %then
         %put %str(WAR)NING: [TLF Studio] The TOC row for %jm_get_pgmname repeats &_dup. title line(s) - each line is printed once. Refresh the TOC at &tocpath. (python tlf_studio.py toc-check).;
      %else
         %put %str(WAR)NING: [TLF Studio] The TOC row for %jm_get_pgmname repeats &_dup. title line(s). Refresh the TOC at &tocpath. (python tlf_studio.py toc-check).;
   %end;
   %if %length(&expected.) and &_kept. > 0 and &_kept. ne &expected. %then
      %put %str(WAR)NING: [TLF Studio] The TOC row for %jm_get_pgmname has &_kept. distinct title line(s) but TLF Studio has &expected.. The TOC at &tocpath. may be stale.;
   filename _tlftitl clear;
   proc datasets library=work nolist nowarn;
      delete _tlf_exp_title _tlf_toc_title;
   quit;
   %if %symexist(_tlf_exp_number) %then %symdel _tlf_exp_number / nowarn;
%mend _tlf_title_guard;
""".strip("\n")


def _executable_jm_tf_end(sas: str) -> int | None:
    """Index just after the first executable %JM_TF(...) call, or None."""
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return None
    match = re.search(r"(?<![A-Za-z0-9_])%JM_TF\s*\(", clean, re.I)
    if not match:
        return None
    depth, index = 1, match.end()
    while index < len(clean) and depth:
        if clean[index] == "(":
            depth += 1
        elif clean[index] == ")":
            depth -= 1
        index += 1
    if depth:
        return None
    semi = re.match(r"[ \t]*;", clean[index:])
    return index + (semi.end() if semi else 0)


def _executable_statement_end(sas: str, macro: str) -> int | None:
    """Index just after the first executable %<macro>...; statement."""
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return None
    # Require a call or a bare semicolon, so %nrstr(%m_tlf_pre) in
    # diagnostic messages cannot be mistaken for preprocessing itself.
    name = rf"(?:jm_|m_){re.escape(macro[3:])}" if macro.lower().startswith("jm_") else macro
    match = re.search(rf"(?<![A-Za-z0-9_])%{name}\b\s*(?:\([^;]*\))?\s*;", clean, re.I)
    return match.end() if match else None


def inject_title_guard(sas: str, expected: int | None, mode: str = "fix",
                       lines: list[str] | None = None, number: str | None = None) -> str:
    """Define the TOC title guard and call it after the %JM_TF call."""
    mode = str(mode or "fix").lower()
    if mode == "off" or TITLE_GUARD_MACRO in sas:
        return sas
    end = _executable_jm_tf_end(sas)
    if end is None:
        return sas
    newline = "\r\n" if "\r\n" in sas else "\n"
    line_start = sas.rfind("\n", 0, end) + 1
    indent = re.match(r"[ \t]*", sas[line_start:]).group(0)
    args = f"expected={expected or ''},mode={mode}"
    call = f"{newline}{indent}%{TITLE_GUARD_MACRO}({args})"
    sas = sas[:end] + call + sas[end:]
    if lines:
        clean = strip_sas_comments_and_literals(sas)
        tf = re.search(r"(?<![A-Za-z0-9_])%JM_TF\s*\(", clean, re.I)
        line_start = sas.rfind("\n", 0, tf.start()) + 1
        indent = re.match(r"[ \t]*", sas[line_start:]).group(0)
        step = ["data _tlf_exp_title; length text $1000;"]
        step.append(f"call symputx('_tlf_exp_number', {q(number or '')}, 'G');")
        step.extend(f"text={q(line)}; output;" for line in lines)
        step.append("run;")
        text = "".join(indent + line + newline for line in step)
        sas = sas[:line_start] + text + sas[line_start:]
        end += len(text)
    # Define in open code after JM_DEL_DT_START, which may clear compiled
    # macros along with WORK. Fall back to the header for other programs.
    insert_at = _executable_statement_end(sas, "JM_DEL_DT_START")
    if insert_at is None or insert_at > end:
        header_end = sas.find("*/")
        insert_at = header_end + 2 if 0 <= header_end < 6000 else 0
    definition = newline + newline + TITLE_GUARD_DEFINITION.replace("\n", newline) + newline
    return sas[:insert_at] + definition + sas[insert_at:]


def _expected_title_count(report: dict) -> int | None:
    return len(TOC.ordered_lines(report, "titles", "title_text")) or None


# ---------------------------------------------------------------------------
# Template-bound generation
#
# Some reports have Row_Parameters, yet their hand-written template does work
# the row metadata cannot describe: it builds TARGET from intermediate
# datasets (first record per subject, stacked parameter groups), or it relies
# on a demo-data helper that is %included. The generic JM_AVAL_* generator
# would call the macros with variables nothing derives (PARAM, PARAMN, AEDUR)
# and SAS stops at the first DATA step. Those reports are generated from the
# template instead, with the template's own macro parameters bound to the
# TLF Studio metadata (treatment variable, population filters, page size).
# ---------------------------------------------------------------------------
PRE_PROGRAM = "m_tlf_pre.sas"
STUDY_INCLUDES = {"jm_tlf_pre.sas", PRE_PROGRAM}


def _executable_includes(sas: str) -> list[tuple[int, int, str]]:
    """(start, end, file name) of every executable %include statement."""
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return []
    found = []
    for match in re.finditer(r"(?<![A-Za-z0-9_])%include\b[^;]*;", clean, re.I):
        text = sas[match.start():match.end()]
        name = re.search(r"[\"']([^\"']+)[\"']", text)
        base = re.split(r"[\\/]", name.group(1))[-1] if name else ""
        found.append((match.start(), match.end(), base))
    return found


def template_driven_reasons(report: dict, sas: str) -> list[str]:
    """Why row metadata alone cannot reproduce this template (empty = it can)."""
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return []
    datasets = {S.as_text(d).upper() for d in report.get("tab_datasets") or []}
    reasons = []
    helpers = sorted({name for _s, _e, name in _executable_includes(sas)
                      if name and name.lower() not in STUDY_INCLUDES})
    if helpers:
        reasons.append("it %includes helper code (" + ", ".join(helpers) + ")")
    step = re.search(r"(?<![A-Za-z0-9_])data\s+target\s*;(.*?)\brun\s*;",
                     clean, re.I | re.S)
    if step:
        source = re.search(r"\b(?:merge|set)\b(.*?);", step.group(1), re.I | re.S)
        names = re.findall(r"[A-Za-z_][A-Za-z0-9_.]*",
                           re.sub(r"\([^)]*\)", " ", source.group(1))) if source else []
        odd = sorted({n.upper() for n in names} - datasets - {"TARGET"})
        if odd:
            reasons.append("TARGET is built from " + ", ".join(odd) +
                           ", which Tab_Datasets does not list")
    # A template that blanks JM_AVAL_COUNT counts or recomputes the percentage
    # over another count (n/m (%) with a visit-level m) prints numbers no shell
    # reproduces: the generic program would report n (%) over the treatment N.
    count = re.search(r"%jm_aval_count\s*\(", clean, re.I)
    alldata = re.search(r"%jm_aval_alldata\s*\(", clean, re.I)
    between = clean[count.end():alldata.start()] if count and alldata else ""
    if (re.search(r"\bjm_aval_count\s*/\s*[A-Za-z_]\w*", between, re.I)
            or re.search(r"\bjm_aval_count\s*=\s*\.\s*;", between, re.I)):
        reasons.append("the template recomputes JM_AVAL_COUNT denominators or blanks counts (n/m display)")
    # Existing shells already reproduce many count post-processing steps.
    # Bind additional templates when that shell loses a counted level.
    generator = SasGenerator(report)
    hidden = generator._hidden_count_level_rows()
    if hidden and not S.as_text(report.get("tab_ae_maxvar")).strip():
        trans = re.search(r"\bjm_trans_by\s*=([^,;]+)", clean, re.I)
        generated_by = {v.lower() for v in generator._transpose_byvars(generator.count_rows)}
        if trans and re.search(r"\bgrpvar\b", trans.group(1), re.I) and "grpvar" not in generated_by:
            reasons.append("the template transposes by GRPVAR, which the generated shell cannot reproduce")
        count = re.search(r"%jm_aval_count\s*\(", clean, re.I)
        alldata = re.search(r"%jm_aval_alldata\s*\(", clean, re.I)
        between = clean[count.end():alldata.start()] if count and alldata else ""
        if (re.search(r"\bdata\s+jm_aval_(?:count|sum)\d+\s*;", between, re.I)
                or re.search(r"\bcreate\s+table\s+\w+\s+as\s+select\b[^;]*\bjm_aval_count\d+\b",
                             between, re.I | re.S)):
            reasons.append("the template post-processes JM_AVAL_COUNT/JM_AVAL_SUM output (denominators, display values)")
    return reasons


def template_macro_parameters(sas: str, macro: str) -> list[tuple[str, str]]:
    """Parameters (name, default) of the template's %macro <macro>(...) header."""
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return []
    head = re.search(rf"(?<![A-Za-z0-9_])%macro\s+{re.escape(macro)}\s*\(", clean, re.I)
    if not head:
        return []
    depth, index, start, parts = 1, head.end(), head.end(), []
    while index < len(clean) and depth:
        char = clean[index]
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        elif char == "," and depth == 1:
            parts.append(sas[start:index])
            start = index + 1
        index += 1
    parts.append(sas[start:index - 1])
    out = []
    for part in parts:
        name, _eq, default = part.partition("=")
        if name.strip():
            out.append((name.strip(), default.strip()))
    return out


def _template_text(name: str) -> str:
    path = TEMPLATE_DIR / name
    return T.decode_sas_bytes(path.read_bytes()) if path.is_file() else ""


def _assigned_variables(sas: str) -> set[str]:
    """Variables a SAS source assigns, including 'if ... then var=...;'."""
    found = set()
    for statement in strip_sas_comments_and_literals(sas).split(";"):
        match = re.match(
            r"\s*(?:(?:if\b.*?\bthen|else)\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)",
            statement, re.I | re.S)
        if match and match.group(1).lower() not in {
                "if", "else", "then", "do", "where", "by", "libname",
                "filename", "options", "format", "length"}:
            found.add(match.group(1).upper())
    return found


def _balanced(text: str) -> bool:
    depth = 0
    for char in strip_sas_comments_and_literals(text):
        depth += (char == "(") - (char == ")")
        if depth < 0:
            return False
    return depth == 0


# A template that reads source variables the generator cannot see in the row
# metadata declares them in a comment, so the same inventory check and runtime
# guard used for removed demo helpers apply:
#     *** TLF Studio requires: atoxgrn btoxgrn ***;
DECLARED_REQUIREMENTS_RE = re.compile(
    r"^[ \t]*\*+[ \t]*TLF Studio requires[ \t]*:[ \t]*"
    r"([A-Za-z_][A-Za-z0-9_ \t]*?)[ \t]*\*+[ \t]*;", re.I | re.M)


def _declared_requirements(sas: str) -> set[str]:
    """Source variables a template declares it reads after %m_tlf_pre."""
    found: set[str] = set()
    for match in DECLARED_REQUIREMENTS_RE.finditer(str(sas or "")):
        found.update(name.upper() for name in match.group(1).split())
    return found


# ---------------------------------------------------------------------------
# Study variable map
#
# Templates read standard ADaM names. When the study ADaM holds the same
# information under other names or codings, the report's analysis_spec input
# for that dataset carries a variable_map. Each entry derives one standard
# variable from existing variables, right after %m_tlf_pre:
#     {"variable": "ATOXGRN", "datatype": "numeric",
#      "expression": "input(lbtoxgr,?? best.)"}
# Character entries also need "length". The map is applied only to template-
# bound programs and only when the dataset has a complete source inventory,
# so a real study variable is never overwritten.
# ---------------------------------------------------------------------------
VARIABLE_MAP_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,31}$")
_SAS_LITERAL_RE = re.compile(
    r"'(?:''|[^'])*'(?:dt|d|t|n|x)?|\"(?:\"\"|[^\"])*\"(?:dt|d|t|n|x)?", re.I)


def _expression_variables(expression: str) -> set[str]:
    """Variables a SAS expression reads; function and format names are skipped."""
    text = _SAS_LITERAL_RE.sub(" ", str(expression or ""))
    found: set[str] = set()
    for match in re.finditer(r"(?<![A-Za-z0-9_$.])[A-Za-z_][A-Za-z0-9_]{0,31}\b", text):
        if text[match.end():].lstrip().startswith(("(", ".")):
            continue
        low = match.group(0).lower()
        if low not in SAS_KEYWORDS and low != "of":
            found.add(low.upper())
    return found


def _variable_map(report: dict) -> tuple[list[dict], list[str]]:
    """(usable variable_map entries, errors) from analysis_spec.inputs.

    Entries keep their stored order and gain "dataset" and "sources".
    """
    datasets = {S.as_text(d).upper() for d in report.get("tab_datasets") or []}
    entries: list[dict] = []
    errors: list[str] = []
    seen: set[tuple[str, str]] = set()
    for item in (report.get("analysis_spec") or {}).get("inputs", []):
        raw = item.get("variable_map")
        if not raw:
            continue
        dataset = S.as_text(item.get("dataset")).upper()
        if not isinstance(raw, list) or dataset not in datasets:
            errors.append(
                f"Generation error: variable_map for {dataset or '(blank)'} cannot be "
                "used: it must be a list on an input that Tab_Datasets lists.")
            continue
        for entry in raw:
            entry = entry if isinstance(entry, dict) else {}
            variable = S.as_text(entry.get("variable")).strip().upper()
            expression = S.as_text(entry.get("expression")).strip()
            character = S.as_text(entry.get("datatype")).strip().lower().startswith("char")
            length = S.as_int(entry.get("length"))
            problem = ""
            if not VARIABLE_MAP_NAME_RE.match(variable):
                problem = "the variable name is not a valid SAS name"
            elif (dataset, variable) in seen:
                problem = "the variable is mapped more than once"
            elif not expression:
                problem = "the expression is blank"
            elif re.search(r"[;%&\r\n]|/\*|\*/", expression):
                problem = "the expression may not contain ; % & comments or line breaks"
            elif (not _balanced(expression)
                  or re.search("['\"]", _SAS_LITERAL_RE.sub(" ", expression))):
                problem = "the expression has unbalanced parentheses or quotes"
            elif character and not (length and 1 <= length <= 32767):
                problem = "a character mapping needs a length from 1 to 32767"
            if problem:
                errors.append(
                    f"Generation error: variable_map entry for {dataset}."
                    f"{variable or '(blank)'} cannot be used: {problem}.")
                continue
            seen.add((dataset, variable))
            entries.append({
                "dataset": dataset, "variable": variable, "expression": expression,
                "length": length if character else None,
                "sources": _expression_variables(expression)})
    return entries, errors


def _variable_map_lines(entries: list[dict]) -> list[str]:
    """SAS that applies the variable map, one DATA step per dataset."""
    lines: list[str] = []
    for dataset in dict.fromkeys(entry["dataset"] for entry in entries):
        group = [entry for entry in entries if entry["dataset"] == dataset]
        name = dataset.lower()
        targets = " ".join(entry["variable"].lower() for entry in group)
        lines += [
            f"    *** TLF Studio variable map for {dataset}: standard names "
            "derived from study variables ***;",
            f"    %_tlf_map_guard(ds={name},vars={targets});",
            f"    data {name};",
            f"        set {name};",
        ]
        lines += [f"        length {entry['variable'].lower()} ${entry['length']};"
                  for entry in group if entry["length"]]
        lines += [f"        {entry['variable'].lower()}={entry['expression']};"
                  for entry in group]
        lines.append("    run;")
    return lines


def _row_category_var(report: dict) -> tuple[str, list[str]]:
    """Select the single non-dummy category used by template-bound rows."""
    rows = report.get("rows") or []
    values = {}
    for row in rows:
        value = S.as_text(row.get("row_var")).strip()
        if value and value.lower() != "dummy":
            values.setdefault(value.upper(), value)
    if not values:
        return "", []
    if len(values) != 1:
        return "", ["Generation error: RPTFLG requires one non-dummy row_var; found "
                    + ", ".join(sorted(values)) + "."]
    selected = next(iter(values.values()))
    if not VARIABLE_MAP_NAME_RE.fullmatch(selected):
        return "", [f"Generation error: RPTFLG row_var {selected!r} is not a valid SAS name."]
    if any(selected.upper() not in {v.upper() for v in
           S.as_text(row.get("row_byvar")).split()} for row in rows):
        return "", [f"Generation error: selected RPTFLG {selected} must appear in every row_byvar."]
    return selected, []


# Rowless templates that call a production analysis macro directly.
STUB_MARKER = "THIS PROGRAM WAS NOT GENERATED."
GENERATED_STUB_HEADER = STUB_MARKER
GENERATED_STUB_MESSAGE = "metadata is incomplete - no SAS was generated."


def is_stub(text: str) -> bool:
    """Identify diagnostic content that must not be delivered as a program."""
    return STUB_MARKER in text


def is_generated_stub(text: str, file_name: str) -> bool:
    """Recognize only a Studio header followed by its filename-specific error."""
    header, delimiter, body = text.replace("\r\n", "\n").partition("*/")
    if (not delimiter or not header.lstrip().startswith("/*")
            or GENERATED_STUB_HEADER not in header
            or not re.search(r"(?m)^\s*\*?\s*GENERATED BY:[ \t]*TLF Studio\b[^\n]*$", header)):
        return False
    body = re.sub(r"\s+", "", body)
    # Only the filename is case-insensitive; the error must otherwise be exact.
    pattern = (re.escape("%put%str(ER)ROR:[")
               + "(?i:" + re.escape(re.sub(r"\s+", "", file_name)) + ")"
               + re.escape("]metadataisincomplete-noSASwasgenerated.;"))
    return bool(re.fullmatch(pattern, body))


DIRECT_CALL_NON_ARGUMENT_KEYS = {"requires", "formats", "notes", "list_vars", "list_formats", "optional_vars"}

DIRECT_CALL_BINDINGS = {
    "jm_sum_tte_km": {
        "pop_set": {"dataset": "ADSL", "from": "tab_pop"},
        "adtte_set": {"dataset": "ADTTE", "from": "tab_pop"},
        "trtvar": {"from": "tab_trt"},
        "requires": {
            "ADSL": ["studyid", "usubjid", "{trt}", "{trt}N"],
            "ADTTE": ["studyid", "usubjid", "{trt}", "{trt}N", "paramcd", "aval", "cnsr", "evntdesn"],
        },
        "formats": ["evntdesc_fmt", "cnsrreas_fmt"],
        "notes": [
            "Generated from the hand-written template with its direct %JM_SUM_TTE_KM call bound to the TLF Studio metadata.",
            "Owner review: JM_SUM_TTE_KM comp_trtn_value defaults to 2; confirm the comparison treatment.",
            "Owner review: KM timepoints default to 3 6 12 months; confirm the study timepoints.",
        ],
    },
    "jm_sum_bor": {
        "pop_set": {"dataset": "ADSL", "from": "tab_pop"},
        "adrs_set": {"dataset": "ADRS", "from": "tab_pop"},
        "ttr_set": {"dataset": "ADTTE", "from": "tab_pop", "optional": True},
        "trtvar": {"from": "tab_trt"},
        "requires": {
            "ADSL": ["studyid", "usubjid", "{trt}"],
            "ADRS": ["usubjid", "paramcd", "aval"],
            "ADTTE": ["usubjid", "paramcd", "aval"],
        },
        "formats": ["bor_fmt", "bor_ne_reas_fmt"],
        "notes": [
            "Generated from the hand-written template with its direct %JM_SUM_BOR call bound to the TLF Studio metadata.",
            "Owner review: JM_SUM_BOR comp_trtn_value uses the template comparison treatment; confirm it for this study.",
            "Owner review: JM_SUM_BOR strata_var, subgrpvar and bor_ne_reas_var retain the template choices; confirm these study variables before use.",
        ],
    },
    "jm_sum_dor_pfs_os": {
        "pop_set": {"dataset": "ADSL", "from": "tab_pop"},
        "adtte_set": {"dataset": "ADTTE", "from": "tab_pop"},
        "trtvar": {"from": "tab_trt"},
        "requires": {
            "ADSL": ["studyid", "usubjid", "{trt}", "{trt}N"],
            "ADTTE": ["usubjid", "paramcd", "aval", "cnsr"],
        },
        "optional_vars": {"subgrpvar": "ADSL"},
        "formats": [],
        "notes": [
            "Generated from the hand-written template with its direct %JM_SUM_DOR_PFS_OS call bound to the TLF Studio metadata.",
            "Owner review: JM_SUM_DOR_PFS_OS timelist defaults to 3 6 12\\3 6 12\\6 12 18; confirm the study timepoints.",
        ],
    },
    "jm_sum_orr_subgrp": {
        "pop_set": {"dataset": "ADSL", "from": "tab_pop"},
        "adrs_set": {"dataset": "ADRS", "from": "tab_pop"},
        "trtvar": {"from": "tab_trt"},
        "requires": {
            "ADSL": ["studyid", "usubjid", "{trt}", "{trt}N"],
            "ADRS": ["studyid", "usubjid", "paramcd", "aval"],
        },
        "list_vars": {"subgrpvar": "ADSL"},
        "list_formats": ["subgrpvar_fmt"],
        "notes": [
            "Generated from the hand-written template with its direct %JM_SUM_ORR_SUBGRP call bound to the TLF Studio metadata.",
            "Owner review: JM_SUM_ORR_SUBGRP retains the template subgroup list and paramcd; confirm these study choices before use.",
        ],
    },
}

REQUIRE_DS_DEFINITION = r"""
%macro _tlf_require_ds(ds=);
   %local _i _d;
   %do _i=1 %to %sysfunc(countw(&ds.));
      %let _d=%scan(&ds.,&_i.);
      %if not %sysfunc(exist(work.&_d.)) %then %do;
         %put %str(ER)ROR: [TLF Studio] %jm_get_pgmname needs WORK.&_d., which %nrstr(%m_tlf_pre) did not create (not in the ADaM library?).;
         %abort cancel;
      %end;
   %end;
%mend _tlf_require_ds;
""".strip("\n")

REQUIRE_FMTS_DEFINITION = r"""
%macro _tlf_require_fmts(fmts=);
   %local _i _f _n _miss;
   %let _miss=;
   %do _i=1 %to %sysfunc(countw(&fmts.,%str( )));
      %let _f=%upcase(%scan(&fmts.,&_i.,%str( )));
      proc sql noprint;
         select count(*) into :_n trimmed from dictionary.formats
         where libname='WORK' and upcase(fmtname)="&_f.";
      quit;
      %if &_n. eq 0 %then %let _miss=&_miss. &_f.;
   %end;
   %if %length(&_miss.) %then %do;
      %put %str(ER)ROR: [TLF Studio] These formats are not in WORK after %nrstr(%m_tlf_pre):&_miss..;
      %put %str(ER)ROR: [TLF Studio] Add them to TLF_Formats.xlsx (loaded by %nrstr(%m_fmt)) or define them in the template, then rerun.;
      %abort cancel;
   %end;
%mend _tlf_require_fmts;
""".strip("\n")


def _load_data_dictionary() -> dict:
    """Active study dictionary; absent member metadata means unknown."""
    import json
    path = P.work_dir() / "data" / "tlf_data_dictionary.json"
    if not path.is_file():
        path = P.resource_path("data", "tlf_data_dictionary.json")
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def _call_arguments(sas: str, macro: str) -> list[tuple[int, int, list[tuple[str, int, int]]]]:
    """Executable calls and named argument value spans, preserving all quoting."""
    clean = strip_sas_comments_and_literals(sas)
    calls = []
    for head in re.finditer(rf"(?<![A-Za-z0-9_])%{re.escape(macro)}\s*\(", clean, re.I):
        depth, index, start, parts = 1, head.end(), head.end(), []
        while index < len(clean) and depth:
            char = clean[index]
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
            elif char == "," and depth == 1:
                parts.append((start, index))
                start = index + 1
            index += 1
        if depth:
            continue
        parts.append((start, index - 1))
        args = []
        for a, b in parts:
            match = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*", clean[a:b])
            if match:
                v = a + match.end()
                end = b
                while end > v and sas[end - 1].isspace():
                    end -= 1
                args.append((match.group(1).lower(), v, end))
        calls.append((head.start(), index, args))
    return calls


def bind_template_decimals(sas: str, report: dict) -> tuple[str, list[str]]:
    """Apply explicit count precision to the executable calls in a template."""
    values = {row["row_decimal"] for row in report.get("rows") or []
              if row.get("row_summary") == "count" and row.get("row_decimal") is not None}
    if not values:
        return sas, []
    if len(values) > 1:
        return sas, ["Decimal places differ between rows; the template's SIGD was kept."]

    value = str(next(iter(values)))
    clean = strip_sas_comments_and_literals(sas)
    visible = strip_sas_comments_and_literals(sas, keep_literals=True)
    keyword_span = re.compile(r"[A-Za-z_]\w*\s*=(\s*)$")
    edits: list[tuple[int, int, str]] = []
    for macro, keyword in (("m_aval_count", "sigd"), ("jm_aval_count", "jm_sigd")):
        for call_start, call_end, args in _call_arguments(sas, macro):
            existing = next(((start, end) for name, start, end in args
                             if name in {"sigd", "jm_sigd"}), None)
            if existing:
                start, end = existing
                # Include quoted values masked by the parser, and leave
                # surrounding whitespace and comments in place.
                value_start = keyword_span.search(clean, call_start, start).start(1)
                argument = visible[value_start:end]
                start = value_start + len(argument) - len(argument.lstrip())
                end = max(start, value_start + len(argument.rstrip()))
                edits.append((start, end, value))
            elif args:
                start = keyword_span.search(clean, call_start, args[-1][1]).start()
                edits.append((start, start, f"{keyword}={value}, "))
            else:
                opening = clean.index("(", call_start, call_end)
                closing = call_end - 1
                separator = ", " if visible[opening + 1:closing].strip() else ""
                edits.append((closing, closing, f"{separator}{keyword}={value}"))
    for start, end, text in sorted(edits, reverse=True):
        sas = sas[:start] + text + sas[end:]
    return sas, []


def _pre_calls(sas: str) -> list[tuple[int, int, list[tuple[str, int, int]]]]:
    return sorted(_call_arguments(sas, "jm_tlf_pre") + _call_arguments(sas, "m_tlf_pre"),
                  key=lambda call: call[0])


def _bound_pre_datasets(sas: str) -> set[str]:
    for _start, _end, args in _pre_calls(sas):
        for name, a, b in args:
            if name == "dtnames":
                return _dataset_names(sas[a:b])
    return set()


def _active_pre_text(sas: str, dtnames: set[str]) -> str:
    """Mask inactive DTNAMES and WORK existence gates without shifting offsets."""
    clean = strip_sas_comments_and_literals(sas)
    inactive = []
    gates = (
        (re.compile(r"%if\s+%index\s*\(\s*%upcase\s*\(\s*&dtnames\.?\s*\)\s*,\s*(\w+)\s*\)\s*gt\s*0\s*%then\s*%do\s*;", re.I), False),
        (re.compile(r"%if\s+%sysfunc\s*\(\s*exist\s*\(\s*work\s*\.\s*(\w+)\s*\)\s*\)\s*%then\s*%do\s*;", re.I), True),
    )
    for gate, all_when_blank in gates:
        for match in gate.finditer(clean):
            if match.group(1).upper() in dtnames or (all_when_blank and not dtnames):
                continue
            depth = 1
            for token in re.finditer(r"%(do|end)\b[^;]*;", clean[match.end():], re.I):
                depth += 1 if token.group(1).lower() == "do" else -1
                if depth == 0:
                    inactive.append((match.start(), match.end() + token.end()))
                    break
    for a, b in sorted(inactive, reverse=True):
        sas = sas[:a] + " " * (b - a) + sas[b:]
    return sas


def _pre_dataset_assignments(sas: str, dtnames: set[str]) -> dict[str, set[str]]:
    """Assignments by DATA output, excluding inactive dataset-gated blocks."""
    clean = strip_sas_comments_and_literals(_active_pre_text(sas, dtnames))
    outputs = {}
    for step in re.finditer(r"\bdata\s+([^;]+);(.*?)\brun\s*;", clean, re.I | re.S):
        names = _dataset_names(step.group(1))
        assigned = _assigned_variables(step.group(2))
        for name in names:
            outputs.setdefault(name.split(".")[-1], set()).update(assigned)
    return outputs


def _dataset_names(value: str) -> set[str]:
    """Literal dataset names, excluding options and unresolved macro references."""
    text = value.strip()
    while re.match(r"^%(?:str|nrstr|bquote|nrbquote)\s*\(", text, re.I) and text.endswith(")"):
        text = text[text.index("(") + 1:-1].strip()
    clean = strip_sas_comments_and_literals(text)
    depth = 0
    out = []
    for char in clean:
        if char == "(":
            depth += 1
        if depth == 0:
            out.append(char)
        if char == ")":
            depth = max(0, depth - 1)
    found = set()
    for token in re.split(r"[\s\\]+", "".join(out)):
        if re.fullmatch(r"(?:[A-Za-z_][A-Za-z0-9_]{0,31}\.)?[A-Za-z_][A-Za-z0-9_]{0,31}", token):
            if token.upper() != "_NULL_":
                found.add(token.upper())
    return found


def _template_dataset_reads(sas: str) -> tuple[set[str], set[str]]:
    clean = strip_sas_comments_and_literals(sas)
    reads, created = set(), set()
    for match in re.finditer(r"\b(?:set|merge)\s+([^;]+);", clean, re.I):
        reads.update(_dataset_names(sas[match.start(1):match.end(1)]))
    for match in re.finditer(r"\bdata\s+([^;]+);", clean, re.I):
        created.update(_dataset_names(sas[match.start(1):match.end(1)]))
    for match in re.finditer(r"\b(?:out|jm_outdsn)\s*=\s*([A-Za-z_][A-Za-z0-9_.]*)|\bcreate\s+table\s+([A-Za-z_][A-Za-z0-9_.]*)", clean, re.I):
        created.add((match.group(1) or match.group(2)).upper())
    for match in re.finditer(r"\bods\s+output\s+([^;]+);", clean, re.I):
        created.update(name.upper() for name in re.findall(
            r"=\s*([A-Za-z_][A-Za-z0-9_.]*)", match.group(1)))
    for macro in set(re.findall(r"%([A-Za-z_][A-Za-z0-9_]*)\s*\(", clean)):
        for _a, _b, args in _call_arguments(sas, macro):
            for name, a, b in args:
                # EVAL_SET carries a condition and display label, not a dataset.
                if name.endswith("_set") and name != "eval_set":
                    reads.update(_dataset_names(sas[a:b]))
                elif name.endswith(("_output", "_outdsn")):
                    created.update(_dataset_names(sas[a:b]))
    return reads, created


def _dataset_preflight(sas: str, report: dict, dictionary: dict) -> tuple[list[str], list[str]]:
    reads, created = _template_dataset_reads(sas)
    sources = {S.as_text(d).upper() for d in report.get("tab_datasets") or []}
    reads.update(sources)
    created = {n.removeprefix("WORK.") for n in created}
    pre_text = _template_text(PRE_PROGRAM)
    dtnames = _bound_pre_datasets(sas)
    selected = dtnames if _pre_calls(sas) else sources
    active_pre = _active_pre_text(pre_text, selected)
    pre = _pre_dataset_assignments(pre_text, selected)
    pre_reads, pre_created = _template_dataset_reads(active_pre)
    pre_sources = {n.split(".")[-1] for n in pre_reads}
    created.update(set(pre) - pre_sources - sources)
    members = {S.as_text(n).upper() for n in dictionary.get("library_members") or []}
    complete = dictionary.get("library_members_status") == "complete" and "library_members" in dictionary
    warnings, errors = [], []
    if dtnames:
        produced = {n.removeprefix("WORK.") for n in pre_created}
        seen = set()
        # A first DATA X; SET X; step requires an existing input. It cannot
        # satisfy its own read merely by declaring X as an output.
        clean_pre = strip_sas_comments_and_literals(active_pre)
        for step in re.finditer(r"\bdata\s+([^;]+);(.*?)\brun\s*;", clean_pre, re.I | re.S):
            step_reads, step_created = _template_dataset_reads(active_pre[step.start():step.end()])
            step_reads = {n.removeprefix("WORK.") for n in step_reads}
            step_created = {n.removeprefix("WORK.") for n in step_created}
            produced.difference_update((step_reads & step_created) - seen)
            seen.update(step_created - step_reads)
        for full in sorted(pre_reads):
            name = full.removeprefix("WORK.")
            if name not in sources and name not in produced:
                errors.append(f"Generation error: %m_tlf_pre reads WORK.{name} outside a dataset gate, but dtnames={' '.join(sorted(dtnames))} does not copy it. Add {name} to Tab_Datasets or gate that block in m_tlf_pre.sas.")
    program = S.as_text(report.get("tab_program_name"))
    provenance = dictionary.get("library_members_provenance") or "complete study library inventory"
    for full in sorted(reads):
        name = full.split(".")[-1]
        library = full.startswith("ADAM.")
        if not library and name not in sources and name in created:
            continue
        source = library or name in sources or name in members or name in pre
        if complete:
            if source and name not in members:
                errors.append(f"Generation error: {program} reads {name}, which is not in the study ADaM library ({provenance}). Add {name} to the ADaM library and refresh the data dictionary, or set Study status to Not applicable for this study.")
            elif not source and name not in created:
                legacy_macros = []
                if name == "ADSL_":
                    clean = strip_sas_comments_and_literals(sas)
                    for macro in sorted(set(re.findall(r"%([A-Za-z_][A-Za-z0-9_]*)\s*\(", clean))):
                        if macro.lower() in DIRECT_CALL_BINDINGS:
                            continue
                        for _a, _b, args in _call_arguments(sas, macro):
                            if any(arg.endswith("_set") and arg != "eval_set" and
                                   "ADSL_" in {n.split(".")[-1] for n in _dataset_names(sas[a:b])}
                                   for arg, a, b in args):
                                legacy_macros.append(macro.lower())
                if legacy_macros:
                    for macro in dict.fromkeys(legacy_macros):
                        errors.append(f"Generation error: {program} passes legacy WORK.ADSL_ to %{macro}, which TLF Studio does not bind yet. Add a DIRECT_CALL_BINDINGS entry for %{macro}, or define ADSL_ in the template.")
                else:
                    errors.append(f"Generation error: {program} reads WORK.{name}, which neither the ADaM library nor %m_tlf_pre creates.")
        elif name not in created:
            warnings.append(f"Study ADaM library member list is unknown: {program} reads {full}; dataset availability will be checked after %m_tlf_pre.")
    return warnings, list(dict.fromkeys(errors))


def _insert_runtime_checks(sas: str, lines: list[str], definitions: list[str]) -> tuple[str, list[str]]:
    end = _executable_statement_end(sas, "JM_TLF_PRE")
    if end is None:
        return sas, ["Generation error: runtime guards require an executable %m_tlf_pre call."]
    newline = "\r\n" if "\r\n" in sas else "\n"
    sas = sas[:end] + "".join(newline + "   " + line for line in lines) + sas[end:]
    insert_at = _executable_statement_end(sas, "JM_DEL_DT_START")
    if insert_at is None or insert_at > end:
        header_end = sas.find("*/")
        insert_at = header_end + 2 if 0 <= header_end < 6000 else 0
    definition = "".join(newline + newline + text.replace("\n", newline) for text in definitions) + newline
    return sas[:insert_at] + definition + sas[insert_at:], []


def _direct_filters(report: dict, allowed_datasets: set[str]) -> tuple[dict[str, list[str]], list[str]]:
    tagged = {}
    filters = [p for p in (report.get("analysis_spec") or {}).get("preprocessing", []) if p.get("operation") == "filter"]
    errors = []
    for raw in report.get("tab_pop") or []:
        text = S.as_text(raw).strip()
        if not text:
            continue
        matches = [p for p in filters if S.as_text((p.get("filter") or {}).get("original_sas")).strip() == text]
        datasets = {S.as_text(p.get("dataset")).upper() for p in matches}
        if len(datasets) != 1 or next(iter(datasets), "") not in allowed_datasets:
            allowed = " or ".join(sorted(allowed_datasets))
            errors.append(f"Generation error: population filter {text!r} cannot be tagged unambiguously to {allowed} in analysis_spec.preprocessing.")
        else:
            dataset = next(iter(datasets))
            tagged.setdefault(dataset, []).append(text)
    return tagged, errors


def bind_direct_call(sas: str, report: dict) -> tuple[str, list[str], list[str]]:
    warnings, errors = [], []
    trt = S.as_text(report.get("tab_trt")).strip()
    trtn = S.as_text(report.get("tab_trtn")).strip()
    if not VARIABLE_MAP_NAME_RE.fullmatch(trt):
        errors.append("Generation error: Tab_Trt must be a valid SAS variable for the direct analysis call.")
    if trtn and trtn.upper() != (trt + "N").upper():
        errors.append(f"Generation error: the template derives the numeric treatment variable as <Tab_Trt>N, but Tab_Trt={trt} and Tab_TrtN={trtn} do not follow that pattern.")
    bound_calls = {macro: binding for macro, binding in DIRECT_CALL_BINDINGS.items()
                   if _call_arguments(sas, macro)}
    allowed_datasets = {source["dataset"] for binding in bound_calls.values()
                        for source in binding.values() if isinstance(source, dict) and "dataset" in source}
    tagged, filter_errors = _direct_filters(report, allowed_datasets)
    errors.extend(filter_errors)
    edits, required, formats = [], {}, []
    for macro, binding in DIRECT_CALL_BINDINGS.items():
        calls = _call_arguments(sas, macro)
        if not calls:
            continue
        if len(calls) != 1:
            errors.append(f"Generation error: expected one executable %{macro} call, found {len(calls)}.")
            continue
        args = calls[0][2]
        named = {name: (a, b) for name, a, b in args}
        call_datasets = set()
        for name, source in binding.items():
            if name in DIRECT_CALL_NON_ARGUMENT_KEYS:
                continue
            if name not in named:
                errors.append(f"Generation error: direct %{macro} call has no {name} argument.")
                continue
            a, b = named[name]
            if source.get("optional") and not sas[a:b].strip():
                continue
            if source["from"] == "tab_trt":
                a, b = named[name]
                value = sas[a:b] if sas[a:b].upper() == trt.upper() else trt
            else:
                ds = source["dataset"]
                call_datasets.add(ds)
                text = " and ".join(tagged.get(ds, []))
                value = ds.lower() + (f"(where=({text}))" if text else "")
            a, b = named[name]
            edits.append((a, b, value))
        for ds, variables in binding["requires"].items():
            if ds not in call_datasets:
                continue
            required[ds] = list(dict.fromkeys(v.format(trt=trt).lower() for v in variables))
            for text in tagged.get(ds, []):
                required[ds].extend(v.lower() for v in sorted(_expression_variables(text)) if v.lower() not in required[ds])
        for name, ds in binding.get("optional_vars", {}).items():
            if name in named:
                a, b = named[name]
                value = sas[a:b].strip()
                if VARIABLE_MAP_NAME_RE.fullmatch(value):
                    required.setdefault(ds, []).append(value.lower())
                    required[ds] = list(dict.fromkeys(required[ds]))
        for name, ds in binding.get("list_vars", {}).items():
            if name not in named:
                errors.append(f"Generation error: direct %{macro} call has no {name} argument.")
                continue
            a, b = named[name]
            required.setdefault(ds, []).extend(
                value.lower() for token in sas[a:b].split("\\")
                if VARIABLE_MAP_NAME_RE.fullmatch(value := token.strip()))
            required[ds] = list(dict.fromkeys(required[ds]))
        for name in binding.get("list_formats", []):
            if name not in named:
                errors.append(f"Generation error: direct %{macro} call has no {name} argument.")
                continue
            a, b = named[name]
            formats.extend(value for token in sas[a:b].split("\\")
                           if VARIABLE_MAP_NAME_RE.fullmatch(value := token.strip()))
        for name in binding.get("formats", []):
            if name in named:
                a, b = named[name]
                value = sas[a:b].strip().rstrip(".").lstrip("$")
                if not VARIABLE_MAP_NAME_RE.fullmatch(value):
                    errors.append(f"Generation error: {name} must name a literal study format.")
                else:
                    formats.append(value)
    clean = strip_sas_comments_and_literals(sas)
    for match in re.finditer(r"%J?M_TLF_PRE\s*(?:\(\s*\))?\s*;", clean, re.I):
        edits.append((match.start(), match.end(), "%M_TLF_PRE(dtnames=" + " ".join(S.as_text(d).lower() for d in report.get("tab_datasets") or []) + ");"))
    for a, b, value in sorted(edits, reverse=True):
        sas = sas[:a] + value + sas[b:]
    assigned = _pre_dataset_assignments(_template_text(PRE_PROGRAM), _bound_pre_datasets(sas))
    inventories = {}
    for item in (report.get("analysis_spec") or {}).get("inputs", []):
        inventory = item.get("source_inventory") or {}
        if inventory.get("library") == "ADAM" and inventory.get("inventory_status") == "complete":
            inventories[S.as_text(item.get("dataset")).upper()] = {S.as_text(v).upper() for v in inventory.get("variables") or []}
    maps, map_errors = _variable_map(report)
    errors.extend(map_errors)
    applied, created = [], {}
    for entry in maps:
        ds, target = entry["dataset"], entry["variable"]
        if ds not in inventories:
            errors.append(f"Generation error: variable_map for {ds}.{target} requires a complete source inventory.")
        elif target in inventories[ds] | assigned.get(ds, set()):
            warnings.append(f"Variable map for {ds}.{target} was not applied: already present or derived on that dataset.")
        else:
            applied.append(entry)
            created.setdefault(ds, set()).add(target)
            required.setdefault(ds, []).extend(v.lower() for v in sorted(entry["sources"]) if v.lower() not in required.get(ds, []))
            warnings.append(f"Variable map: {ds}.{target} is derived as {entry['expression']} after the runtime guards. Confirm this mapping before the output is used.")
    for ds, variables in required.items():
        required[ds] = [v for v in variables if v.upper() not in created.get(ds, set())]
        for var in required[ds]:
            if ds in inventories and var.upper() not in inventories[ds] | assigned.get(ds, set()):
                errors.append(f"Generation error: {ds}.{var.upper()} is not in its complete source inventory and is not derived on {ds} by %m_tlf_pre. Supply the study-approved variable or add an owner-approved variable_map on {ds}.")
    lines = ["%_tlf_require_ds(ds=" + " ".join(S.as_text(d).lower() for d in report.get("tab_datasets") or []) + ");"]
    lines.extend(f"%_tlf_require_vars(ds={ds.lower()},vars={' '.join(variables)});" for ds, variables in required.items())
    if formats:
        lines.append("%_tlf_require_fmts(fmts=" + " ".join(dict.fromkeys(formats)) + ");")
    definitions = [REQUIRE_DS_DEFINITION, REQUIRE_VARS_DEFINITION]
    if formats:
        definitions.append(REQUIRE_FMTS_DEFINITION)
    if applied:
        lines.extend(line.strip() for line in _variable_map_lines(applied))
        definitions.append(MAP_GUARD_DEFINITION)
    sas, guard_errors = _insert_runtime_checks(sas, lines, definitions)
    errors.extend(guard_errors)
    notes = [note for binding in bound_calls.values() for note in binding.get("notes", [])]
    # Keep generated-call notes before findings and owner notes afterwards,
    # preserving the existing KM/BOR warning order.
    warnings.extend(note for note in notes if not note.startswith("Owner review: "))
    for finding in (report.get("analysis_spec") or {}).get("review_findings", []):
        if finding.get("rule") == "dor_study_inputs_require_owner_confirmation":
            warnings.append("Owner review: " + S.as_text(finding.get("message")))
    warnings.extend(note for note in notes if note.startswith("Owner review: "))
    return sas, warnings, errors


GENERATOR_FORMATS = {"TRT", "$TRTC"}


def _load_study_formats() -> dict:
    """Study WORK formats, resolved through the active/bundled path helpers."""
    import json
    path = P.work_dir() / "data" / "tlf_study_formats.json"
    if not path.is_file():
        path = P.resource_path("data", "tlf_study_formats.json")
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def _required_formats(sas: str, report: dict) -> dict[str, str]:
    """Literal JM_FMT/JM_BYVARFMT and shell count formats, by SAS type."""
    required = {}
    def add(raw: str) -> None:
        for value in S.as_text(raw).split():
            value = value.strip().rstrip(".")
            if re.fullmatch(r"\$?[A-Za-z_][A-Za-z0-9_]{0,31}", value):
                required[value.lstrip("$").upper()] = "C" if value.startswith("$") else "N"
    clean = strip_sas_comments_and_literals(sas)
    for argument in re.finditer(r"\bjm_(?:fmt|byvarfmt)\s*=\s*([^,;)]*)", clean, re.I):
        add(argument.group(1))
    for row in report.get("rows") or []:
        if S.as_text(row.get("row_summary")).lower() == "count":
            add(row.get("row_fmt", ""))
    add(report.get("tab_by_varfmt", ""))
    return required


def _formats_defined_in(sas: str) -> set[str]:
    """Typed VALUE/INVALUE definitions in executable WORK PROC FORMAT steps."""
    clean = strip_sas_comments_and_literals(sas)
    found = set()
    for proc in re.finditer(r"\bproc\s+format\b([^;]*);(.*?)(?:\brun\s*;|\bquit\s*;)", clean, re.I | re.S):
        library = re.search(r"\b(?:library|lib)\s*=\s*([A-Za-z_][A-Za-z0-9_]*)", proc.group(1), re.I)
        if library and library.group(1).upper() != "WORK":
            continue
        found.update(m.group(1).upper() for m in re.finditer(
            r"(?:^|;)\s*(?:value|invalue)\s+(\$?[A-Za-z_][A-Za-z0-9_]{0,31})\b", proc.group(2), re.I))
    return found


def _format_preflight(sas: str, report: dict) -> tuple[str, list[str], list[str]]:
    required = _required_formats(sas, report)
    defined = _formats_defined_in(sas) | GENERATOR_FORMATS
    inventory = _load_study_formats()
    complete = inventory.get("inventory_status") == "complete"
    supplied = {S.as_text(v).strip().rstrip(".").upper() for v in inventory.get("formats") or []}
    missing = sorted(("$" if kind == "C" else "") + name for name, kind in required.items()
                     if ("$" if kind == "C" else "") + name not in defined | supplied)
    if not missing:
        return sas, [], []
    program = S.as_text(report.get("tab_program_name")) or "report"
    if complete:
        return sas, [], [
            f"Generation error: {program} passes format {name}. to FMT=/BYVARFMT=, but no PROC FORMAT in the program defines it and it is not in the study format inventory (TLF_Formats.xlsx). Define it in the template next to the code that assigns the values, or add it to TLF_Formats.xlsx and data/tlf_study_formats.json."
            for name in missing]
    warnings = ["Study WORK format inventory is unknown or incomplete: " + ", ".join(missing)
                + ". Their availability will be checked after %m_tlf_pre."]
    end = _executable_statement_end(sas, "JM_TLF_PRE")
    if end is None:
        return sas, warnings, ["Generation error: required format guards need an executable %m_tlf_pre call."]
    clean = strip_sas_comments_and_literals(sas)
    # Source-variable guards run first; format guards precede any mapping step.
    while True:
        guard = re.match(r"\s*%_tlf_require_(?:vars|ds)\b[^;]*;", clean[end:], re.I)
        if not guard:
            break
        end += guard.end()
    newline = "\r\n" if "\r\n" in sas else "\n"
    sas = sas[:end] + newline + "    %_tlf_require_fmts(fmts=" + " ".join(missing) + ");" + sas[end:]
    if not re.search(r"%macro\s+_tlf_require_fmts\b", clean, re.I):
        insert_at = _executable_statement_end(sas, "JM_DEL_DT_START")
        if insert_at is None or insert_at > end:
            header_end = sas.find("*/")
            insert_at = header_end + 2 if 0 <= header_end < 6000 else 0
        definition = newline + newline + REQUIRE_FMTS_DEFINITION.replace("\n", newline) + newline
        sas = sas[:insert_at] + definition + sas[insert_at:]
    return sas, warnings, []


def bind_template(sas: str, report: dict) -> tuple[str, list[str], list[str]]:
    """Bind a template's macro parameters to the report metadata.

    Returns (sas, warnings, errors). The template text is otherwise kept as
    written; only the final macro call and demo-helper statements change.
    """
    warnings: list[str] = []
    errors: list[str] = []
    macro = macro_name(report.get("tab_program_name", ""))
    params = template_macro_parameters(sas, macro)
    names = {name.lower(): name for name, _default in params}
    bound: list[tuple[str, str]] = []

    default_rptflg = next((S.as_text(default).strip() for name, default in params
                           if name.lower() == "rptflg"), "")
    selected_rptflg = default_rptflg
    if "rptflg" in names:
        selected, category_errors = _row_category_var(report)
        errors.extend(category_errors)
        if selected:
            selected_rptflg = selected
            if selected.upper() != default_rptflg.upper():
                bound.append((names["rptflg"], selected))
    for parameter, field in (("subgrpvar", "tab_subgrp_var"),
                             ("hashbyvar1_label", "tab_subgrp_label"),
                             ("subgrpvar_fmt", "tab_subgrp_fmt")):
        value = S.as_text(report.get(field)).strip()
        if parameter in names and value:
            bound.append((names[parameter], value))

    trt = S.as_text(report.get("tab_trt")).strip()
    trtn = S.as_text(report.get("tab_trtn")).strip()
    if "trtvar" in names and trt:
        if trtn and trtn.upper() != (trt + "N").upper():
            errors.append(
                f"Generation error: the template derives the numeric treatment "
                f"variable as <Tab_Trt>N, but Tab_Trt={trt} and Tab_TrtN={trtn} "
                "do not follow that pattern.")
        else:
            bound.append((names["trtvar"], trt))
    page = S.as_text(report.get("tab_page_size")).strip()
    if "tab_page_size" in names and page:
        bound.append((names["tab_page_size"], page))
    subsets = [name for name, _default in params if name.lower().endswith("_subset")]
    pops = [S.as_text(pop).strip() for pop in report.get("tab_pop") or []]
    if pops and len(pops) == len(subsets):
        for name, pop in zip(subsets, pops):
            if not _balanced(pop):
                errors.append(f"Generation error: Tab_Pop entry for {name} has "
                              f"unbalanced parentheses: {pop}")
                continue
            bound.append((name, f"%str({pop})"))
    elif pops:
        warnings.append(
            f"Tab_Pop has {len(pops)} filter(s) but the template has "
            f"{len(subsets)} *_subset parameter(s) ({', '.join(subsets) or 'none'}); "
            "the template defaults were kept.")

    newline = "\r\n" if "\r\n" in sas else "\n"
    clean = strip_sas_comments_and_literals(sas)
    if len(clean) != len(sas):
        return sas, warnings, errors + [
            "Generation error: the template could not be parsed for binding."]

    # Statements to rewrite, applied from the end so offsets stay valid.
    edits: list[tuple[int, int, str]] = []
    # #BYVAL displays the attached SAS format. Templates without a format
    # parameter can still apply the metadata format in their TARGET DATA step.
    subgroup = S.as_text(report.get("tab_subgrp_var")).strip()
    subgroup_format = S.as_text(report.get("tab_subgrp_fmt")).strip().rstrip(".")
    if ("subgrpvar" in names and "subgrpvar_fmt" not in names
            and subgroup and subgroup_format):
        if (not VARIABLE_MAP_NAME_RE.fullmatch(subgroup)
                or not re.fullmatch(r"\$?[A-Za-z_][A-Za-z0-9_]{0,31}", subgroup_format)):
            errors.append("Generation error: invalid subgroup variable or format name.")
        else:
            targets = list(re.finditer(r"\bdata\s+target\s*;", clean, re.I))
            if not targets:
                errors.append("Generation error: expected a TARGET DATA step for the subgroup format.")
            else:
                end = targets[0].end()
                edits.append((end, end, newline + f"      format {subgroup} {subgroup_format}.;"))
    mend = [m.end() for m in re.finditer(r"(?<![A-Za-z0-9_])%mend\b[^;]*;", clean, re.I)]
    calls = [m for m in re.finditer(
        rf"(?<![A-Za-z0-9_])%{re.escape(macro)}\b\s*(\([^;]*\))?\s*;", clean, re.I)
        if mend and m.start() > mend[-1]]
    if bound and len(calls) == 1:
        lines = [f"%{macro}("]
        lines += [f"   {name}={value}{',' if i < len(bound) - 1 else ''}"
                  for i, (name, value) in enumerate(bound)]
        lines.append(");")
        edits.append((calls[0].start(), calls[0].end(), newline.join(lines)))
    elif bound:
        errors.append(
            f"Generation error: expected one %{macro} call after %mend in the "
            f"template, found {len(calls)}; parameters could not be bound.")

    helper_vars: set[str] = set()
    removed: list[str] = []
    for start, end, name in _executable_includes(sas):
        if not name or name.lower() in STUDY_INCLUDES:
            continue
        removed.append(name)
        edits.append((start, end,
                      f"*** Demo-data helper {_comment_safe(name)} removed by TLF Studio ***;"))
        stem = re.sub(r"\.sas$", "", name, flags=re.I)
        for call in re.finditer(rf"(?<![A-Za-z0-9_])%{re.escape(stem)}\b[^;]*;", clean, re.I):
            edits.append((call.start(), call.end(), ""))
        helper_vars.update(_assigned_variables(_template_text(name)))
    for start, end, text in sorted(edits, reverse=True):
        sas = sas[:start] + text + sas[end:]

    declared = _declared_requirements(sas)
    # ECG category requirements belong to ADEG, even if ADSL carries a
    # same-named column. RPTFLG is a parameter naming a variable, not a derivation.
    if selected_rptflg.upper() != default_rptflg.upper():
        declared = (declared - {default_rptflg.upper()}) | {selected_rptflg.upper()}
    ecg_source = ("ADEG" if "ADEG" in {S.as_text(d).upper()
                  for d in report.get("tab_datasets") or []}
                  and VARIABLE_MAP_NAME_RE.fullmatch(selected_rptflg)
                  and selected_rptflg.upper() in declared else "")

    var_map, map_errors = _variable_map(report)
    errors.extend(map_errors)
    if removed or declared or var_map:
        pre_assignments = _pre_dataset_assignments(
            _template_text(PRE_PROGRAM),
            _bound_pre_datasets(sas))
        assigned_by_pre = set().union(*pre_assignments.values()) if pre_assignments else set()
        provided = set(assigned_by_pre)
        # Complete owner inventories describe the source ADaM, not WORK.
        datasets = {S.as_text(name).upper() for name in report.get("tab_datasets") or []}
        complete_datasets = set()
        inventories = {}
        for item in (report.get("analysis_spec") or {}).get("inputs", []):
            inventory = item.get("source_inventory") or {}
            dataset = S.as_text(item.get("dataset")).upper()
            if (dataset in datasets and inventory.get("library") == "ADAM"
                    and inventory.get("inventory_status") == "complete"):
                complete_datasets.add(dataset)
                inventories[dataset] = {S.as_text(name).upper()
                                        for name in inventory.get("variables") or []}
                provided.update(inventories[dataset])
        used = {name.upper() for name in sas_variables(
            strip_sas_comments_and_literals(sas))}
        for pop in pops:
            used.update(name.upper() for name in sas_variables(pop))
        # Study variable map: a mapped variable is created right after
        # %m_tlf_pre, so the inventory check and the runtime guard look at
        # the variables its expression reads instead.
        applied: list[dict] = []
        created: set[str] = set()
        map_sources: dict[str, str] = {}
        for entry in var_map:
            target, where = entry["variable"], entry["dataset"] + "." + entry["variable"]
            if entry["dataset"] not in complete_datasets:
                errors.append(
                    f"Generation error: variable_map entry for {where} cannot be used: "
                    f"{entry['dataset']} has no complete source inventory, so TLF Studio "
                    f"cannot confirm that {target} is absent from the study ADaM.")
                continue
            if target in (inventories.get(entry["dataset"], set())
                          | pre_assignments.get(entry["dataset"], set())):
                warnings.append(
                    f"Variable map for {where} was not applied: {target} is already in "
                    "the study ADaM inventory or derived in %m_tlf_pre.")
                continue
            applied.append(entry)
            for source in sorted(entry["sources"] - created):
                map_sources.setdefault(source, where)
            created.add(target)
            warnings.append(
                f"Variable map: {where} is derived as {entry['expression']} right "
                f"after %m_tlf_pre because the study {entry['dataset']} does not carry "
                f"{target}. Confirm this mapping before the output is used.")
        base_required = ((helper_vars & used) | declared) - {"TRTN", "TRT"}
        required = sorted((base_required - created) | set(map_sources))
        needed_set = set(required) - provided
        if ecg_source:
            # Neither an ADSL inventory nor a variable mention can provide
            # an ADEG requirement. Unknown ADEG inventories still only warn.
            for var in set(required) & declared:
                if var not in pre_assignments.get(ecg_source, set()):
                    if var in inventories.get(ecg_source, set()):
                        needed_set.discard(var)
                    else:
                        needed_set.add(var)
        needed = sorted(needed_set)
        error_needed = [var for var in needed if
                        (ecg_source in complete_datasets if ecg_source and var in declared
                         else bool(complete_datasets))]
        warning_needed = set(needed) - set(error_needed)
        helper_names = ", ".join(sorted(set(removed)))
        helper_needed = [var for var in needed
                         if var in warning_needed and var not in declared and var not in map_sources]
        declared_needed = [var for var in needed if var in warning_needed and var in declared]
        if error_needed:
            for var in error_needed:
                inventory_names = (ecg_source if ecg_source and var in declared
                                   else " / ".join(sorted(complete_datasets)))
                if var in declared:
                    errors.append(
                        f"Generation error: {var} is read by the template "
                        f"({S.as_text(report.get('tab_program_name')).strip()}) but is "
                        f"not in the {inventory_names} inventory and is not derived "
                        "in %m_tlf_pre. Add it to the study ADaM and refresh the "
                        "data dictionary, or derive it in m_tlf_pre.sas.")
                elif var in map_sources:
                    errors.append(
                        f"Generation error: {var} is read by the variable map for "
                        f"{map_sources[var]} but is not in the {inventory_names} "
                        "inventory and is not derived in %m_tlf_pre. Correct the "
                        "variable_map expression in the report's analysis spec.")
                else:
                    errors.append(
                        f"Generation error: {var} is created by the removed demo helper "
                        f"({helper_names}) but is not in the "
                        f"{inventory_names} inventory and is not "
                        "derived in %m_tlf_pre. Derive it in m_tlf_pre.sas or change the template.")
        if warning_needed:
            if helper_needed:
                warnings.append(
                    "The template's demo-data helper (" + helper_names +
                    ") was removed. It used to create these variables, which the "
                    "program still uses: " + ", ".join(helper_needed) + ". Each one must "
                    "exist in the study ADaM or be derived in %m_tlf_pre.")
            if declared_needed:
                warnings.append(
                    "The template reads these source variables, which could not be "
                    "checked because no complete variable inventory is available: "
                    + ", ".join(declared_needed) + ". Each one must exist in the "
                    "study ADaM or be derived in %m_tlf_pre.")
        if ecg_source and selected_rptflg.upper() in needed:
            warnings.append(
                f"{selected_rptflg.upper()} is the "
                f"{'default' if selected_rptflg.upper() == default_rptflg.upper() else 'selected'} "
                "RPTFLG for this table and "
                f"must be supplied on {ecg_source} by the study ADaM or %m_tlf_pre. "
                "Confirm the study category variable or owner-approved derivation; "
                "the template default does not create it.")
        if required or applied:
            end = _executable_statement_end(sas, "jm_tlf_pre")
            if end is None:
                if required:
                    warnings.append("Runtime variable guard was not inserted: the template "
                                    "has no executable %m_tlf_pre call.")
                if applied:
                    errors.append("Generation error: the variable map could not be applied "
                                  "because the template has no executable %m_tlf_pre call.")
            else:
                inserted: list[str] = []
                definitions: list[str] = []
                if required:
                    ds = " ".join(S.as_text(d).upper() for d in report.get("tab_datasets") or [])
                    runtime_vars = [v.lower() for v in required]
                    context = ""
                    if ecg_source:
                        runtime_vars = ["&rptflg." if v == selected_rptflg.lower() else v
                                        for v in runtime_vars]
                        context = (f",source_ds={ecg_source},rptflg=&rptflg.,"
                                   f"rptflg_default={default_rptflg.lower()}")
                    inserted.append(
                        f"    %_tlf_require_vars(ds={ds},vars={' '.join(runtime_vars)}{context});")
                    definitions.append(REQUIRE_VARS_DEFINITION)
                if applied:
                    # The map step follows the guard, which checks its sources.
                    inserted.extend(_variable_map_lines(applied))
                    definitions.append(MAP_GUARD_DEFINITION)
                sas = sas[:end] + "".join(newline + line for line in inserted) + sas[end:]
                # Keep the definitions in open code after the WORK/macro cleanup.
                insert_at = _executable_statement_end(sas, "JM_DEL_DT_START")
                if insert_at is None or insert_at > end:
                    header_end = sas.find("*/")
                    insert_at = header_end + 2 if 0 <= header_end < 6000 else 0
                definition = "".join(newline + newline + text.replace("\n", newline)
                                     for text in definitions) + newline
                sas = sas[:insert_at] + definition + sas[insert_at:]
    sas, format_warnings, format_errors = _format_preflight(sas, report)
    return sas, warnings + format_warnings, errors + format_errors


def strip_sas_comments_and_literals(sas: str, keep_literals: bool = False) -> str:
    """Mask comments and, by default, quoted text without shifting offsets."""
    text = str(sas or "")
    out: list[str] = []
    index = 0
    length = len(text)
    at_statement_start = True

    def keep_space(char: str) -> None:
        out.append("\n" if char in "\r\n" else " ")

    while index < length:
        char = text[index]
        nxt = text[index + 1] if index + 1 < length else ""

        if char.isspace():
            out.append(char)
            index += 1
            continue

        if char == "/" and nxt == "*":
            keep_space(char)
            keep_space(nxt)
            index += 2
            while index < length:
                char = text[index]
                nxt = text[index + 1] if index + 1 < length else ""
                keep_space(char)
                index += 1
                if char == "*" and nxt == "/":
                    keep_space(nxt)
                    index += 1
                    break
            continue

        if char == "%" and nxt == "*" and at_statement_start:
            keep_space(char)
            keep_space(nxt)
            index += 2
            while index < length:
                char = text[index]
                keep_space(char)
                index += 1
                if char == ";":
                    at_statement_start = True
                    break
            continue

        if char == "*" and at_statement_start:
            keep_space(char)
            index += 1
            while index < length:
                char = text[index]
                keep_space(char)
                index += 1
                if char == ";":
                    at_statement_start = True
                    break
            continue

        if char in ("'", '"'):
            quote = char
            emit = out.append if keep_literals else keep_space
            emit(char)
            index += 1
            while index < length:
                char = text[index]
                nxt = text[index + 1] if index + 1 < length else ""
                emit(char)
                index += 1
                if char == quote:
                    if nxt == quote:
                        emit(nxt)
                        index += 1
                        continue
                    break
            at_statement_start = False
            continue

        out.append(char)
        at_statement_start = char == ";"
        index += 1

    return "".join(out)


def executable_macro_call_count(sas: str, macro: str) -> int:
    """Count macro calls after removing SAS comments and quoted text."""
    clean = strip_sas_comments_and_literals(sas)
    name = re.escape(macro.lstrip("%"))
    pattern = re.compile(rf"(?<![A-Za-z0-9_])%{name}\s*\(", re.I)
    return len(pattern.findall(clean))


def jm_tf_validation_errors(sas: str, expected: int | None = None) -> list[str]:
    count = executable_macro_call_count(sas, "JM_TF")
    if expected is not None and count != expected:
        return [
            "Generation validation failed: "
            f"Expected {expected} executable M_TF call"
            f"{'' if expected == 1 else 's'} for this report, "
            f"but detected {count}."
        ]
    if count > 1:
        return [
            "Generation validation failed: "
            "Multiple executable M_TF calls were detected. "
            "Expected one M_TF call for this report."
        ]
    return []


def header_override_findings(sas: str) -> list[str]:
    """Report TITLE/FOOTNOTE statements that would erase macro-owned lines.

    After %JM_TF has run, every literal TITLEn is unsafe: the macro owns
    TITLE1 through &lasttitlenum., and SAS silently drops every title below
    the one you redefine. FOOTNOTE1 is also reserved for the program/date line
    and border rule.

    Statements written as %eval(&lasttitlenum.+n) are computed at run time and
    cannot be judged here, so they are left alone. Only literal numbers are
    checked, and only after the macro call -- before it there is no header to
    damage.
    """
    clean = strip_sas_comments_and_literals(sas)
    call = re.search(r"(?<![A-Za-z0-9_])%JM_TF\s*\(", clean, re.I)
    if not call:
        return []

    findings: list[str] = []
    pattern = re.compile(r"(?<![A-Za-z0-9_])(TITLE|FOOTNOTE)(\d+)\b", re.I)
    for match in pattern.finditer(clean, call.end()):
        keyword = match.group(1).upper()
        number = int(match.group(2))
        if keyword == "TITLE":
            findings.append(
                f"TITLE{number} is written after %M_TF. The macro owns "
                "TITLE1 through &lasttitlenum. -- the header block, the "
                "TOC report title carrying the table number, and the "
                "population line. A literal TITLE statement here replaces "
                "one of those lines and clears every line below it. Let "
                "%M_TF set the titles, or number an extra line "
                "%eval(&lasttitlenum.+1)."
            )
            continue
        limit = JM_TF_HEADER_FOOTNOTES
        if number <= limit:
            span = (f"{keyword}1" if limit == 1
                    else f"{keyword}1-{keyword}{limit}")
            findings.append(
                f"{keyword}{number} is written after %M_TF, inside the "
                f"{span} range the standard report header uses. SAS clears "
                "every line below the one you redefine, so this erases the "
                f"header block. Number it {limit + 1} or higher."
            )
    return findings


def _field_key(value: str) -> str:
    return re.sub(r"[^a-z0-9]", "", str(value or "").lower())


def _header_slice(lines: list[str]) -> tuple[int, int] | None:
    start = None
    for index, line in enumerate(lines[:40]):
        if "/*" in line:
            start = index
            break
        if line.strip() and not line.lstrip().startswith("*"):
            break
    if start is None:
        return None

    for index in range(start, min(len(lines), start + 120)):
        if "*/" in lines[index]:
            return start, index + 1
    return start, min(len(lines), start + 80)


HEADER_FIELD_RE = re.compile(
    r"^\s*\*\s*([A-Za-z0-9 /_-]+):\s*(.*?)(\r?\n?)$"
)
HEADER_COMMENT_RE = re.compile(r"^\s*\*\s?(.*?)(\r?\n?)$")
SAS_NAME_RE = re.compile(r"\b[A-Za-z_][A-Za-z0-9_]{0,31}\b")
DATA_STEP_RE = re.compile(r"^\s*data\s+([A-Za-z_][A-Za-z0-9_.]*)\b", re.I)
ASSIGN_RE = re.compile(
    r"^\s*([A-Za-z_][A-Za-z0-9_]{0,31})\s*=\s*(.+?)\s*;\s*$",
    re.S,
)
SAS_KEYWORDS = {
    "a", "and", "as", "b", "best", "by", "calculated", "case", "data", "do",
    "else", "end", "eq", "from", "ge", "group", "gt", "if", "in", "is",
    "join", "le", "left", "length", "lib", "lowcase", "lt", "max", "memtype",
    "merge", "ne", "not", "noprint", "null", "on", "or", "order", "output",
    "proc", "put", "quit", "run", "select", "set", "strip", "table", "then",
    "to", "upcase", "where",
}


def read_template_header(program_name: str) -> dict[str, str]:
    """Read useful fields from the matching template's opening header."""
    path = TEMPLATE_DIR / file_name(program_name or "")
    result = {
        "description": "",
        "date_created": "",
        "program_name": "",
        "datasets_used": "",
    }
    if not path.is_file():
        return result

    text = T.read_sas_source(path)
    lines = text.splitlines(keepends=True)
    header = _header_slice(lines)
    if header is None:
        return result

    start, end = header
    index = start
    while index < end:
        match = HEADER_FIELD_RE.match(lines[index])
        if not match:
            index += 1
            continue

        key = _field_key(match.group(1))
        value = match.group(2).strip()
        if key == "description":
            parts = [value] if value else []
            next_index = index + 1
            while next_index < end:
                if "*/" in lines[next_index]:
                    break
                if HEADER_FIELD_RE.match(lines[next_index]):
                    break
                comment = HEADER_COMMENT_RE.match(lines[next_index])
                if not comment:
                    break
                continuation = comment.group(1).strip()
                if not continuation or set(continuation) <= {"*"}:
                    break
                parts.append(continuation)
                next_index += 1
            result["description"] = " ".join(parts).strip()
        elif key == "datecreated":
            result["date_created"] = value
        elif key == "programname":
            result["program_name"] = value
        elif key in ("datasetsused", "datasets"):
            result["datasets_used"] = value
        index += 1

    return result


def _strip_sas_literals(text: str) -> str:
    """Remove quoted strings and macro references before identifier scanning."""
    text = re.sub(r"'(?:''|[^'])*'", " ", text)
    text = re.sub(r'"(?:""|[^"])*"', " ", text)
    text = re.sub(r"&[A-Za-z_][A-Za-z0-9_]*\.?", " ", text)
    text = re.sub(r"%[A-Za-z_][A-Za-z0-9_]*", " ", text)
    return text


def sas_variables(text: str) -> set[str]:
    """Best-effort SAS variable references in an expression or variable list."""
    if isinstance(text, list):
        text = " ".join(str(part) for part in text)
    else:
        text = "" if text is None else str(text)
    found = set()
    for token in SAS_NAME_RE.findall(_strip_sas_literals(text)):
        low = token.lower()
        if low not in SAS_KEYWORDS:
            found.add(low)
    return found


def sas_varlist(text: str) -> list[str]:
    """Ordered SAS variable names from a BY-style variable list."""
    if isinstance(text, list):
        text = " ".join(str(part) for part in text)
    else:
        text = "" if text is None else str(text)
    out: list[str] = []
    seen: set[str] = set()
    for token in SAS_NAME_RE.findall(_strip_sas_literals(text)):
        low = token.lower()
        if low in SAS_KEYWORDS or low in seen:
            continue
        seen.add(low)
        out.append(low)
    return out


def _normalize_statement(statement: str) -> str:
    return re.sub(r"\s+", " ", statement.strip())


def template_derivations(program_name: str) -> dict[str, list[dict[str, str]]]:
    """Capture simple ``var=expression;`` assignments from template DATA steps."""
    path = TEMPLATE_DIR / file_name(program_name or "")
    if not path.is_file():
        return {}

    result: dict[str, list[dict[str, str]]] = {}
    current_dataset = ""
    in_data_step = False
    before_output = True
    buffer = ""
    line_number = 0

    for line_number, line in enumerate(
            T.read_sas_source(path).splitlines(),
            start=1):
        if not in_data_step:
            match = DATA_STEP_RE.match(line)
            if not match:
                continue
            current_dataset = match.group(1).split(".")[-1].lower()
            in_data_step = True
            before_output = True
            buffer = line[line.lower().find(match.group(1).lower()) +
                          len(match.group(1)):]
        else:
            buffer += " " + line

        while ";" in buffer:
            raw, buffer = buffer.split(";", 1)
            statement = _normalize_statement(raw + ";")
            low = statement.lower()
            if low == "run;":
                in_data_step = False
                current_dataset = ""
                buffer = ""
                break
            if low.startswith("output"):
                before_output = False
                continue
            match = ASSIGN_RE.match(statement)
            if not match:
                continue
            variable = match.group(1).lower()
            if variable in SAS_KEYWORDS:
                continue
            result.setdefault(current_dataset, []).append({
                "dataset": current_dataset,
                "variable": variable,
                "expression": match.group(2).strip(),
                "statement": f"{variable}={match.group(2).strip()};",
                "line": line_number,
                "before_output": before_output,
            })
    return result


def _title_order(title: dict, fallback: int) -> tuple[int, int]:
    raw = S.as_text(title.get("order", ""))
    try:
        return int(float(raw)), fallback
    except (TypeError, ValueError):
        return fallback + 1, fallback


def ordered_title_text(report: dict) -> list[str]:
    titles = report.get("titles") or []
    ordered = sorted(enumerate(titles),
                     key=lambda item: _title_order(item[1], item[0]))
    return S.unique_lines([
        S.as_text(title.get("title_text", "")).strip()
        for _, title in ordered
        if S.as_text(title.get("title_text", "")).strip()
    ])


def shell_template_label(report: dict) -> str:
    parts = []
    number = S.normalize_tlf_number(report.get("tab_number", ""))
    if number:
        parts.append(number)
    parts.extend(ordered_title_text(report))
    if parts:
        return " ".join(parts)

    program = S.as_text(report.get("tab_program_name", "")).strip()
    return program or "(generic)"


def normalize_generated_header(sas: str, today: date | None = None,
                               protocol_number: str = "") -> str:
    """Standardise generator/date fields in the opening SAS header only."""
    lines = sas.splitlines(keepends=True)
    header = _header_slice(lines)
    if header is None:
        return sas

    stamp = generated_date(today)
    author_re = re.compile(
        r"^(\s*\*\s*(?:PROGRAMMER|GENERATED BY):)([ \t]*)(.*?)(\r?\n?)$",
        re.IGNORECASE,
    )
    date_re = re.compile(
        r"^(\s*\*\s*DATE CREATED:)([ \t]*)(.*?)(\r?\n?)$",
        re.IGNORECASE,
    )
    protocol_re = re.compile(
        r"^(\s*\*\s*(?:PROTOCOL(?:\s+NO\.?)?|STUDY(?:\s+(?:NO\.?|NUMBER))?)\s*:)"
        r"([ \t]*)(.*?)(\r?\n?)$",
        re.IGNORECASE,
    )

    start, end = header
    for index in range(start, end):
        line = lines[index]
        if protocol_number:
            match = protocol_re.match(line)
            if match:
                sep = match.group(2) or " "
                lines[index] = (
                    f"{match.group(1)}{sep}{protocol_number}{match.group(4)}"
                )
                continue
        match = author_re.match(line)
        if match:
            sep = match.group(2) or " "
            lines[index] = f"{match.group(1)}{sep}{GENERATOR_LABEL}{match.group(4)}"
            continue
        match = date_re.match(line)
        if match:
            sep = match.group(2) or " "
            lines[index] = f"{match.group(1)}{sep}{stamp}{match.group(4)}"

    return "".join(lines)


def banner(text: str, indent: str = "   ") -> list:
    """A boxed step comment in the house style of the template programs."""
    rule = "*" + "-" * 65 + ";"
    return [f"{indent}{rule}", f"{indent}*  {text}", f"{indent}{rule}"]


# ---------------------------------------------------------------------------
# Generator
# ---------------------------------------------------------------------------

def _statsf_rank_lines(indent: str) -> list[str]:
    """Rank summary statistics exactly as %JM_PGBRK does ($STATSF).

    JM_PGBRK later sets JM_AVAL_NAMEN=INPUT(PUT(_NAME_,$STATSF.),BEST.).
    Any first./last. logic that runs before JM_PGBRK (for example the
    blank line after each visit) must see the same order, otherwise the
    '^n' lands on a row that is no longer printed last.
    """
    return [
        indent + "*** Rank statistics as M_PGBRK does ($STATSF), so last. ***;",
        indent + "*** below is the row that is printed last ***;",
        indent + "jm_aval_namen=input(put(upcase(_name_),$statsf.),?? best.);",
        indent + "if jm_aval_namen=. then jm_aval_namen=1000+_n_;",
    ]


def _range_precedes_q1q3(trans_vars: str) -> bool:
    """True only when RANGEC sits directly before Q1C_Q3C."""
    names = trans_vars.upper().split()
    try:
        return names.index("Q1C_Q3C") == names.index("RANGEC") + 1
    except ValueError:
        return False


class SasGenerator:
    """Builds one SAS program from one normalised report."""

    def __init__(self, report: dict, include_timestamp: bool = False,
                 today: date | None = None, protocol_number: str = "",
                 profile: dict | None = None):
        self.raw = report
        self.profile = profile if profile is not None else GP.load_profile(P.work_dir() / "data")
        self.r = V.normalize_report(report)
        self.r = T.sas_inline_report(self.r, _FOLD_SKIP)
        self.semantic_report = A.normalize_report(report, harvest_templates=False)
        self.analysis_spec = self.semantic_report["analysis_spec"]
        self.include_timestamp = include_timestamp
        self.today = today
        self.protocol_number = S.as_text(protocol_number).strip()
        self.warnings: list[str] = []
        self.lines: list[str] = []

        self.template = self.r["tab_shell_template"]
        self.spec = S.SHELL_TEMPLATES.get(self.template, S.SHELL_TEMPLATES[""])
        self.generator_kind = self.spec.get("generator", "generic")
        # Layout-only switch for the original AE_SOC_PT_MAX shell shape.
        # Per-subject maximum flag generation is driven by _max_flag_plan().
        self.is_ae_max = self.template.startswith("AE_SOC_PT_MAX")
        self._max_flag_plan_cache: list[str] | None = None

        self.rows = self.r["rows"]
        self.count_rows = [x for x in self.rows
                           if x["row_summary"] == "count" and x["row_var"]]
        self.summ_rows = [x for x in self.rows
                          if x["row_summary"] == "summ" and x["row_var"]]
        self.has_count = bool(self.count_rows)
        self.has_summ = bool(self.summ_rows)
        if self.generator_kind == "generic" and not self.template:
            inferred, _ = V.inferred_template(self.r)
            if inferred:
                self.generator_kind = S.SHELL_TEMPLATES[inferred]["generator"]
                if inferred.startswith("AE_SOC_PT_MAX"):
                    self.is_ae_max = True
        self._pending_warnings: list[str] = []
        total_literal = str(self.profile["treatment"]["total_value"])
        for step in self.analysis_spec.get("preprocessing") or []:
            if step.get("operation") != "custom":
                continue
            code = step.get("sas_code") or ""
            code = "\n".join(code) if isinstance(code, list) else str(code)
            if re.search(r"\btrtn\s*=\s*" + re.escape(total_literal) + r"\b",
                         code, re.I):
                self._pending_warnings.append(
                    "custom_code_total_literal: custom SAS references the "
                    f"total treatment value {total_literal} literally; "
                    "use a visible metadata value when editing it.")
        self.subgrp_var = ""
        self.subgrp_var, self.subgrp_fmt, self.subgrp_label = self._subgroup()
        self.desc_columns = self._desc_stats_as_columns()
        if (self.generator_kind == "desc_param_visit"
                and self._baseline_avisitn() is None):
            self._pending_warnings.append(
                "No baseline visit defined; baseline rows are not separated.")
        if self.desc_columns:
            for row in self.summ_rows:
                if not S.as_text(row.get("row_col_label")).strip():
                    self._pending_warnings.append(
                        f"Row_Col_Label inferred for summary block "
                        f"{100 + row['block_num']}; set it explicitly.")
        self.max_count_block = (100 + self.count_rows[-1]["block_num"]
                                if self.count_rows else None)
        self.grpvar_used = self._uses_generated_grpvar()
        self.event_counts = (self.r["tab_event_count_yn"] == "Y"
                             and self.has_count)
        self.errors: list[str] = []
        self.derived_to_emit: dict[str, list[dict]] = {}
        self.unverified_variables: dict[str, set[str]] = {}
        self.event_count_var = self._event_count_variable()
        self.event_feeder_rows = self._event_feeder_rows()
        if self.event_feeder_rows:
            for feeder in self.event_feeder_rows:
                reason = ("feeds the [E] event counts"
                          if self.event_counts else "is unused")
                self._pending_warnings.append(
                    f"Row block {feeder.get('row_block') or (100 + feeder['block_num'])} "
                    f"(Row_Count_Var={feeder.get('row_count_var')}) is not "
                    f"printed: it {reason} "
                    f"(Tab_Event_Count_YN={self.r['tab_event_count_yn'] or 'N'}).")
            feeders = {id(x) for x in self.event_feeder_rows}
            self.rows = [x for x in self.rows if id(x) not in feeders]
            self.count_rows = [x for x in self.count_rows
                               if id(x) not in feeders]
            self.max_count_block = 100 + self.count_rows[-1]["block_num"]
        self.term_vars = self._dictionary_term_vars()
        if self.generator_kind == "generic":
            for row in self.count_rows:
                var = S.as_text(row.get("row_var")).strip()
                by = S.as_text(row.get("row_byvar")).split()
                if (not is_dictionary_term_var(var) and by
                        and DICTIONARY_TERM_RE.match(by[-1])):
                    self._pending_warnings.append(
                        f"Row block {row.get('row_block') or (100 + row['block_num'])} "
                        f"counts a flag (Row_Var={var.upper()}) grouped by "
                        f"{by[-1].upper()}, so the first column prints Row_Text. "
                        "Set Row_Var to the term (see t_aesi_smq_pt_001).")

        # Warn for an explicit TEXT override of a value-list row. Broader
        # category/flag rules would flag intentional subject and category labels.
        if self.generator_kind == "generic":
            for row in self.count_rows:
                var = S.as_text(row.get("row_var")).strip()
                if (self._value_label(row)[0] == "TEXT"
                        and row.get("row_label_line") != "Y"
                        and S.as_text(row.get("row_text")).strip()
                        and not S.as_text(row.get("row_byvar")).strip()
                        and var.lower() not in self.term_vars
                        and not re.search(r"(?:fl|fln)$", var, re.I)
                        and not V._pinned_to_one_value(var, S.as_text(row.get("row_where")))
                        and self._lists_nonblank_values(row)):
                    self._pending_warnings.append(
                        f"Row {row['block_num']}: Row_Text {row.get('row_text')!r} "
                        f"will replace the values of {var.upper()}. "
                        "Set Row_Value_Label=VALUE to print the values.")

        for row in self.count_rows:
            value_label, inferred = self._value_label(row)
            if value_label == "VALUE" and inferred:
                self._pending_warnings.append(
                    f"Row_Value_Label inferred as VALUE for "
                    f"{S.as_text(row.get('row_var')).upper()} "
                    f"(block {100 + row['block_num']}); set it explicitly.")
        # SOC/PT hierarchy: (group row, term row) from the metadata. The
        # SOC -> term ordering step needs GRP_ORD to survive the transpose,
        # which it does only when the generated GRPVAR is in use.
        self.soc_pt_pair = self._soc_pt_hierarchy()
        self.soc_pt_order = bool(self.soc_pt_pair and self.grpvar_used
                                 and self.has_count)

    # -- helpers ---------------------------------------------------------

    def w(self, *lines) -> None:
        for line in lines:
            self.lines.append(normalize_generated_comment_line(line))

    def blank(self) -> None:
        self.lines.append("")

    def _emit_spec_statement(self, statement: str, item: dict,
                             indent: str = "      ") -> None:
        provenance = item.get("provenance") or {}
        source = S.as_text(provenance.get("source_program") or
                           self.r.get("tab_program_name"))
        line = provenance.get("source_line")
        if line is None and provenance.get("source_lines"):
            line = provenance["source_lines"][0]
        tag = f"analysis_spec: {source}" + (f" L{line}" if line else "")
        body = indent + statement.strip()
        comment = f"/* {tag} */"
        if len(body) + 3 + len(comment) <= 100:
            self.w(body + "   " + comment)
        else:
            self.w(indent + comment)
            self.w(body)

    def macro(self) -> str:
        return macro_name(self.r["tab_program_name"])

    def _derivations_for(self, dataset: str) -> list[dict[str, str]]:
        return self.derived_to_emit.get((dataset or "").lower(), [])

    TEMPLATE_PARAMETER_BINDINGS = {
        "baseline_avisitn": ("tab_baseline_visitn", "_baseline_avisitn"),
    }

    def _bound_custom_code(self, step: dict) -> str:
        code = step.get("sas_code") or ""
        code = '\n'.join(code) if isinstance(code, list) else str(code)
        clean = strip_sas_comments_and_literals(code)
        replacements = []
        for match in re.finditer(r'&([A-Za-z_][A-Za-z0-9_]*)\.?', clean):
            parameter = match.group(1).lower()
            binding = self.TEMPLATE_PARAMETER_BINDINGS.get(parameter)
            if binding is None:
                raise GenerationError(f"Generation error: custom SAS has unbound template parameter &{parameter}; no report field binding is defined.")
            field, method = binding
            excel = next(f['excel'] for f in S.TAB_FIELDS if f['key'] == field)
            if not S.as_text(self.r.get(field)).strip():
                raise GenerationError(f"Generation error: &{parameter} requires {excel}; fill that report field before generating custom SAS.")
            value = getattr(self, method)()
            if value is None or not str(value).strip():
                raise GenerationError(f"Generation error: &{parameter} requires {excel}.")
            replacements.append((match.start(), match.end(), str(value)))
        for start, end, value in reversed(replacements):
            code = code[:start] + value + code[end:]
        return code

    def _validate_custom_preprocessing(self) -> list[str]:
        emitted = {d.lower() for d in self.r.get('tab_datasets') or []} | {'target'}
        for dataset in emitted:
            code = '\n'.join(self._bound_custom_code(s) for s in
                self.analysis_spec.get('preprocessing') or []
                if s.get('operation') == 'custom' and S.as_text(s.get('dataset')).lower() == dataset)
            clean = strip_sas_comments_and_literals(code)
            depth = 0
            for token in re.finditer(r'\b(?:do|select)\b(?=\s|[;(])|\bend\s*;', clean, re.I):
                depth += -1 if token.group().lower().startswith('end') else 1
                if depth < 0:
                    raise GenerationError(f"Generation error: custom SAS for DATA {dataset.upper()} has an unmatched END. Run: python tlf_studio.py (or TLFStudio.exe) refresh-spec --custom-blocks --report {self.r['tab_program_name']}.")
            if depth:
                raise GenerationError(f"Generation error: custom SAS for DATA {dataset.upper()} has unbalanced DO/SELECT and END statements. Run: python tlf_studio.py (or TLFStudio.exe) refresh-spec --custom-blocks --report {self.r['tab_program_name']}.")
            if re.search(r'\bthen\s+do\s*;\s*end\s*;', clean, re.I):
                raise GenerationError(f"Generation error: custom SAS for DATA {dataset.upper()} contains an empty THEN DO block. Run: python tlf_studio.py (or TLFStudio.exe) refresh-spec --custom-blocks --report {self.r['tab_program_name']}.")
        return []

    def _emit_custom_step(self, step: dict) -> None:
        code = self._bound_custom_code(step)
        lines = [line.strip() for line in code.splitlines() if line.strip()]
        if len(lines) <= 1:
            for line in lines:
                self._emit_spec_statement(line, step)
            return
        provenance = step.get('provenance') or {}
        source = S.as_text(provenance.get('source_program') or self.r['tab_program_name'])
        bounds = provenance.get('source_lines')
        tag = f"analysis_spec: {source}" + (f" L{bounds[0]}-L{bounds[1]}" if bounds else '')
        depth = 0
        for index, line in enumerate(lines):
            clean = strip_sas_comments_and_literals(line)
            if re.match(r'^end\s*;', clean, re.I):
                depth -= 1
            indent = '      ' + '   ' * max(0, depth)
            self.w(indent + line + (f"   /* {_comment_safe(tag)} */" if index == 0 else ''))
            depth += len(re.findall(r'\b(?:do|select)\b(?=\s|[;(])', clean, re.I))

    def _analysis_byvars(self, row: dict) -> str:
        return ' '.join(self._ordered_byvars([row]))

    def _desc_alias_collision_errors(self) -> list[str]:
        if not (self.desc_columns and self.subgrp_var):
            return []
        values = set(self._desc_treatment_values())
        for value in sorted(values):
            for group in range(1, len(self.summ_rows)):
                key = int(re.sub(r'[^0-9]', '', f'{value + group / 10:.1f}'))
                if key in values:
                    return [f"Generation error: JM_AVAL_REPORT alias {key} for treatment {value} with column-group offset {group / 10:.1f} collides with a real treatment value; change the treatment coding or column layout."]
        return []

    def _preprocessing_for(self, dataset: str) -> list[dict]:
        dataset = (dataset or "").lower()
        steps = []
        for item in self._derivations_for(dataset):
            step = dict(item)
            step["_kind"] = "derive"
            steps.append(step)
        for item in self.analysis_spec.get("preprocessing") or []:
            if item.get("operation") != "custom":
                continue
            if S.as_text(item.get("dataset")).lower() != dataset:
                continue
            step = dict(item)
            step["_kind"] = "custom"
            steps.append(step)
        return sorted(steps, key=lambda item: item.get("sequence") or 0)

    def _all_template_derivations(self) -> list[dict]:
        derivations: list[dict[str, str]] = []
        for item in self.analysis_spec.get("derived_variables") or []:
            if not item.get("variable"):
                continue
            if not (item.get("operation") or
                    any(item.get(key) is not None for key in (
                        "sas_statement", "statement", "original_expression",
                        "expression", "source", "value", "value_missing"))):
                continue
            derivation = dict(item)
            derivation.update({
                "dataset": (item.get("dataset") or "target").lower(),
                "variable": item.get("variable", "").lower(),
                "expression": item.get("original_expression")
                or item.get("expression")
                or item.get("source")
                or item.get("value")
                or "",
                "statement": self._sas_statement_for_derivation(item),
                "line": item.get("sequence") or 0,
                "before_output": True,
                "operation": item.get("operation", "derive"),
            })
            derivations.append(derivation)
        return derivations

    def _template_derivation_for(self, variable: str) -> dict[str, str] | None:
        needle = (variable or "").lower()
        for derivation in self._all_template_derivations():
            if derivation["variable"] == needle:
                return derivation
        return None

    def _event_count_variable(self) -> str:
        for derivation in self._all_template_derivations():
            if derivation["variable"] in {"trt", "trtn"}:
                continue
            if derivation["expression"].strip().lower() == "_n_":
                return derivation["variable"]
        return "evntcnt"

    def _event_feeder_rows(self) -> list[dict]:
        """Legacy event-count rows (evnt_tot / event_pt style).

        In the Excel-era templates, rows that count the per-record event
        variable only fed the [E] figure beside the subject counts. The
        generator already builds that figure with a shadow JM_AVAL_COUNT
        call, so in a generic shell these rows would otherwise print as
        stray rows at the bottom of the table.
        """
        if self.generator_kind == "soc_pt":
            return self._soc_pt_event_feeder_rows()
        if self.generator_kind != "generic" or not self.event_counts:
            return []
        feeders = [
            x for x in self.count_rows
            if (x.get("row_count_var") or "").lower() == self.event_count_var
            and x.get("row_label_line") != "Y"
            and not S.as_text(x.get("row_byvar")).strip()
        ]
        shown = [x for x in self.count_rows if x not in feeders]
        if not shown or not any(self._needs_event_count_shadow(x)
                                for x in shown):
            return []
        return feeders

    def _soc_pt_event_feeder_rows(self) -> list[dict]:
        """Event-count rows of a SOC/PT shell (t_ae_soc_pt_001 style).

        The AE SOC/PT templates count every level twice: by subject (blocks
        101-103) and by event (201-203, JM_CNTVAR=evnt). The event blocks never
        print as rows of their own -- with Tab_Event_Count_YN=Y they become the
        [E] figure beside each subject count (the shadow JM_AVAL_COUNT call),
        otherwise the template drops them. Left in place they form a second
        SOC/PT hierarchy and the collapse would pair the event blocks instead
        of the subject blocks, leaving the real SOC and PT blocks flat.
        """
        feeders = [
            x for x in self.count_rows
            if (x.get("row_count_var") or "").lower() == self.event_count_var
            and x.get("row_label_line") != "Y"
        ]
        if not feeders:
            return []
        ids = {id(x) for x in feeders}
        shown = [x for x in self.count_rows if id(x) not in ids]
        if not self._hierarchy_pair(shown):
            # The event counts ARE the table (no subject-level hierarchy).
            return []
        return feeders

    def _dictionary_term_vars(self) -> list[str]:
        """Row variables whose coded values print in the first column."""
        if self.generator_kind != "generic":
            return []
        return sorted({
            S.as_text(x["row_var"]).lower()
            for x in self.count_rows
            if self._value_label(x)[0] == "VALUE"
        })

    def _value_label(self, row: dict) -> tuple[str, bool]:
        explicit = S.as_text(row.get("row_value_label")).upper()
        if explicit in ("VALUE", "TEXT"):
            return explicit, False
        variable = S.as_text(row.get("row_var")).lower()
        if self.generator_kind == "soc_pt":
            groups, terms = self._soc_pt_levels()
            return ("VALUE" if variable in groups | terms else "TEXT"), True
        if self.generator_kind == "pt_only":
            return ("VALUE" if "decod" in variable else "TEXT"), True
        if (row.get("row_label_line") != "Y"
                and not S.as_text(row.get("row_byvar")).strip()
                and (is_dictionary_term_var(variable)
                     or self._lists_nonblank_values(row))):
            return "VALUE", True
        return "TEXT", True

    @staticmethod
    def _lists_nonblank_values(row: dict) -> bool:
        """A value list, excluding formatted categories and subject totals."""
        variable = S.as_text(row.get("row_var")).strip()
        text = S.as_text(row.get("row_text"))
        return bool(variable and not S.as_text(row.get("row_fmt")).strip()
                    and not re.search(r"\bnumber of (?:participants|subjects)\b", text, re.I)
                    and re.fullmatch(
                        r"\s*" + re.escape(variable) + r"\s+ne\s+(''|\"\")\s*",
                        S.as_text(row.get("row_where")), re.I))

    def _value_vars(self) -> list[str]:
        return sorted({S.as_text(row.get("row_var")).lower()
                       for row in self.count_rows
                       if self._value_label(row)[0] == "VALUE"})

    def _needs_event_count_shadow(self, row: dict) -> bool:
        if not self.event_counts:
            return False
        return (row.get("row_count_var") or "usubjid").lower() == "usubjid"

    def _soc_pt_levels(self) -> tuple[set[str], set[str]]:
        """Grouping and term row variables, read off the metadata itself."""
        tops = {
            S.as_text(r["row_var"]).lower(): r
            for r in self.count_rows
            if r["row_var"] and not S.as_text(r["row_byvar"]).strip()
        }
        groups: set[str] = set()
        terms: set[str] = set()
        for row in self.count_rows:
            by = S.as_text(row["row_byvar"]).strip().lower()
            var = S.as_text(row["row_var"]).lower()
            if not by or " " in by or by == var or by not in tops:
                continue
            groups.add(by)
            terms.add(var)
        if not groups and self.generator_kind == "soc_pt" and len(self.count_rows) >= 2:
            groups.add(S.as_text(self.count_rows[-2]["row_var"]).lower())
            terms.add(S.as_text(self.count_rows[-1]["row_var"]).lower())
        return {g for g in groups if g}, {t for t in terms if t}

    def _looks_soc_pt(self) -> bool:
        """Two count levels, the lower grouped by the upper."""
        if len(self.count_rows) < 2:
            return False
        groups, terms = self._soc_pt_levels()
        return bool(groups and terms)

    @staticmethod
    def _hierarchy_pair(rows: list[dict]) -> tuple[dict, dict] | None:
        """(group row, term row) of a two-level count table, from metadata.

        The term row is the count row whose Row_Byvar names the Row_Var of an
        earlier, ungrouped count row: MHDECOD (Row_Byvar=MHBODSYS) under
        MHBODSYS, CMDECOD under CMATC4, AEDECOD under AEBODSYS. The last such
        pair wins, as the collapse has always taken the last term block.
        """
        for term in reversed(rows):
            by = S.as_text(term.get("row_byvar")).strip().lower()
            var = S.as_text(term.get("row_var")).lower()
            if not by or " " in by or by == var:
                continue
            groups = [
                g for g in rows
                if g["block_num"] < term["block_num"]
                and not S.as_text(g.get("row_byvar")).strip()
                and S.as_text(g.get("row_var")).lower() == by
            ]
            if groups:
                return groups[-1], term
        return None

    def _soc_pt_hierarchy(self) -> tuple[dict, dict] | None:
        if self.generator_kind != "soc_pt" or len(self.count_rows) < 2:
            return None
        pair = self._hierarchy_pair(self.count_rows)
        if pair:
            return pair
        # Explicit SOC_PT shell whose metadata has no usable Row_Byvar link:
        # the shell contract is that the last two count blocks are the group
        # and term levels.
        return self.count_rows[-2], self.count_rows[-1]

    def _soc_pt_blocks(self) -> tuple[int, int] | None:
        """JM_BLOCK numbers (as GRP_ORD values) of the group and term levels."""
        if not self.soc_pt_pair:
            return None
        group, term = self.soc_pt_pair
        return 100 + group["block_num"], 100 + term["block_num"]

    def _freq_sort_trt(self) -> int:
        return self.r["tab_sort_trt"] or (
            self.profile["treatment"]["total_value"]
            if self.r["tab_total_trt"] == "Y" else 1)

    def _looks_desc_param_visit(self) -> bool:
        """Recognise legacy metadata for parameter/visit descriptive tables."""
        if not self.has_summ:
            return False
        haystack = " ".join([
            S.as_text(self.r.get("tab_program_name")),
            S.as_text(self.r.get("tab_title")),
            S.as_text(self.r.get("tab_by_var")),
            " ".join(S.as_text(row.get("row_byvar")) for row in self.summ_rows),
        ]).lower()
        byvars = set(sas_varlist(haystack))
        has_parameter = {"paramn", "paramcd", "param"} & byvars
        has_visit = {"avisitn", "avisit"} <= byvars
        is_dsum = "_dsum_" in haystack or "descriptive" in haystack
        return bool(has_parameter and has_visit and is_dsum)

    def _subgroup(self) -> tuple[str, str, str]:
        """Subgroup variable, format and title prefix for *_grp tables.

        Tab_Subgrp_Var wins. Legacy metadata has no such field: the reference
        templates pass ``jm_byvar=&subgrpvar. &byvars.``, so Row_Byvar starts
        with the subgroup variable (usually repeated later in the list).
        """
        r = self.r
        var = S.as_text(r.get("tab_subgrp_var")).strip().lower()
        fmt = S.as_text(r.get("tab_subgrp_fmt")).strip().rstrip(".")
        label = S.as_text(r.get("tab_subgrp_label")).strip()
        if self.generator_kind != "desc_param_visit":
            return var, fmt, label
        stem = Path(S.as_text(r.get("tab_program_name"))).stem.lower()
        if not var and stem.endswith("_grp"):
            self._pending_warnings.append(
                "Subgroup variable is missing; set Tab_Subgrp_Var for "
                "this subgroup report.")
        if var and not fmt:
            self._pending_warnings.append(
                f"No Tab_Subgrp_Fmt for {var.upper()}; subgroup titles will "
                "show the raw coded value.")
        return var, fmt, label

    def _desc_stats_as_columns(self) -> bool:
        """True when summary blocks are separate columns (dsum_003 layout)."""
        if self.generator_kind != "desc_param_visit" or len(self.summ_rows) < 2:
            return False
        layout = S.as_text(self.r.get("tab_stat_layout")).strip().upper()
        if layout in ("COLUMNS", "ROWS"):
            return layout == "COLUMNS"
        self._pending_warnings.append(
            "Tab_Stat_Layout is blank; "
            "summary blocks are stacked as rows. Set Tab_Stat_Layout=COLUMNS "
            "for Actual/Change columns.")
        return False

    def _uses_generated_grpvar(self) -> bool:
        """Whether this shell needs the generated grouping display variable."""
        if not any(x["row_byvar"] for x in self.rows):
            return False
        return self.generator_kind in ("soc_pt", "pt_only", "ae_soc_pt_max")

    def _ordered_byvars(self, rows: list[dict]) -> list[str]:
        out: list[str] = []
        seen: set[str] = set()

        def add(items: list[str]) -> None:
            for item in items:
                low = item.lower()
                if low in seen:
                    continue
                seen.add(low)
                out.append(low)

        if getattr(self, "subgrp_var", ""):
            add([self.subgrp_var])
        add(sas_varlist(self.r.get("tab_by_var", "")))
        for row in rows:
            add(sas_varlist(row.get("row_byvar", "")))
        return out

    def _transpose_byvars(self, rows: list[dict]) -> list[str]:
        byvars = [] if self.grpvar_used else self._ordered_byvars(rows)
        if self.subgrp_var:
            byvars = [v for v in byvars if v.lower() != self.subgrp_var.lower()]
        byvars.extend(["JM_BLOCK", "JM_AVAL_LABEL", "JM_AVAL_NAMEC"])
        if self.grpvar_used:
            byvars.append("grpvar")
            if self.generator_kind == "soc_pt":
                byvars.append("grp_ord")
        out: list[str] = []
        seen: set[str] = set()
        for item in byvars:
            low = item.lower()
            if low in seen:
                continue
            seen.add(low)
            out.append(item)
        return out

    def _hidden_count_level_rows(self) -> list[dict]:
        """Counted levels that the generic transpose would collapse."""
        generated_by = {v.lower() for v in self._transpose_byvars(self.count_rows)}
        if "grpvar" in generated_by:
            return []
        return [row for row in self.count_rows
                if row["row_byvar"]
                and row["row_var"].strip().lower() not in {"", "dummy"}
                and row["row_var"].strip().lower() not in {
                    v.lower() for v in sas_varlist(row["row_byvar"])}
                and not V._pinned_to_one_value(row["row_var"], row["row_where"])]

    def _transpose_validation_errors(self) -> list[str]:
        if not self.has_summ and not self.has_count:
            return []
        errors: list[str] = []
        hidden = self._hidden_count_level_rows()
        if hidden:
            blocks = ", ".join(str(100 + row["block_num"]) for row in hidden)
            variables = ", ".join(sorted({row["row_var"].upper() for row in hidden}))
            raise GenerationError(
                f"Generation error: Count block(s) {blocks} count {variables} "
                "within Row_Byvar groups. JM_AVAL_COUNT stores that level only "
                "in GRPVAR and gives every level the same JM_AVAL_NAMEC, so "
                "PROC TRANSPOSE would stop with duplicate ID values. Use a "
                "hand-written template (bound), or set Tab_Shell_Template to "
                "a shell that transposes by GRPVAR.")
        for label, rows in (("summary", self.summ_rows),
                            ("count", self.count_rows)):
            if not rows:
                continue
            if self.grpvar_used:
                continue
            required = self._ordered_byvars(rows)
            if not required:
                continue
            generated = {item.lower() for item in self._transpose_byvars(rows)}
            if self.subgrp_var:
                generated.add(self.subgrp_var.lower())
            missing = [item.upper() for item in required
                       if item.lower() not in generated]
            if missing:
                errors.append(
                    "Generation error: Row_Byvar/Tab_By_Var contains "
                    f"{' '.join(missing)}, but these variables are not "
                    f"represented in JM_TRANS_BY for {label} rows. "
                    "Generating this program would create duplicate "
                    "transpose IDs."
                )
        return errors

    def _analysis_dataset(self, preferred: str = "") -> str:
        datasets = self.r["tab_datasets"]
        if preferred:
            for name in datasets:
                if name.upper() == preferred.upper():
                    return name
        return datasets[0] if datasets else preferred

    def _denominator_dataset(self) -> str:
        if self.generator_kind == "desc_param_visit":
            return self._analysis_dataset("ADSL") or "target"
        return "target"

    def _generated_variables(self) -> set[str]:
        generated = {
            "trt", "trtn", "jm_aval_count", "jm_aval_countc",
            "jm_aval_label", "jm_aval_namec", "jm_aval_namen",
            "grpvar", "grp_ord",
        }
        if self.event_counts and self.event_count_var == "evntcnt":
            generated.add("evntcnt")
        maxvar = S.as_text(self.r.get("tab_ae_maxvar")).lower()
        for level in self._max_flag_plan():
            generated.add(f"{maxvar}_{level}")
        for item in self.analysis_spec.get("preprocessing") or []:
            if item.get("operation") in ("record_expansion", "custom"):
                generated.update(S.as_text(v).lower() for v in item.get("creates") or [])
        return generated

    def _max_flag_plan(self) -> list[str]:
        """Maximum-flag levels needed by row metadata or AE max layout."""
        if self._max_flag_plan_cache is not None:
            return list(self._max_flag_plan_cache)
        maxvar = S.as_text(self.r.get("tab_ae_maxvar")).lower()
        if not maxvar:
            self._max_flag_plan_cache = []
            return []
        levels = ["subj", "soc", "pt"]
        if self.is_ae_max:
            self._max_flag_plan_cache = levels
            return list(levels)
        found: list[str] = []
        for row in self.count_rows + self.summ_rows:
            names = set()
            for key in ("row_where", "row_var", "row_byvar"):
                names.update(sas_variables(row.get(key, "")))
            for level in levels:
                if f"{maxvar}_{level}" in names and level not in found:
                    found.append(level)
        self._max_flag_plan_cache = found
        return list(found)

    def _max_flag_source_dataset(self) -> str:
        pair = self._hierarchy_pair(self.count_rows)
        if pair:
            source = S.as_text(pair[1].get("row_var_dsin")).strip()
            # TARGET is built after max flags; derive them from the source ADaM.
            if source and source.lower() != "target":
                return source
        for name in self.r["tab_datasets"]:
            if "ADAE" in S.as_text(name).upper():
                self._pending_warnings.append(
                    "Maximum-flag source dataset inferred by ADAE name; "
                    "set Row_Var_Dsin on the term row.")
                return name
        return ""

    def _max_flag_keys(self) -> dict[str, list[str]]:
        keys = self.profile["keys"]
        subject, trtn = keys["subject"], keys["trtn"]
        pair = self._hierarchy_pair(self.count_rows)
        if pair:
            group = S.as_text(pair[0].get("row_var")).lower()
            term = S.as_text(pair[1].get("row_var")).lower()
        else:
            group, term = "aebodsys", "aedecod"
            self._pending_warnings.append(
                "Maximum-flag hierarchy inferred as AEBODSYS/AEDECOD; "
                "set the count row variables and Row_Byvar explicitly.")
        return {"subj": [subject, trtn],
                "soc": [subject, trtn, group],
                "pt": [subject, trtn, group, term]}

    def _generator_owned_variable(self, variable: str) -> bool:
        variable = (variable or "").lower()
        if variable in {"evntcnt", "grpvar", "grp_ord", "trt", "trtn"}:
            return True
        match = re.match(r"^([a-z_][a-z0-9_]*)_(subj|soc|pt)$", variable)
        if not match:
            return False
        if match.group(2) in {"subj", "soc"}:
            return True
        maxvar = S.as_text(self.r.get("tab_ae_maxvar")).lower()
        return bool(maxvar and match.group(1) == maxvar)

    def _max_flag_key_errors(self) -> list[str]:
        plan = self._max_flag_plan()
        if not plan:
            return []
        maxvar = S.as_text(self.r.get("tab_ae_maxvar")).lower()
        source_dataset = self._max_flag_source_dataset()
        if not source_dataset:
            return [
                "Generation error: maximum flags are required for "
                f"{maxvar.upper()}, but no ADAE dataset is listed in "
                "Tab_Datasets."
            ]

        derivations = {item["variable"] for item in self._all_template_derivations()}
        source = self._source_variables() | derivations | set(self.profile["keys"].values())
        strict = self._strict_input_inventory()
        required = self._max_flag_keys()
        errors: list[str] = []
        for level in plan:
            for key in required[level]:
                if key in source:
                    continue
                if strict:
                    errors.append(
                        "Generation error: maximum flag "
                        f"{maxvar.upper()}_{level.upper()} needs grouping key "
                        f"{key.upper()}, but {key.upper()} is not available "
                        "from source metadata or preprocessing derivations."
                    )
        return errors

    def _flattened_template_derivation_errors(self) -> list[str]:
        """Refuse flattened assignments using persisted provenance only."""
        errors: list[str] = []
        for item in self.analysis_spec.get("derived_variables") or []:
            if not item.get("multi_assignment"):
                continue
            dataset = S.as_text(item.get("dataset") or "target").lower()
            variable = S.as_text(item.get("variable")).lower()
            covered = any(
                step.get("operation") == "record_expansion"
                and S.as_text(step.get("dataset")).lower() == dataset
                and variable in {S.as_text(v).lower() for v in step.get("creates") or []}
                for step in self.analysis_spec.get("preprocessing") or [])
            if covered:
                continue
            lines = ", ".join(str(x) for x in item.get("source_lines") or [])
            errors.append(
                "Generation error: template preprocessing for "
                f"{variable.upper()} in {dataset.upper()} has multiple "
                f"assignments in {self.r['tab_program_name']} "
                f"(source line(s) {lines}). It cannot be flattened into a "
                "single generated statement; preserve the full conditional "
                "template logic or mark the report for review."
            )
        return errors

    def _sas_statement_for_derivation(self, derivation: dict) -> str:
        if derivation.get("statement"):
            return S.as_text(derivation["statement"])
        if derivation.get("sas_statement"):
            return S.as_text(derivation["sas_statement"])
        variable = S.as_text(derivation.get("variable")).lower()
        operation = derivation.get("operation")
        if not variable:
            return ""
        if operation == "row_number":
            return f"{variable}=_n_;"
        if operation == "constant":
            if derivation.get("value_missing"):
                datatype = S.as_text(derivation.get("datatype")).lower()
                value = "''" if datatype.startswith("char") else "."
            else:
                value = sas_literal(
                    derivation.get("value"),
                    derivation.get("datatype", ""),
                    variable,
                    derivation.get("dataset", ""),
                    operation,
                    derivation.get("provenance") or {},
                )
            return f"{variable}={value};"
        if operation == "copy":
            source = derivation.get("source") or derivation.get("original_expression")
            if not S.as_text(source).strip():
                raise GenerationError(
                    "Generation error: cannot render "
                    f"{S.as_text(derivation.get('dataset')).upper()} / "
                    f"{variable.upper()} / copy: source is missing."
                )
            return f"{variable}={source};"
        expression = derivation.get("expression") or derivation.get("original_expression")
        if expression:
            return f"{variable}={expression};"
        if operation:
            raise GenerationError(
                "Generation error: cannot render "
                f"{S.as_text(derivation.get('dataset')).upper()} / "
                f"{variable.upper()} / {operation}: expression is missing."
            )
        return ""

    def _source_variables(self) -> set[str]:
        source = {"studyid", "usubjid"}
        for item in self.analysis_spec.get("inputs") or []:
            variables = item.get("variables") or item.get("variable_inventory") or []
            source.update(S.as_text(v).lower() for v in variables if S.as_text(v))
        if not self._strict_input_inventory():
            r = self.r
            for key in ("tab_trt", "tab_trtn", "tab_by_var", "tab_ae_maxvar"):
                source.update(sas_variables(r.get(key, "")))
        return source

    def _strict_input_inventory(self) -> bool:
        inputs = self.analysis_spec.get("inputs") or []
        return bool(inputs) and all(
            isinstance(item.get("variables") or item.get("variable_inventory"),
                       list)
            for item in inputs
        )

    def _required_macro_variables(self) -> list[dict[str, str]]:
        required: list[dict[str, str]] = []

        def add(parameter: str, variable: str, row: dict | None = None,
                context: str = "") -> None:
            for name in sas_variables(variable):
                required.append({
                    "parameter": parameter,
                    "variable": name,
                    "row_block": str(100 + row["block_num"]) if row else "",
                    "context": context,
                })

        for entry in self.r["denominators"]:
            add("JM_CNTVAR", "usubjid", None, f"jm_bign{entry['nbign_ord']}")
            add("JM_TRTVARN", "trtn", None, f"jm_bign{entry['nbign_ord']}")
            add("JM_BIGN_WHERE", entry["where"], None, f"jm_bign{entry['nbign_ord']}")
        for index, pop in enumerate(self.r.get("tab_pop_effective") or [], start=1):
            add("DATA_STEP_WHERE", pop, None, f"input dataset {index}")
        if not self.r["denominators"]:
            add("JM_CNTVAR", "usubjid", None, "jm_bign1")
            add("JM_TRTVARN", "trtn", None, "jm_bign1")

        for row in self.count_rows:
            add("JM_VAR", row["row_var"], row)
            add("JM_SECONDARY_WHERE", row["row_where"], row)
            add("JM_TRTVARN", "trtn", row)
            add("JM_BYVAR", row["row_byvar"], row)
            add("JM_CNTVAR", row["row_count_var"] or "usubjid", row)
            if self._needs_event_count_shadow(row):
                add("JM_CNTVAR", self.event_count_var, row,
                    "event-count display")

        for row in self.summ_rows:
            add("JM_VAR", row["row_var"], row)
            add("JM_SECONDARY_WHERE", row["row_where"], row)
            add("JM_TRTVARN", "trtn", row)
            add("JM_BYVAR", row["row_byvar"], row)

        return required

    def _dependency_errors(self) -> list[str]:
        available = self._source_variables() | self._generated_variables()
        errors: list[str] = []
        emitted: set[tuple[str, str]] = set()
        self.unverified_variables = {}
        program = self.r["tab_program_name"]
        template_assigned = _assigned_variables(_template_text(program))
        preserved_custom = set()
        for item in self.analysis_spec.get("preprocessing") or []:
            if item.get("operation") == "custom":
                code = item.get("sas_code") or ""
                if isinstance(code, list):
                    code = "\n".join(code)
                preserved_custom.update(_assigned_variables(code))

        for requirement in self._required_macro_variables():
            variable = requirement["variable"]
            if variable in available:
                continue
            derivation = self._template_derivation_for(variable)
            if derivation:
                dataset = derivation["dataset"]
                key = (dataset, variable)
                if key not in emitted:
                    self.derived_to_emit.setdefault(dataset, []).append(derivation)
                    emitted.add(key)
                available.add(variable)
                continue

            if (variable.upper() in template_assigned
                    and variable.upper() not in preserved_custom):
                errors.append(
                    f"{variable.upper()} is derived in the template ({program}) "
                    "but the derivation is not in analysis_spec. Run: python "
                    f"tlf_studio.py refresh-spec --target-logic --report {program}."
                )
                continue

            strict_inventory = self._strict_input_inventory()
            legacy_count_gap = (
                requirement["parameter"] == "JM_CNTVAR" and
                variable not in {"usubjid", "trtn", "trt"}
            )
            generator_owned = self._generator_owned_variable(variable)
            if not strict_inventory and not legacy_count_gap and not generator_owned:
                available.add(variable)
                row_block = requirement["row_block"] or requirement["context"] or "unknown"
                self.unverified_variables.setdefault(variable.upper(), set()).add(row_block)
                continue

            parameter = requirement["parameter"]
            display = variable.upper()
            row_block = requirement["row_block"]
            context = requirement["context"]
            if row_block:
                location = f"row block {row_block}"
            elif context:
                location = context
            else:
                location = "the generated macro call"
            errors.append(
                f"Generation error: {parameter}={display} is required by "
                f"{location}, but {display} is not available in TARGET and no "
                f"preprocessing derivation for {display} was found."
            )
        if self.unverified_variables:
            parts = []
            for variable in sorted(self.unverified_variables):
                locations = " ".join(sorted(self.unverified_variables[variable]))
                parts.append(f"{variable} ({locations})")
            self.warnings.append(
                "Source variable inventory is incomplete; accepted unverified "
                "variables: " + ", ".join(parts) + "."
            )
        return errors

    # -- public ----------------------------------------------------------

    def generate(self) -> str:
        issues = V.validate_report(self.raw)
        errors = [i for i in issues if i.severity == V.ERROR]
        self.warnings = [i.message for i in issues if i.severity == V.WARNING]
        self.warnings.extend(self._pending_warnings)
        if errors:
            self.errors = [i.message for i in errors]
            return self._stub(self.errors)

        try:
            self.errors = (
                self._validate_custom_preprocessing()
                + self._desc_alias_collision_errors()
                + self._max_flag_key_errors()
                + self._flattened_template_derivation_errors()
                + self._dependency_errors()
                + self._transpose_validation_errors()
            )
            if self.errors:
                return self._stub(self.errors)

            self._header()
            self._preamble()
            self._working_datasets()
            self._ae_max_flags()
            self._target()
            self._treatment_formats()
            self._row_meta_dataset()
            self._bign_calls()
            self._analysis_calls()
            self._nodata_guard()
            self._desc_param_visit_column_groups()
            self._soc_pt_collapse()
            self._alldata()
            self._transpose()
            self._presentation()
            if self.generator_kind == "soc_pt":
                self._soc_pt_post_transpose()
            self._ae_max_post_transpose()
            self._pagebreak()
            self._post_pagebreak_sort()
            self._cosmetics()
            self._nodata_branch()
            self._report()
            self._closing()
        except GenerationError as exc:
            self.errors = [str(exc)]
            return self._stub(self.errors)
        return normalize_generated_comments("\n".join(self.lines) + "\n")

    # -- stub for unusable metadata ---------------------------------------

    def _stub(self, errors: list) -> str:
        number = self.r["tab_number"] or "(no TLF number)"
        program = self.r["tab_program_name"] or "(no program name)"
        out = [
            "/" + "*" * 73,
            f" * PROGRAM NAME:      {file_name(program)}",
            f" * TLF NUMBER:        {number}",
            f" * GENERATED BY:      {GENERATOR_LABEL}",
            f" * DATE CREATED:      {generated_date(self.today)}",
            " *",
            " * " + STUB_MARKER,
            " *",
            " * The metadata for this report does not yet validate, so emitting",
            " * SAS would mean emitting something misleading. Fix the problems",
            " * listed below in TLF Studio and regenerate.",
            " *",
        ]
        for message in errors:
            for chunk in _wrap(message, 66):
                out.append(f" *   - {chunk}" if chunk == _wrap(message, 66)[0]
                           else f" *     {chunk}")
        out += [
            " " + "*" * 72 + "/",
            "",
            "%put %str(ER)ROR: [" + file_name(program) + "] " + GENERATED_STUB_MESSAGE + ";",
            "",
        ]
        return "\n".join(out)

    # -- sections ---------------------------------------------------------

    def _header(self) -> None:
        r = self.r
        datasets = ", ".join(r["tab_datasets"]) or "(none)"
        template = shell_template_label(self.raw)
        template_description = S.as_text(r.get("tab_description")).strip()
        if not template_description:
            first_title = next((S.as_text(t.get("title_text")).strip()
                                for t in r.get("titles") or []
                                if S.as_text(t.get("title_text")).strip()), "")
            kind = S.as_text(r.get("tab_number")).split(" ", 1)[0] or "Table"
            if first_title:
                template_description = f'Program to create "{first_title}" {kind}'
        self.w("/" + "*" * 73)
        if self.protocol_number:
            self.w(f" * PROTOCOL NO.:      {self.protocol_number}")
        self.w(f" * PROGRAM NAME:      {file_name(r['tab_program_name'])}")
        self.w(f" * TLF NUMBER:        {r['tab_number']}")
        self.w(f" * SHELL TEMPLATE:    {template}")
        self.w(f" * DATA SETS USED:    {datasets}")
        self.w(f" * GENERATED BY:      {GENERATOR_LABEL}")
        self.w(f" * DATE CREATED:      {generated_date(self.today)}")
        if self.include_timestamp:
            from datetime import datetime, timezone
            stamp = datetime.now(timezone.utc).strftime("%d%b%Y:%H:%M:%S").upper()
            self.w(f" * GENERATED ON:      {stamp} UTC")
        self.w(" *")
        if template_description:
            parts = _wrap(template_description, 62)
            self.w(f" * DESCRIPTION:       {parts[0]}")
            for extra in parts[1:]:
                self.w(f" *                    {extra}")
            self.w(" *")
            self.w(" *                    Generated from the TLF Studio metadata. Report")
            self.w(" *                    metadata is resolved in this program rather")
            self.w(" *                    than read from Excel through %jm_read_tlf_meta")
            self.w(" *                    at run time.")
        else:
            self.w(" * DESCRIPTION:       Generated from the TLF Studio metadata. Report")
            self.w(" *                    metadata is resolved in this program rather")
            self.w(" *                    than read from Excel through %jm_read_tlf_meta")
            self.w(" *                    at run time.")
        self.w(" *")
        self.w(" *                    Edit the metadata in TLF Studio and regenerate")
        self.w(" *                    rather than editing this file by hand.")
        header_titles = ordered_title_text(r)
        if header_titles:
            self.w(" *")
            self.w(f" * TITLES (printed by %JM_TF from the TOC at {self.profile['toc']['infile']}; TLF Studio text):")
            for index, value in enumerate(header_titles, start=1):
                for part_index, part in enumerate(_wrap(value, 59)):
                    prefix = f" *   {index}: " if part_index == 0 else " *      "
                    self.w(prefix + part)
        if self.warnings:
            self.w(" *")
            self.w(" * VALIDATION NOTES:")
            for message in self.warnings:
                parts = _wrap(message, 62)
                self.w(f" *   - {parts[0]}")
                for extra in parts[1:]:
                    self.w(f" *     {extra}")
        self.w(" " + "*" * 72 + "/")
        self.blank()

    def _preamble(self) -> None:
        r = self.r
        p = self.profile
        self.w("*INITIATE SAS SESSION AND SUBMIT AUTOEXEC.SAS;")
        self.w(p["session"]["init"])
        self.blank()
        self.w("*CLEAN WORK LIBRARY AND LOG;")
        self.w(p["session"]["clean_start"])
        self.blank()
        self.w(f"%macro {self.macro()};")
        self.blank()
        dtnames = " ".join(d.lower() for d in r["tab_datasets"])
        self.w("   **Call Pre-processing Macro **;")
        self.w(f"   %{p['session']['pre_macro']}(dtnames={dtnames});")
        self.blank()

        # Header text. Written through CALL SYMPUTX rather than %let because
        # Tab_Box routinely contains "n (%)", and a bare % in a %let is a
        # macro trigger.
        self.w(*banner("REPORT HEADER TEXT (Tab_Box, Tab_Span_Header)"))
        self.w("   data _null_;")
        self.w("      length tab_box $500 tab_span $500;")
        self.w(f"      tab_box={box_expression(r['tab_box'])};")
        self.w(f"      tab_span={q(r['tab_span_header'])};")
        self.w("      *** M_AVAL_REPORT expects each continuation line of the box")
        self.w("      *** header to start with two non-breaking spaces. byte(160) is")
        self.w("      *** used rather than a literal so this file stays 7-bit ASCII.")
        self.w("      if tab_box ne '' then do;")
        nbspaces = "||".join(["byte(160)"] * int(p["layout"]["box_nbsp"]))
        self.w(f"         tab_box=tranwrd(strip(tab_box),'|','|'||{nbspaces});")
        self.w("         call symputx('_DEFAULT_BOX',tab_box,'g');")
        self.w("         call symputx('_DEFAULT_BOXX',tab_box,'g');")
        self.w("      end;")
        self.w("      if tab_span ne '' then")
        self.w("         call symputx('_DEFAULT_SPAN_HEAD',")
        self.w(f"                      strip(tab_span)||{q(p['layout']['span_suffix'])},'g');")
        self.w("   run;")
        self.blank()

    def _working_datasets(self) -> None:
        r = self.r
        datasets = r["tab_datasets"]
        pops = r["tab_pop_effective"]
        self.w(*banner("WORKING DATASETS (Tab_Datasets, Tab_Pop)"))
        if r["tab_pop_reused"]:
            self.w("   *** One population filter was supplied for several datasets, so")
            self.w("   *** the same condition is applied to each. ***;")
        for name, pop in zip(datasets, pops):
            total = r["tab_total_trt"] == "Y"
            club = r["tab_club_trt"] == "Y"
            label = r["tab_total_trtlab"] or self.profile["treatment"]["total_label"]
            self.w(f"   data {name};")
            self.w(f"      set {name};")
            self.w(f"      where {pop};")
            for step in self._preprocessing_for(name):
                if step.get("_kind") == "custom":
                    self._emit_custom_step(step)
                    continue
                statement = self._sas_statement_for_derivation(step)
                if statement:
                    self._emit_spec_statement(statement, step)
            self.w(f"      trtn={r['tab_trtn']};")
            self.w(f"      trt={r['tab_trt']};")
            if total or club:
                self.w("      output;")
            if club:
                codes = " ".join(code for code in re.split(
                    r"[\s,]+", r["tab_club_trt_values"].strip()) if code)
                clubn = (r["tab_club_trtn"] if r["tab_club_trtn"] is not None
                         else self.profile["treatment"]["club_value"])
                clublab = r["tab_club_trtlab"] or self.profile["treatment"]["club_label"]
                self.w(f"      *** Combined treatment column (Tab_Club_Trt), TRTN={clubn} ***;")
                self.w(f"      if trtn in ({codes}) then do;")
                self.w(f"         trtn={clubn};")
                self.w(f"         trt={q(clublab)};")
                self.w("         output;")
                self.w("      end;")
            if total:
                total_value = self.profile["treatment"]["total_value"]
                self.w(f"      *** Imputed total treatment column, TRTN={total_value} ***;")
                self.w(f"      trtn={total_value};")
                self.w(f'      trt="{label}";')
            if total or not club:
                self.w("      output;")
            self.w("   run;")
            self.blank()
            self.w(f"   proc sort data={name};")
            keys = self.profile["keys"]
            self.w(f"      by {keys['study']} {keys['subject']} {keys['trtn']} {keys['trt']};")
            self.w("      where trtn ne .;")
            self.w("   run;")
            self.blank()


    def _ae_max_flags(self) -> None:
        plan = self._max_flag_plan()
        if not plan:
            return
        r = self.r
        maxvar_low = S.as_text(r.get("tab_ae_maxvar")).lower()
        maxvar = maxvar_low.upper()
        adae = self._max_flag_source_dataset()
        if not maxvar_low or not adae:
            raise GenerationError(
                "Generation error: maximum flags are required, but "
                "Tab_AE_MaxVar or the ADAE dataset is missing."
            )
        self.w(*banner("PER-SUBJECT MAXIMUM FLAGS (Tab_AE_MaxVar)"))
        if "subj" in plan:
            self.w(f"   *** {maxvar}_SUBJ  maximum within USUBJID")
        if "soc" in plan:
            self.w(f"   *** {maxvar}_SOC   maximum within USUBJID / AEBODSYS")
        if "pt" in plan:
            self.w(f"   *** {maxvar}_PT    maximum within USUBJID / AEBODSYS / AEDECOD")
        self.w("   *** Row_Where conditions reference these flags. ***;")
        self.w("   proc sql;")
        last_source = adae
        for suffix, keys in self._max_flag_keys().items():
            if suffix not in plan:
                continue
            source = last_source
            target = f"{adae}__{_step(suffix)}"
            group = ",".join(keys)
            join = " and ".join(f"a.{k}=b.{k}" for k in keys)
            self.w(f"      create table {target} as")
            self.w("      select a.*,")
            self.w(f"             case when a.{maxvar} = b.{maxvar}_{suffix}")
            self.w(f"                  then 'Y' else ' ' end as {maxvar}_{suffix}")
            self.w(f"      from {source} as a left join")
            self.w(f"           (select distinct {group},")
            self.w(f"                   max({maxvar}) as {maxvar}_{suffix}")
            self.w(f"            from {source}")
            self.w(f"            where {maxvar} ne .")
            self.w(f"            group by {group}) as b")
            self.w(f"      on {join};")
            self.w("")
            last_source = target
        self.w("   quit;")
        self.blank()
        self.w(f"   data {adae};")
        self.w(f"      set {last_source};")
        self.w("   run;")
        self.blank()
        if self.is_ae_max:
            self.w("   *** NOTE: AE_SOC_PT_MAX layout keeps treatment on the")
            self.w("   *** columns in metadata-driven output. Swap the axis here")
            self.w("   *** if this shell requires severity as the column axis. ***;")
            self.blank()

    def _target_statements(self) -> None:
        """Derivations and preserved conditional logic for DATA TARGET."""
        for step in self._preprocessing_for("target"):
            if step.get("_kind") == "custom":
                self._emit_custom_step(step)
                continue
            statement = self._sas_statement_for_derivation(step)
            if statement:
                self._emit_spec_statement(statement, step)

    def _target(self) -> None:
        datasets = self.r["tab_datasets"]
        self.w(*banner("TARGET DATASET"))
        if len(datasets) == 1:
            self.w("   data target;")
            self.w(f"      set {datasets[0]};")
            self._target_statements()
            self.w("   run;")
        else:
            parts = []
            for index, name in enumerate(datasets):
                parts.append(f"{name}(in={'a' if index == 0 else 'b'})")
            self.w("   data target;")
            self.w(f"      merge {' '.join(parts)};")
            keys = self.profile["keys"]
            self.w(f"      by {keys['study']} {keys['subject']} {keys['trtn']} {keys['trt']};")
            if self.generator_kind == "desc_param_visit":
                self.w("      " + self.profile["merge"]["desc_param_visit"])
                if self.subgrp_var and self.subgrp_fmt:
                    self.w(f"      format {self.subgrp_var} {self.subgrp_fmt}.;")
            else:
                self.w("      " + self.profile["merge"]["generic"])
            self._target_statements()
            self.w("   run;")
        for item in sorted(
                (step for step in self.analysis_spec.get("preprocessing") or []
                 if step.get("operation") == "record_expansion"),
                key=lambda step: step.get("sequence") or 0):
            if S.as_text(item.get("dataset")).upper() != "TARGET":
                continue
            provenance = item.get("provenance") or {}
            source_lines = "-".join(str(value) for value in
                                    provenance.get("source_lines") or [])
            self.w("   *** Record expansion preserved from "
                   f"{provenance.get('source_program', 'template')} lines "
                   f"{source_lines} (analysis_spec.preprocessing) ***;")
            self.w("   data target;")
            self.w("      set target;")
            for statement in item.get("sas_code") or []:
                self._emit_spec_statement(statement, item)
            self.w("   run;")
        self.blank()

    def _treatment_formats(self) -> None:
        dataset = self._denominator_dataset()
        self.w("   *** Create TRT / $TRTC formats for the treatment variables ***;")
        self.w(f"   %jm_gen_trt_fmt(jm_indsn={dataset},jm_intrtvar=trt);")
        self.blank()

    def _row_meta_dataset(self) -> None:
        """Emit row attributes as a dataset for the presentation merge."""
        self.w(*banner("ROW METADATA (resolved from Row_Parameters)"))
        self.w("   *** This is the ROW_META dataset that m_read_tlf_meta.sas used to")
        self.w("   *** build by importing the Excel workbook. Defaults have already")
        self.w("   *** been applied: Row_BIGN_Where carried forward, Row_Indent,")
        self.w("   *** Row_Count_Var, Row_PCT and Row_Decimal defaulted. ***;")
        self.w("   data row_meta;")
        declarations = [f"{name} ${size}" for name, size in ROW_META_CHAR]
        groups = _chunk(declarations, 4)
        for index, group in enumerate(groups):
            prefix = "      length " if index == 0 else "             "
            terminator = ";" if index == len(groups) - 1 else ""
            self.w(prefix + " ".join(group) + terminator)
        self.w("      retain " + " ".join(ROW_META_NUM) + " .;")
        for row in self.rows:
            self.blank()
            label = row["row_text"] or "(no label)"
            self.w(f"      *** block {row['block_num']}: {_comment_safe(label)} ***;")
            assigns = [f"block_num={row['block_num']}"]
            for name in ROW_META_NUM[1:]:
                value = row.get(name)
                assigns.append(f"{name}={'.' if value is None else value}")
            for name, _size in ROW_META_CHAR:
                assigns.append(f"{name}={q(row.get(name, ''))}")
            for chunk in _chunk(assigns, 2):
                self.w("      " + " ".join(f"{a};" for a in chunk))
            self.w("      output;")
        self.w("   run;")
        self.blank()

    def _bign_calls(self) -> None:
        denominators = self.r["denominators"]
        dataset = self._denominator_dataset()
        self.w(*banner("DENOMINATORS (Row_BIGN_Where)"))
        if not denominators:
            self.w("   *** No Row_BIGN_Where condition was supplied, so a single")
            self.w("   *** unfiltered denominator is used. ***;")
            self.w(f"   %JM_BIGN(JM_INDSN={dataset},JM_CNTVAR=usubjid,JM_TRTVARN=trtn,")
            self.w("            JM_TRTFMT=trt,JM_BIGN_WHERE=,JM_SUFFIX=1"
                   + self._subgrp_arg() + ");")
            self.blank()
            return
        for entry in denominators:
            self.w(f"   *** jm_bign{entry['nbign_ord']}: {_comment_safe(entry['where'])} ***;")
            self.w(f"   %JM_BIGN(JM_INDSN={dataset},JM_CNTVAR=usubjid,JM_TRTVARN=trtn,")
            self.w(f"            JM_TRTFMT=trt,JM_BIGN_WHERE=%bquote({entry['where']}),")
            self.w(f"            JM_SUFFIX={entry['nbign_ord']}"
                   + self._subgrp_arg() + ");")
            self.blank()

    def _subgrp_arg(self) -> str:
        return f",JM_SUBGRP={self.subgrp_var}" if self.subgrp_var else ""

    def _analysis_calls(self) -> None:
        if self.event_counts and self.event_count_var == "evntcnt":
            self.w("   *** Event counting needs a per-record counter on TARGET ***;")
            self.w("   data target;")
            self.w("      set target;")
            self.w("      evntcnt=_n_;")
            self.w("   run;")
            self.blank()

        if self.has_count:
            self.w(*banner("COUNT ROWS (Row_Summary = count)"))
            for row in self.count_rows:
                self._count_call(row)

        if self.has_summ:
            self.w(*banner("SUMMARY ROWS (Row_Summary = summ)"))
            for row in self.summ_rows:
                self._sum_call(row)

    def _row_input_dataset(self, row: dict) -> str:
        wanted = S.as_text(row.get("row_var_dsin")).strip()
        if not wanted or wanted.lower() == "target":
            return "target"
        for name in self.r["tab_datasets"]:
            if name.lower() == wanted.lower():
                return name
        raise GenerationError(
            f"Generation error: Row_Var_Dsin={wanted} in row block "
            f"{100 + row['block_num']} is not one of Tab_Datasets.")

    def _by_var_formats(self) -> dict[str, str]:
        variables = sas_varlist(self.r.get("tab_by_var", ""))
        formats = S.as_text(self.r.get("tab_by_varfmt")).split()
        return {variable.lower(): fmt_ref(fmt) for variable, fmt in
                zip(variables, formats) if fmt not in ("", ".")}

    def _row_by_format(self, row: dict) -> str:
        explicit = fmt_ref(row.get("row_byfmt"))
        if explicit:
            return explicit
        variables = sas_varlist(row.get("row_byvar", ""))
        if len(variables) == 1:
            return self._by_var_formats().get(variables[0].lower(), "")
        return ""

    def _count_call(self, row: dict) -> None:
        block = 100 + row["block_num"]
        bign = f"jm_bign{row['nbign_ord']}" if row["nbign_ord"] else "jm_bign1"
        fmt = fmt_ref(row["row_fmt"]).upper()
        byfmt = self._row_by_format(row)
        self.w(f"   *** block {block}: {_comment_safe(row['row_label'])} ***;")
        self.w(f"   %JM_AVAL_COUNT(JM_INDSN={self._row_input_dataset(row)},")
        self.w(f"      JM_AVAL_LABEL=%bquote({_macro_arg_safe(row['row_label'])}),")
        self.w(f"      JM_VAR={row['row_var']},")
        self.w(f"      JM_SECONDARY_WHERE={row['row_where']},")
        self.w(f"      JM_FMT={fmt},")
        self.w(f"      JM_BIGN={bign},")
        self.w("      JM_TRTVARN=trtn,")
        self.w(f"      JM_BYVAR={self._analysis_byvars(row)},")
        self.w(f"      JM_BYVARFMT={byfmt},")
        self.w(f"      JM_BLOCK={block},")
        self.w(f"      JM_CNTVAR={row['row_count_var'] or 'usubjid'},")
        decimal = row["row_decimal"] if row["row_decimal"] is not None else 1
        self.w(f"      JM_SIGD={decimal},")
        self.w(f"      JM_SHOW_PERCENT={row['row_pct'] or 'Y'});")
        self.blank()
        if self._needs_event_count_shadow(row):
            self._event_count_call(row, block, bign, fmt, byfmt)

    def _event_count_call(self, row, block, bign, fmt, byfmt) -> None:
        shadow = block + self.profile["display"]["event_block_offset"]
        self.w(f"   *** Event count for block {block}, reported as [n] beside the")
        self.w("   *** subject count ***;")
        self.w(f"   %JM_AVAL_COUNT(JM_INDSN={self._row_input_dataset(row)},")
        self.w(f"      JM_AVAL_LABEL=Event_count{row['block_num']},")
        self.w(f"      JM_VAR={row['row_var']},")
        self.w(f"      JM_SECONDARY_WHERE={row['row_where']},")
        self.w(f"      JM_FMT={fmt},")
        self.w(f"      JM_BIGN={bign},")
        self.w("      JM_TRTVARN=trtn,")
        self.w(f"      JM_BYVAR={self._analysis_byvars(row)},")
        self.w(f"      JM_BYVARFMT={byfmt},")
        self.w(f"      JM_BLOCK={shadow},")
        self.w(f"      JM_CNTVAR={self.event_count_var},")
        decimal = row["row_decimal"] if row["row_decimal"] is not None else 1
        self.w(f"      JM_SIGD={decimal},")
        self.w(f"      JM_SHOW_PERCENT={row['row_pct'] or 'Y'});")
        self.blank()
        self.w("   proc sql;")
        self.w(f"      create table __jm_aval_count{block} as")
        self.w("      select a.*,")
        event_fmt = S.as_text(self.profile["display"]["event_count_format"])
        before, after = event_fmt.split("{n}", 1)
        self.w(f"             {q(before)}||strip(put(b.jm_aval_count,best.))||{q(after)} as evntcntC")
        self.w(f"      from jm_aval_count{block} as a")
        self.w(f"           left join jm_aval_count{shadow} as b")
        self.w("        on a.jm_aval_namen=b.jm_aval_namen;")
        self.w("   quit;")
        self.blank()
        self.w(f"   data __jm_aval_count{block};")
        self.w(f"      set __jm_aval_count{block};")
        self.w("      jm_aval_countc=strip(jm_aval_countc)||' '||strip(evntcntC);")
        self.w("   run;")
        self.blank()
        self.w("   proc datasets lib=work memtype=data nolist;")
        self.w(f"      delete jm_aval_count{shadow} jm_aval_count{block};")
        self.w(f"      change __jm_aval_count{block}=jm_aval_count{block};")
        self.w("   quit;")
        self.blank()

    def _sum_call(self, row: dict) -> None:
        block = 100 + row["block_num"]
        byfmt = self._row_by_format(row)
        decimal = row["row_decimal"] if row["row_decimal"] is not None else 0
        self.w(f"   *** block {block}: {_comment_safe(row['row_label'])} ***;")
        self.w(f"   %JM_AVAL_SUM(JM_INDSN={self._row_input_dataset(row)},")
        self.w(f"      JM_AVAL_LABEL=%bquote({_macro_arg_safe(row['row_label'])}),")
        self.w(f"      JM_VAR={row['row_var']},")
        self.w(f"      JM_SECONDARY_WHERE={row['row_where']},")
        bign = f"jm_bign{row['nbign_ord']}" if row["nbign_ord"] else "jm_bign1"
        self.w(f"      JM_BIGN={bign},")
        self.w("      JM_TRTVARN=trtn,")
        self.w(f"      JM_BYVAR={self._analysis_byvars(row)},")
        self.w(f"      JM_BYVARFMT={byfmt},")
        self.w(f"      JM_BLOCK={block},")
        self.w(f"      JM_SIGD={decimal});")
        self.blank()

    def _desc_column_label(self, row: dict, index: int) -> str:
        explicit = S.as_text(row.get("row_col_label")).strip()
        if explicit:
            return explicit
        text = (row.get("row_text") or row.get("row_label") or "").lower()
        variable = (row.get("row_var") or "").lower()
        if variable == "aval" or "observed" in text or "absolute" in text:
            return "Actual"
        if variable == "chg" or "change from baseline" in text:
            return "Change"
        if variable == "pchg" or "percent change" in text:
            return "Percent Change"
        return row.get("row_text") or f"Column {index}"

    def _desc_param_visit_column_groups(self) -> None:
        if not self.desc_columns:
            return
        first_block = 100 + self.summ_rows[0]["block_num"]
        first_label = self.summ_rows[0]["row_label"] or self.summ_rows[0]["row_text"]
        labels = [
            self._desc_column_label(row, index)
            for index, row in enumerate(self.summ_rows, start=1)
        ]
        sources = [
            f"jm_Aval_sum{100 + row['block_num']}(in=__src{index})"
            for index, row in enumerate(self.summ_rows, start=1)
        ]
        self.w(*banner("PARAMETER/VISIT COLUMN GROUPS"))
        self.w("   *** Recombine descriptive summary blocks into separate")
        self.w("   *** treatment-column groups, preserving the template offsets. ***;")
        self.w("   data jm_aval_sum1;")
        self.w("      set " + " ".join(sources) + ";")
        self.w(f"      jm_block={q(str(first_block))};")
        self.w(f"      jm_aval_label={q(first_label)};")
        self.w(f"      jm_aval_namec={q(first_label)};")
        for index in range(2, len(self.summ_rows) + 1):
            offset = (index - 1) / 10
            self.w(f"      if __src{index} then jm_trtvarn=jm_trtvarn+{offset:.1f};")
        self.w("      drop __src:;")
        self.w("   run;")
        self.blank()
        self.w("   proc datasets lib=work memtype=data noprint;")
        self.w("      delete " + " ".join(
            f"jm_Aval_sum{100 + row['block_num']}" for row in self.summ_rows
        ) + ";")
        self.w("   run;")
        self.w("   quit;")
        self.blank()

        self._desc_span_header(len(self.summ_rows))

        bign_sources = [
            f"jm_bign1(in=__bign_src{index})"
            for index in range(1, len(self.summ_rows) + 1)
        ]
        self.w("   data jm_bign1;")
        self.w("      set " + " ".join(bign_sources) + ";")
        for index, label in enumerate(labels, start=1):
            if index == 1:
                self.w(f"      if __bign_src{index} then jm_aval_bign_label={q(label)};")
                continue
            offset = (index - 1) / 10
            self.w(f"      if __bign_src{index} then do;")
            self.w(f"         jm_trtvarn=jm_trtvarn+{offset:.1f};")
            self.w(f"         jm_aval_start=jm_aval_start+{offset:.1f};")
            self.w(f"         trtn=trtn+{offset:.1f};")
            self.w(f"         jm_aval_bign_label={q(label)};")
            self.w("      end;")
        self.w("      trtvar=jm_aval_bign_label;")
        self.w("      drop __bign_src:;")
        self.w("   run;")
        self.blank()
        self.w("   proc sort data=jm_bign1;")
        self.w("      by jm_trtvarn;")
        self.w("   run;")
        self.blank()
        if self.subgrp_var:
            self.w("   data jm_bign1_rpt;")
            self.w("      set jm_bign1;")
            self.w("      output;")
            self.w("      *** Alias key for M_AVAL_REPORT builds that parse TRTN1_1 as 11 ***;")
            self.w("      if jm_trtvarn ne int(jm_trtvarn) then do;")
            self.w("         jm_trtvarn=input(compress(translate(strip(put(jm_trtvarn,best.)),'_','.'),'_'),best.);")
            self.w("         output;")
            self.w("      end;")
            self.w("   run;")
            self.blank()


    def _desc_span_header(self, groups: int) -> None:
        """Treatment spanning header over the per-block stat columns.

        Must run before jm_bign1 is duplicated and relabelled Actual/Change:
        JM_AVAL_BIGN_LABEL still holds 'Treatment |(N=xx)' here. The result
        is a user-defined span list, e.g.
        ('Trt A |(N=69)' trtn1 trtn1_1) ('Total |(N=116)' trtn99 trtn99_1)
        which JM_AVAL_REPORT uses verbatim as the COLUMNS list.
        """
        suffixes = [f"'_{k}'" for k in range(1, groups)]
        outer = S.as_text(self.r.get("tab_span_header")).strip()
        self.w("   proc sort data=jm_bign1;")
        self.w("      by jm_trtvarn;")
        self.w("   run;")
        self.blank()
        self.w("   *** Treatment spanning header over the stat columns. Built")
        self.w("   *** before JM_BIGN1 is relabelled so the (N=xx) text is kept.")
        self.w("   data _null_;")
        self.w("      set jm_bign1 end=__eof;")
        self.w("      where upcase(jm_aval_fmtname) in ('BIGNTRTF','BIGN1_');")
        self.w("      length __span $4000 __vars $400 __base $40;")
        self.w("      retain __span;")
        self.w("      __base='trtn'||strip(put(jm_trtvarn,best.));")
        self.w("      __vars=__base;")
        for suffix in suffixes:
            self.w(f"      __vars=catx(' ',__vars,cats(__base,{suffix}));")
        self.w("      __span=catx(' ',__span,\"('\"||tranwrd(strip(jm_aval_bign_label),\"'\",\"''\")||\"' \"||strip(__vars)||')');")
        if outer:
            self.w(f"      if __eof then __span=\"('\"||{q(outer.replace(chr(39), chr(39)*2))}||\"' \"||strip(__span)||')';")
        self.w("      if __eof then call symputx('_DEFAULT_SPAN_HEAD',__span,'g');")
        self.w("   run;")
        self.blank()

    def _soc_pt_collapse(self) -> None:
        if self.generator_kind != "soc_pt" or not self.max_count_block:
            return
        blocks = self._soc_pt_blocks()
        if not blocks:
            self.warnings.append(
                "A SOC/PT shell needs at least two count blocks to collapse; "
                "the collapse step was skipped.")
            return
        prev, last = blocks
        self.w(*banner("SOC / PT: COLLAPSE THE TERM BLOCK INTO ITS GROUP"))
        self.w(f"   data jm_aval_count{prev};")
        self.w(f"      set jm_aval_count{prev}(in=a) jm_aval_count{last}(in=b);")
        self.w("      grp_ord=jm_block;")
        self.w("      jm_aval_label=strip(jm_aval_namec);")
        self.w("      if b then jm_aval_namec=strip(grpvar);")
        self.w("      jm_aval_namec=strip(jm_aval_namec);")
        self.w(f"      jm_block=strip(put({last},best.));")
        self.w("   run;")
        self.blank()
        self.w("   proc datasets lib=work memtype=data nolist;")
        self.w(f"      delete jm_aval_count{last};")
        self.w("   quit;")
        self.blank()

    # -- no data to report ----------------------------------------------

    NODATA_TEXT = "No data to report"
    # Variables of the one-row no-data dataset that a report break can use.
    NODATA_VARIABLES = ("pageno", "aval_label", "jm_block", "jm_aval_namec")

    def _nodata_guard(self) -> None:
        """Skip transpose, presentation and page breaks when every block is empty.

        JM_AVAL_SUM_TRANS stops with an unresolved CUR_JM_TYPE when its input
        has no rows of the requested JM_TYPE. The hand-written templates test
        for that and print one 'No data to report' row instead.
        """
        if not (self.has_count or self.has_summ):
            return
        self.w(*banner("NO-DATA GUARD"))
        self.w("   *** With no rows in any JM_AVAL_COUNT / JM_AVAL_SUM block there is ***;")
        self.w("   *** nothing to transpose, so one 'No data to report' row is printed. ***;")
        self.w("   %local _tlf_count_rows _tlf_summ_rows _tlf_nodata;")
        self.w("   %let _tlf_count_rows=0;")
        self.w("   %let _tlf_summ_rows=0;")
        self.w("   %let _tlf_nodata=0;")
        self.w("   proc sql noprint;")
        self.w("      select coalesce(sum(nlobs),0) into :_tlf_count_rows trimmed")
        self.w("      from dictionary.tables")
        self.w("      where libname='WORK' and memtype='DATA' and")
        self.w("            index(memname,'JM_AVAL_COUNT')=1;")
        self.w("      select coalesce(sum(nlobs),0) into :_tlf_summ_rows trimmed")
        self.w("      from dictionary.tables")
        self.w("      where libname='WORK' and memtype='DATA' and")
        self.w("            index(memname,'JM_AVAL_SUM')=1;")
        self.w("   quit;")
        self.w("   %if %eval(&_tlf_count_rows. + &_tlf_summ_rows.) eq 0 %then %do;")
        self.w("      %let _tlf_nodata=1;")
        self.w("      %goto tlf_nodata;")
        self.w("   %end;")
        if self.has_count and self.has_summ:
            self.w("   %if &_tlf_count_rows. eq 0 or &_tlf_summ_rows. eq 0 %then %do;")
            self.w("      %put %str(ER)ROR: [TLF Studio] %jm_get_pgmname has count rows=&_tlf_count_rows. and summary rows=&_tlf_summ_rows.. One row type is empty, which M_AVAL_SUM_TRANS cannot transpose. No report was produced.;")
            self.w("      %return;")
            self.w("   %end;")
        self.blank()

    def _nodata_branch(self) -> None:
        if not (self.has_count or self.has_summ):
            return
        text = q(self.NODATA_TEXT)
        self.w("   %goto tlf_report;")
        self.blank()
        self.w("   %tlf_nodata:")
        self.w(*banner("NO DATA TO REPORT"))
        self.w("   *PROC TEMPLATE CODE FOR STYLE ELEMENT;")
        self.w(f"   %JM_TEMPLATES(JM_POINTSIZE={self.profile['style']['pointsize']} );")
        self.blank()
        self.w("   %local _tlf_trtimp;")
        self.w("   data _null_;")
        self.w("      set jm_bign1 end=eos;")
        self.w("      length trttxt $2000;")
        self.w("      retain trttxt;")
        self.w("      if jm_trtvarn ne . and")
        self.w("         not index(trttxt,cats('trtn',put(jm_trtvarn,best.),'=')) then")
        self.w("         trttxt=catx(' ',trttxt,cats('trtn',put(jm_trtvarn,best.),\"='';\"));")
        self.w("      if eos then call symputx('_tlf_trtimp',trttxt,'l');")
        self.w("   run;")
        self.blank()
        target = "_tlf_nodata" if self.subgrp_var else "jm_aval_allreport1"
        self.w(f"   data {target};")
        self.w("      length jm_aval_namec jm_aval_label $700 jm_block $10 _type_ $8;")
        self.w("      _type_='FREQ';")
        self.w(f"      jm_aval_namec={text};")
        self.w(f"      jm_aval_label={text};")
        self.w("      jm_block='100';")
        self.w("      jm_aval_countc='';")
        self.w("      pageno=1;")
        self.w("      &_tlf_trtimp.")
        self.w("   run;")
        if self.subgrp_var:
            self.blank()
            self.w("   proc sql noprint;")
            self.w("      create table jm_aval_allreport1 as")
            self.w("      select a.*,b.*")
            self.w(f"      from (select distinct {self.subgrp_var} from jm_bign1) as a,")
            self.w("           _tlf_nodata as b;")
            self.w("   quit;")
        self.blank()
        self.w("   %tlf_report:")
        self.blank()

    def _alldata(self) -> None:
        self.w("   *PROC TEMPLATE CODE FOR STYLE ELEMENT;")
        self.w(f"   %JM_TEMPLATES(JM_POINTSIZE={self.profile['style']['pointsize']} );")
        self.blank()
        self.w(*banner("SET THE DATASETS"))
        self.w("   %JM_AVAL_ALLDATA(JM_OUTDSN=JM_AVAL_ALLDATA1);")
        self.blank()
        self.w("   %jm_utl_varcheck(jm_inds=jm_aval_alldata1,jm_vartochk=grpvar);")
        self.w("   %jm_utl_varcheck(jm_inds=jm_aval_alldata1,jm_vartochk=grp_ord);")
        self.blank()
        if self.is_ae_max:
            pair = self._hierarchy_pair(self.count_rows)
            group_var = S.as_text(pair[0].get("row_var")).lower() if pair else "aebodsys"
            term_var = S.as_text(pair[1].get("row_var")).lower() if pair else "aedecod"
            overall_label = S.as_text(self.count_rows[0].get("row_label")) if self.count_rows else "Number of Subjects"
            self.w("   data jm_aval_alldata1;")
            self.w("      set jm_aval_alldata1;")
            self.w("      grp_ord=jm_block;")
            self.w("      jm_aval_namec=strip(jm_aval_namec);")
            self.w(f"      if jm_aval_label=:{q(overall_label)} and")
            self.w("         strip(jm_aval_namec) ne strip(jm_aval_label)")
            self.w("         then jm_aval_namec=jm_aval_label;")
            self.w(f"      if {term_var} ne '' and strip(jm_aval_namec) ne strip({term_var})")
            self.w(f"         then jm_aval_namec={term_var};")
            self.w(f"      if {group_var} ne '' then jm_aval_label=strip({group_var});")
            self.w("   run;")
            self.blank()
        self.w("   %if &grpvar_exist. gt 0 and &grp_ord_exist. eq 0 %then %do;")
        self.w("      data jm_aval_alldata1;")
        self.w("         set jm_aval_alldata1;")
        self.w("         grp_ord=jm_block;")
        self.w("      run;")
        self.w("   %end;")
        self.blank()

    def _transpose(self) -> None:
        self.w(*banner("TRANSPOSE"))
        if self.has_summ:
            byvars = " ".join(self._transpose_byvars(self.summ_rows))
            self.w("   %JM_AVAL_SUM_TRANS(")
            self.w("      JM_AVAL_INPUT=jm_aval_alldata1(where=(JM_TYPE='SUMMARY')),")
            self.w("      JM_AVAL_OUTPUT=JM_AVAL_TRANS1,")
            self.w(f"      JM_TRANS_BY={byvars},")
            self.w(f"      JM_TRANS_VAR={self.profile['summary']['trans_vars']},")
            self.w("      JM_TRANS_ID=JM_TRTVARN);")
            self.blank()
        if self.has_count:
            byvars = " ".join(self._transpose_byvars(self.count_rows))
            self.w("   %JM_AVAL_SUM_TRANS(")
            self.w("      JM_AVAL_INPUT=jm_aval_alldata1(where=(JM_TYPE='COUNT')),")
            self.w("      JM_AVAL_OUTPUT=JM_AVAL_TRANS2,")
            self.w(f"      JM_TRANS_BY={byvars},")
            self.w("      JM_TRANS_VAR=COLVAL,")
            self.w("      JM_TRANS_ID=JM_TRTVARN);")
            self.blank()

    # -- presentation: the port of %update_trans --------------------------

    def _baseline_avisitn(self) -> str | None:
        explicit = S.as_text(self.r.get("tab_baseline_visitn")).strip()
        if explicit:
            return explicit
        for row in self.summ_rows:
            match = re.search(r"\bavisitn\s+ne\s+([0-9.]+)",
                              row.get("row_where", ""), re.I)
            if match:
                return match.group(1)
        return None

    def _desc_page_by_vars(self) -> list[str]:
        explicit = sas_varlist(self.r.get("tab_page_by_var", ""))
        if explicit:
            return explicit
        available = set(self._ordered_byvars(self.summ_rows))
        return [name for name in ("paramn", "paramcd", "param")
                if name in available]

    def _desc_treatment_values(self) -> list[int]:
        values: list[int] = []
        seen: set[int] = set()
        terms = [S.as_text(self.r.get("tab_trtn")), "trtn"]
        texts = list(self.r.get("tab_pop_effective") or [])
        pattern = r"\b({})\s+in\s*\(([^)]*)\)".format(
            "|".join(re.escape(term) for term in terms if term)
        )
        for text in texts:
            for match in re.finditer(pattern, text, re.I):
                for number in re.findall(r"-?\d+", match.group(2)):
                    value = int(number)
                    if value not in seen:
                        seen.add(value)
                        values.append(value)
        total_value = self.profile["treatment"]["total_value"]
        if self.r.get("tab_total_trt") == "Y" and total_value not in seen:
            values.append(total_value)
        return values or [1, 2, total_value]

    def _desc_param_visit_presentation(self) -> None:
        byvars = self._ordered_byvars(self.summ_rows)
        byset = {item.lower() for item in byvars}
        standard = ["JM_BLOCK", "JM_AVAL_LABEL", "JM_AVAL_NAMEN",
                    "JM_AVAL_NAMEC"]
        sort_terms = byvars + standard
        baseline = self._baseline_avisitn()
        has_period = "aperiod" in byset and "aperiodc" in byset
        has_visit = "avisitn" in byset and "avisit" in byset
        page_size = self.r.get("tab_page_size") or 13
        desc = self.profile["desc"]
        visits_per_page = max(1, min(desc["max_visits_per_page"],
                                     (int(page_size) - 1) // desc["lines_per_visit"]))
        indent = desc["indent_with_period"] if has_period else desc["indent_without_period"]

        self.w(*banner("PARAMETER/VISIT PRESENTATION"))
        self.w("   data jm_aval_trans1;")
        self.w("      set jm_aval_trans1;")
        self.w(*_statsf_rank_lines("      "))
        if has_visit:
            self.w("      o_avisitn=avisitn;")
            self.w("      o_avisit=avisit;")
            prefix = "         " if baseline is not None else "      "
            if baseline is not None:
                self.w(f"      if avisitn ne {baseline} then do;")
            self.w(prefix + "avisitn=avisitn+((input(jm_block,best.)-100)/10);")
            later = [f"'{100 + row['block_num']}'" for row in self.summ_rows[1:]]
            if later:
                self.w(prefix + f"if jm_block in({','.join(later)}) then")
                self.w(prefix + "   avisit=strip(avisit)||': '||strip(jm_aval_label);")
            if baseline is not None:
                self.w("      end;")
        self.w("   run;")
        self.blank()

        self.w("   proc sort data=jm_aval_trans1;")
        self.w(*_by_statement(sort_terms))
        self.w("   run;")
        self.blank()
        self.w("   data jm_aval_trans2;")
        self.w("      set jm_aval_trans1;")
        self.w(*_by_statement(sort_terms))
        self.w(f"      jm_aval_namec='^{{nbspace {indent}}}'||strip(jm_aval_namec);")
        if has_visit:
            self.w("      if last.avisitn then")
            self.w(f"         jm_aval_namec=strip(jm_aval_namec)||{q(self.profile['layout']['group_spacing'])};")
        self.w("      output;")
        if has_period:
            self.blank()
            self.w("      if first.aperiod then do;")
            self.w("         jm_aval_namen=0;")
            self.w("         jm_aval_namec=strip(aperiodc);")
            self.w("         addrec='Y';")
            self.w("         output;")
            self.w("      end;")
        if has_visit:
            self.blank()
            self.w("      if first.avisitn then do;")
            self.w("         jm_aval_namen=0.5;")
            self.w(f"         jm_aval_namec='^{{nbspace {max(indent - 2, 0)}}}'||strip(avisit);")
            self.w("         addrec='Y';")
            self.w("         output;")
            self.w("      end;")
        self.w("   run;")
        self.blank()

        self.w("   proc sort data=jm_aval_trans2;")
        self.w(*_by_statement(sort_terms))
        self.w("   run;")
        self.blank()
        self.w("   data jm_aval_trans3;")
        self.w("      set jm_aval_trans2;")
        self.w(*_by_statement(sort_terms))
        self.w("      array myarr{*} $ trtn:;")
        self.w("      do i=1 to dim(myarr);")
        self.w("         if addrec='Y' then myarr(i)='';")
        self.w("      end;")
        self.w("      oldjm_block=jm_block;")
        if has_period:
            self.w("      jm_block=strip(put(aperiod,z3.));")
            self.w("      jm_aval_label=strip(aperiodc);")
        elif has_visit:
            self.w("      jm_block=strip(put(avisitn,z4.));")
            self.w("      jm_aval_label=strip(avisit);")
        self.w("      drop i;")
        self.w("   run;")
        self.blank()

        if has_visit:
            page_key = self._desc_page_by_vars()[0]
            select_vars = [page_key]
            order_vars = [page_key]
            by_vars = [page_key]
            join_terms = [f"a.{page_key}=b.{page_key}"]
            if has_period:
                select_vars.append("aperiod")
                order_vars.append("aperiod")
                by_vars.append("aperiod")
                join_terms.append("a.aperiod=b.aperiod")
            select_vars.extend(["avisitn", "avisit"])
            order_vars.append("avisitn")
            by_vars.append("avisitn")
            join_terms.append("a.avisitn=b.avisitn")
            self.w("   proc sql noprint;")
            self.w("      create table avisit_ord as")
            self.w("      select distinct " + ", ".join(select_vars))
            self.w("      from jm_aval_trans3")
            if baseline is not None:
                self.w(f"      where avisitn ne {baseline}")
            self.w("      order by " + ", ".join(order_vars) + ";")
            self.w("   quit;")
            self.blank()
            self.w("   data avisit_ord;")
            self.w("      set avisit_ord;")
            self.w(*_by_statement(by_vars))
            self.w("      retain param_ord 0 avisit_ord 0;")
            self.w(f"      if first.{page_key} then param_ord+1;")
            self.w(f"      if first.{page_key} then avisit_ord=0;")
            self.w("      avisit_ord=avisit_ord+1;")
            self.w("   run;")
            self.blank()
            self.w("   data avisit_ord;")
            self.w("      set avisit_ord;")
            self.w(f"      avisit_ord1=param_ord+ceil(avisit_ord/{visits_per_page})/10;")
            self.w("      drop avisit_ord;")
            self.w("      rename avisit_ord1=avisit_ord;")
            self.w("   run;")
            self.blank()
            self.w("   proc sql noprint;")
            self.w("      create table jm_aval_trans4 as")
            self.w("      select a.*,b.avisit_ord")
            self.w("      from jm_aval_trans3 as a left join avisit_ord as b")
            self.w("        on " + " and ".join(join_terms) + ";")
            self.w("   quit;")
            self.blank()
        else:
            self.w("   data jm_aval_trans4;")
            self.w("      set jm_aval_trans3;")
            self.w("      avisit_ord=1;")
            self.w("   run;")
            self.blank()

    def _presentation(self) -> None:
        if self.generator_kind == "desc_param_visit":
            self._desc_param_visit_presentation()
            return
        self.w(*banner("INDENTATION, LABELS AND SORTING (from Row_Parameters)"))
        self.w("   *** Ported from %update_trans in m_read_tlf_meta.sas. The")
        self.w("   *** shell-template branches are already resolved, so only the")
        self.w("   *** logic this report needs is emitted. ***;")
        self.w("   %macro tlf_update_trans(trans_dsin=,keep_summary=);")
        self.blank()
        self._presentation_recnum()
        self._presentation_merge()
        self._presentation_indent()
        self._presentation_sort()
        self.w("   %mend tlf_update_trans;")
        self.blank()
        if self.has_summ:
            self.w("   %tlf_update_trans(trans_dsin=JM_AVAL_TRANS1,keep_summary=summ);")
        if self.has_count:
            self.w("   %tlf_update_trans(trans_dsin=JM_AVAL_TRANS2,keep_summary=count);")
        self.blank()

    def _presentation_recnum(self) -> None:
        self.w("      data &trans_dsin.;")
        self.w("         set &trans_dsin.;")
        self.w("         rec_num=_n_;")
        relabel = self.profile["summary"]["relabel"]
        self.w("         if _name_=:'JM_N' and jm_aval_namec='N' then")
        self.w(f"            jm_aval_namec={q(relabel['N:N'])};")
        self.w("         else if _name_=:'JM_MEANSTD' and jm_aval_namec='Mean SD' then")
        self.w(f"            jm_aval_namec={q(relabel['MEANSTD:Mean SD'])};")
        if (self.has_summ and self.profile["summary"]["q1q3_above_range"]
                and _range_precedes_q1q3(self.profile["summary"]["trans_vars"])):
            self.w("         *** Q1/Q3 is reported above min/max ***;")
            self.w("         if _name_='JM_RANGEC' then rec_num=rec_num+1;")
            self.w("         else if _name_='JM_Q1C_Q3C' then rec_num=rec_num-1;")
        self.w("         block_num=input(jm_block,best.)-100;")
        blocks = self._soc_pt_blocks()
        if blocks:
            group, term = blocks
            self.w(f"         if jm_block=strip(put({term},best.)) and")
            self.w("            strip(jm_aval_namec)=strip(jm_aval_label)")
            if self.grpvar_used:
                self.w("            and jm_block ne grp_ord")
            self.w(f"            then block_num=input(jm_block,best.)-{100 + term - group};")
        self.w("      run;")
        self.blank()

    def _presentation_merge(self) -> None:
        self.w("      proc sort data=&trans_dsin.; by block_num jm_block rec_num; run;")
        self.w("      proc sort data=row_meta;    by block_num;                   run;")
        self.blank()
        self.w("      data &trans_dsin.;")
        self.w("         *** $700 matches M_PGBRK, avoiding 'Multiple lengths' ***;")
        self.w("         length jm_aval_namec jm_aval_label $700;")
        self.w("         merge &trans_dsin. row_meta;")
        self.w("         by block_num;")
        self.w("         fmt_ord=.;")
        self.w("         if lowcase(row_summary) ne \"&keep_summary.\" and")
        self.w("            row_summary ne '' then delete;")
        self.blank()
        self.w("         if row_label_line='Y' and row_text ne jm_aval_label and")
        self.w("            row_byvar eq '' then jm_aval_label=row_text;")
        self.blank()
        self.w("         *** A by-format row carries its group index in the label ***;")
        self.w("         if row_label_line ne 'Y' and row_text eq '' and")
        self.w("            row_byfmt ne '' then do;")
        self.w("            block_num=input(scan(jm_aval_namec,1,':'),best.);")
        self.w("            jm_block=strip(put(input(jm_block,best.)+block_num,best.));")
        self.w("         end;")
        self.blank()
        self.w("         if row_var eq '' or (row_var ne '' and jm_aval_label eq '')")
        self.w("            then do;")
        self.w("            jm_block=strip(put(100+block_num,best.));")
        self.w("            jm_aval_label=strip(row_text);")
        self.w("            jm_aval_namec=jm_aval_label;")
        self.w("         end;")
        self.blank()
        kind = self.generator_kind
        if kind == "soc_pt":
            groups, terms = self._soc_pt_levels()
            keep = sorted(var for var in groups | terms
                          if any(S.as_text(row.get("row_var")).lower() == var
                                 and self._value_label(row)[0] == "VALUE"
                                 for row in self.count_rows))
            names = ",".join(f"'{name}'" for name in keep) or "''"
            self.w("         *** SOC_PT: the grouping and term rows print their own")
            self.w("         *** value; every other row prints its Row_Text ***;")
            self.w("         if row_label_line ne 'Y' and")
            self.w(f"            lowcase(row_var) not in ({names})")
            self.w("            then jm_aval_namec=jm_aval_label;")
        elif kind == "pt_only":
            self.w("         *** PT_ONLY: the term becomes the row label ***;")
            self.w("         if row_label_line ne 'Y' and")
            names = ",".join(q(var) for var in self._value_vars()) or "''"
            self.w(f"            lowcase(row_var) in ({names})")
            self.w("            then jm_aval_label=strip(jm_aval_namec);")
        elif kind == "ae_soc_pt_max":
            self.w("         *** AE max: the term level is grouped through Row_Byvar ***;")
            self.w("         if row_label_line ne 'Y' and")
            names = ",".join(q(var) for var in self._value_vars()) or "''"
            self.w(f"            lowcase(row_byvar) in ({names})")
            self.w("            then jm_aval_label=strip(jm_aval_label);")
        else:
            if self.term_vars:
                names = ",".join(f"'{name}'" for name in self.term_vars)
                self.w("         *** Dictionary-coded rows print the coded value (e.g.")
                self.w("         *** AEDECOD); Row_Text stays the block label only ***;")
                self.w("         if row_label_line ne 'Y' and row_text ne '' and")
                self.w(f"            lowcase(row_var) not in ({names}) then")
                self.w("            jm_aval_namec=jm_aval_label;")
            else:
                self.w("         if row_label_line ne 'Y' and row_text ne '' then")
                self.w("            jm_aval_namec=jm_aval_label;")
            if self.grpvar_used:
                self.w("         else if row_label_line ne 'Y' and row_text eq '' and")
                self.w("                 row_byvar ne '' then do;")
                self.w("            if row_byfmt ne '' then")
                self.w("               jm_aval_label=strip(scan(jm_aval_namec,2,':'));")
                self.w("            jm_aval_namec=grpvar;")
                self.w("            row_block=block_num;")
                self.w("         end;")
        self.blank()
        self.w("         *** Blank cells count as zero; Row_PCT=N drops the percent;")
        self.w("         *** Row_Total_Only keeps the total column only ***;")
        self.w("         array mytrtarr{*} $ trtn:;")
        self.w("         do i=1 to dim(mytrtarr);")
        self.w("            if row_var ne '' and mytrtarr(i)='' then mytrtarr(i)='0';")
        self.w("            if row_pct='N' then")
        self.w("               mytrtarr(i)=strip(scan(mytrtarr(i),1,'('));")
        self.w("            if row_total_only='Y' and")
        self.w("               lowcase(vname(mytrtarr(i))) ne 'trtn99' then do;")
        self.w("               mytrtarr(i)='';")
        self.w("               _name_=' ';")
        self.w("               _type_=' ';")
        self.w("            end;")
        self.w("         end;")
        self.blank()
        if not self.is_ae_max:
            self.w("         *** Formatted rows arrive as '<order>: <label>' ***;")
            self.w("         *** ?? keeps a label without the prefix from raising ***;")
            self.w("         *** 'Invalid argument to function INPUT' ***;")
            self.w("         if row_fmt ne '' then do;")
            self.w("            jm_aval_namen=input(strip(scan(compbl(jm_aval_namec),1,':')),?? best.);")
            self.w("            if index(jm_aval_namec,':') then")
            self.w("               jm_aval_namec=strip(scan(compbl(jm_aval_namec),2,':'));")
            self.w("         end;")
            self.blank()
            self.w("         *** M_AVAL_SUM_TRANS sorted the labels as text, so ***;")
            self.w("         *** '10:' lands before '2:'. FMT_ORD restores the ***;")
            self.w("         *** format order for plain formatted blocks ***;")
            self.w("         if row_fmt ne '' and row_byvar eq '' then")
            self.w("            fmt_ord=jm_aval_namen;")
        self.w("         drop i;")
        self.w("      run;")
        self.blank()

    def _presentation_indent(self) -> None:
        self.w("      proc sort data=&trans_dsin.; by block_num fmt_ord rec_num; run;")
        self.blank()
        self.w("      data &trans_dsin.;")
        self.w("         set &trans_dsin.;")
        self.w("         by block_num;")
        self.w("         *** Renumber so the format order carries into rec_num ***;")
        self.w("         rec_num=_n_;")
        self.w("         jm_aval_namen=rec_num;")
        self.blank()
        self.w("         *** Row_Indent is spaces; a label line sits two further in ***;")
        if self.soc_pt_order:
            term = self._soc_pt_blocks()[1]
            self.w(f"         *** SOC/PT term rows (grp_ord={term}) are indented in the")
            self.w("         *** SOC / PT hierarchy step, from grp_ord ***;")
            self.w("         if row_indent gt 0 and row_label_line ne 'Y' and")
            self.w(f"            grp_ord ne '{term}' then")
        else:
            self.w("         if row_indent gt 0 and row_label_line ne 'Y' then")
        self.w("            jm_aval_namec='^{nbspace '||strip(put(row_indent,best.))||'}'")
        self.w("                          ||strip(jm_aval_namec);")
        self.w("         else if row_indent gt 0 and row_label_line eq 'Y' then")
        extra = self.profile["layout"]["label_line_extra_indent"]
        self.w(f"            jm_aval_namec='^{{nbspace '||strip(put(row_indent+{extra},best.))||'}}'")
        self.w("                          ||strip(jm_aval_namec);")
        self.w("         else if row_indent in (.,0) and row_label_line eq 'Y' and")
        # Value lists sit under their heading like formatted categories do:
        # Row_Var grouped by itself (C-SSRS), or a plain count under a label
        # line (screen-failure reasons, cause of death).
        self_grouped = any(V.is_self_grouped_list(x) for x in self.count_rows)
        plain_list = any(V.is_label_line_value_list(x) for x in self.count_rows)
        if not (self_grouped or plain_list):
            self.w("                 (lowcase(row_summary) eq 'summ' or row_fmt ne '') and")
        else:
            self.w("                 (lowcase(row_summary) eq 'summ' or row_fmt ne '' or")
            extra = []
            if self_grouped:
                extra.append("lowcase(row_byvar) eq lowcase(row_var)")
            if plain_list:
                extra.append("(lowcase(row_summary) eq 'count' and "
                             "row_byvar eq '' and row_fmt eq '')")
            for n, item in enumerate(extra):
                tail = " or" if n < len(extra) - 1 else ") and"
                self.w("                  " + item + tail)
        self.w("                 row_var ne '' then")
        fmt_indent = self.profile["layout"]["fmt_label_indent"]
        self.w(f"            jm_aval_namec='^{{nbspace {fmt_indent}}}'||strip(jm_aval_namec);")
        self.w("         output;")
        self.blank()
        self.w("         *** A label line also emits its own heading row ***;")
        self.w("         array mytrtarr{*} $ trtn:;")
        self.w("         if first.block_num and row_var ne '' and")
        self.w("            (row_label_line='Y' or")
        self.w("             (row_byvar ne '' and row_var ne row_byvar and row_text eq ''))")
        self.w("            then do;")
        self.w("            jm_aval_namen=0;")
        self.w("            rec_num=0;")
        self.w("            jm_aval_namec=jm_aval_label;")
        self.w("            if row_indent gt 0 and row_label_line eq 'Y' then")
        self.w("               jm_aval_namec='^{nbspace '||strip(put(row_indent,best.))||'}'")
        self.w("                             ||strip(jm_aval_namec);")
        self.w("            do i=1 to dim(mytrtarr);")
        self.w("               mytrtarr(i)='';")
        self.w("               _name_=' ';")
        self.w("               _type_=' ';")
        self.w("            end;")
        self.w("            output;")
        self.w("         end;")
        self.w("         drop i fmt_ord;")
        self.w("      run;")
        self.blank()

    def _presentation_sort(self) -> None:
        kind = self.generator_kind
        grp = " grpvar" if self.grpvar_used else ""
        hierarchical = kind in ("soc_pt", "pt_only", "ae_soc_pt_max")
        if not hierarchical:
            if self.term_vars and self.r["tab_sort_ord"] == "FREQ":
                self._generic_term_freq_sort()
                return
            self.w("      proc sort data=&trans_dsin.;")
            self.w("         by row_block block_num jm_block rec_num jm_aval_namen;")
            self.w("      run;")
            self.blank()
            return

        if kind == "soc_pt" and self.soc_pt_order:
            self.w("      *** SOC_PT: the group -> term order and Tab_Sort_Ord are")
            self.w("      *** applied after this macro, in the SOC / PT hierarchy")
            self.w("      *** step, which also renumbers JM_AVAL_NAMEN ***;")
            self.w("      proc sort data=&trans_dsin.;")
            self.w("         by jm_block jm_aval_label row_block block_num rec_num")
            self.w("            jm_aval_namen;")
            self.w("      run;")
            self.blank()
            return

        if self.r["tab_sort_ord"] != "FREQ":
            self.w("      *** Tab_Sort_Ord is blank or ALPHA: sort by label ***;")
            self.w("      proc sort data=&trans_dsin.;")
            self.w(f"         by jm_block jm_aval_label row_block block_num{grp}")
            self.w("            rec_num jm_aval_namen;")
            self.w("      run;")
            self.blank()
            return

        sort_trt = self.r["tab_sort_trt"] or self.profile["treatment"]["total_value"]
        term_field = "row_byvar" if self.is_ae_max else "row_var"
        term_match = "aedecod" if self.is_ae_max else "decod"
        self.w(f"      *** Tab_Sort_Ord=FREQ: rank terms by the trtn{sort_trt} count ***;")
        self.w("      data &trans_dsin.;")
        self.w("         set &trans_dsin.;")
        self.w(f"         if index(lowcase({term_field}),'{term_match}') gt 0 and")
        self.w(f"            trtn{sort_trt} not in ('','0') then")
        self.w(f"            aedecod_lin=input(scan(trtn{sort_trt},1,'('),best.);")
        self.w(f"         else if index(lowcase({term_field}),'{term_match}') gt 0 and")
        self.w(f"                 trtn{sort_trt} in ('0') then aedecod_lin=0;")
        self.w(f"         else if index(lowcase({term_field}),'{term_match}') eq 0 then")
        self.w("            aedecod_lin=999999;")
        self.w("      run;")
        self.blank()
        self.w("      proc sort data=&trans_dsin.;")
        self.w(f"         by jm_block jm_aval_label row_block block_num{grp}")
        self.w("            descending aedecod_lin rec_num jm_aval_namen;")
        self.w("      run;")
        self.blank()

    def _generic_term_freq_sort(self) -> None:
        """Tab_Sort_Ord=FREQ for single-level dictionary term blocks."""
        sort_trt = self.r["tab_sort_trt"] or (
            self.profile["treatment"]["total_value"]
            if self.r["tab_total_trt"] == "Y" else 1)
        names = ",".join(f"'{name}'" for name in self.term_vars)
        self.w(f"      *** Tab_Sort_Ord=FREQ: term rows rank by the trtn{sort_trt}")
        self.w("      *** count, then alphabetically; other rows keep order ***;")
        self.w("      data &trans_dsin.;")
        self.w("         set &trans_dsin.;")
        self.w("         term_lin=.;")
        self.w("         if row_label_line ne 'Y' and")
        self.w(f"            lowcase(row_var) in ({names}) then do;")
        self.w(f"            if trtn{sort_trt} in ('','0') then term_lin=0;")
        self.w(f"            else term_lin=input(scan(trtn{sort_trt},1,'('),best.);")
        self.w("            term_key=upcase(jm_aval_namec);")
        self.w("         end;")
        self.w("      run;")
        self.blank()
        self.w("      proc sort data=&trans_dsin.;")
        self.w("         by row_block block_num jm_block descending term_lin")
        self.w("            term_key rec_num jm_aval_namen;")
        self.w("      run;")
        self.blank()
        self.w("      *** Renumber so the page-break and report sorts keep it ***;")
        self.w("      data &trans_dsin.;")
        self.w("         set &trans_dsin.;")
        self.w("         rec_num=_n_;")
        self.w("         jm_aval_namen=rec_num;")
        self.w("         drop term_lin term_key;")
        self.w("      run;")
        self.blank()

    def _soc_pt_post_transpose(self) -> None:
        """Rebuild the group -> term order after the generic presentation step.

        The generic presentation step sorts by block, so every group row
        (block 2) sits ahead of every term row (block 3), and JM_AVAL_NAMEN is
        numbered in that order. JM_PGBRK pages and builds (Continued) rows BY
        JM_BLOCK JM_AVAL_NAMEN, so it restores "all SOCs, then all PTs" unless
        the sequence is renumbered after the hierarchy sort. This follows the
        reference templates (t_medhist_001, t_ae_soc_pt_001):

        * GRP_ORD (the pre-collapse JM_BLOCK) tells group rows from term rows;
        * JM_AVAL_LABEL holds the group value on both, so it keeps every term
          under its own group;
        * SOCPTMAX_PT_ORD ranks the terms within each group (descending count
          for Tab_Sort_Ord=FREQ, alphabetical otherwise);
        * REC_NUM / JM_AVAL_NAMEN are renumbered only after the final sort,
          and JM_AVAL_TRANS2X is what goes to JM_PGBRK.
        """
        if not self.soc_pt_order:
            return
        group_row, term_row = self.soc_pt_pair
        group, term = self._soc_pt_blocks()
        gvar = S.as_text(group_row.get("row_var")).upper()
        tvar = S.as_text(term_row.get("row_var")).upper()
        indent = term_row.get("row_indent") or 0
        if indent <= 0:
            indent = 2
        freq = self.r["tab_sort_ord"] == "FREQ"
        trt = f"trtn{self._freq_sort_trt()}"

        self.w(*banner("SOC / PT: GROUP -> TERM HIERARCHY ORDER"))
        self.w(f"   *** grp_ord is the hierarchy level: {group} = {gvar} group row,")
        self.w(f"   *** {term} = {tvar} term row. JM_AVAL_LABEL holds the group")
        self.w("   *** value on both, so each term stays under its own group ***;")
        self.w("   data jm_aval_trans2;")
        self.w("      set jm_aval_trans2;")
        self.w(f"      if grp_ord='{term}' then")
        self.w(f"         jm_aval_namec='^{{nbspace {indent}}}'||strip(jm_aval_namec);")
        if freq:
            self.w(f"      *** Tab_Sort_Ord=FREQ: term rows rank by the {trt} count ***;")
            self.w(f"      if grp_ord='{term}' and {trt} not in ('','0') then")
            self.w(f"         aedecod_lin=input(scan({trt},1,' (['),?? best.);")
            self.w(f"      else if grp_ord='{term}' then aedecod_lin=0;")
            self.w("      else aedecod_lin=999999;")
        self.w("   run;")
        self.blank()
        self.w("   *** Rank the terms within each group ***;")
        self.w("   proc sql;")
        self.w("      create table socptmax_pt_ord as")
        if freq:
            self.w("      select jm_block,jm_aval_label,jm_aval_namec,grpvar,")
            self.w("             sum(aedecod_lin) as sum_lin")
            self.w("      from jm_aval_trans2")
            self.w(f"      where grp_ord='{term}'")
            self.w("      group by jm_block,jm_aval_label,jm_aval_namec,grpvar")
            self.w("      order by jm_block,jm_aval_label,calculated sum_lin desc,")
            self.w("               grpvar,jm_aval_namec;")
        else:
            self.w("      select distinct jm_block,jm_aval_label,jm_aval_namec,grpvar")
            self.w("      from jm_aval_trans2")
            self.w(f"      where grp_ord='{term}'")
            self.w("      order by jm_block,jm_aval_label,grpvar,jm_aval_namec;")
        self.w("   quit;")
        self.blank()
        self.w("   data socptmax_pt_ord;")
        self.w("      set socptmax_pt_ord;")
        self.w("      by jm_block jm_aval_label;")
        self.w("      if first.jm_aval_label then socptmax_pt_ord=0;")
        self.w("      socptmax_pt_ord+1;")
        self.w("      keep jm_block jm_aval_label jm_aval_namec grpvar socptmax_pt_ord;")
        self.w("   run;")
        self.blank()
        self.w("   proc sql;")
        self.w("      create table jm_aval_trans2x as")
        self.w("      select a.*,b.socptmax_pt_ord")
        self.w("      from jm_aval_trans2 as a")
        self.w("           left join socptmax_pt_ord as b")
        self.w(f"        on a.grp_ord='{term}' and a.jm_block=b.jm_block and")
        self.w("           a.jm_aval_label=b.jm_aval_label and")
        self.w("           a.jm_aval_namec=b.jm_aval_namec and a.grpvar=b.grpvar;")
        self.w("   quit;")
        self.blank()
        self.w("   *** Group row first (lower block_num), then its terms in rank")
        self.w("   *** order; rec_num keeps the order of every other block ***;")
        self.w("   proc sort data=jm_aval_trans2x;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord rec_num")
        self.w("         jm_aval_namec grpvar;")
        self.w("   run;")
        self.blank()
        self.w("   *** Renumber only now, in the final group -> term order.")
        self.w("   *** M_PGBRK pages and adds (Continued) rows BY JM_BLOCK")
        self.w("   *** JM_AVAL_NAMEN, so an older number would put every group")
        self.w("   *** row ahead of every term row again ***;")
        self.w("   data jm_aval_trans2x;")
        self.w("      set jm_aval_trans2x;")
        self.w("      rec_num=_n_;")
        self.w("      jm_aval_namen=_n_;")
        self.w("   run;")
        self.blank()

    def _count_pagebreak_dataset(self) -> str:
        """Count dataset handed to JM_PGBRK: the SOC/PT-ordered one if built."""
        return "JM_AVAL_TRANS2x" if self.soc_pt_order else "JM_AVAL_TRANS2"

    def _ae_max_post_transpose(self) -> None:
        if not self.is_ae_max:
            return
        blocks = self._soc_pt_blocks()
        group_block, term_block = blocks if blocks else (102, 103)
        term_num = term_block - 100
        # AEDECOD_LIN, the term count that Tab_Sort_Ord=FREQ ranks on, is made
        # only by the FREQ branch of _presentation_sort(). Without FREQ the
        # terms are ranked alphabetically and nothing may read it.
        freq = self.r["tab_sort_ord"] == "FREQ"
        self.w(*banner("AE MAXIMUM: RANK TERMS AND REBUILD REPORTING BLOCKS"))
        self.w("   proc sql;")
        self.w("      create table socptmax_pt_ord as")
        if freq:
            self.w("      select distinct jm_block,block_num,jm_aval_label,jm_aval_namec,")
            self.w("             sum(aedecod_lin) as sum_lin")
            self.w("      from jm_aval_trans2")
            self.w(f"      where block_num={term_num}")
            self.w("      group by jm_block,jm_aval_label,jm_aval_namec")
            self.w("      order by jm_block,jm_aval_label,calculated sum_lin desc,")
            self.w("               jm_aval_namec;")
        else:
            self.w("      select distinct jm_block,block_num,jm_aval_label,jm_aval_namec")
            self.w("      from jm_aval_trans2")
            self.w(f"      where block_num={term_num}")
            self.w("      order by jm_block,jm_aval_label,jm_aval_namec;")
        self.w("   quit;")
        self.blank()
        self.w("   data socptmax_pt_ord;")
        self.w("      set socptmax_pt_ord;")
        if freq:
            self.w("      by jm_block jm_aval_label descending sum_lin jm_aval_namec;")
        else:
            self.w("      by jm_block jm_aval_label jm_aval_namec;")
        self.w("      if first.jm_aval_label then socptmax_pt_ord=0;")
        self.w("      socptmax_pt_ord+1;")
        self.w("      retain socptmax_pt_ord;")
        self.w("   run;")
        self.blank()
        self.w("   proc sql;")
        self.w("      create table jm_aval_trans2x as")
        self.w("      select a.*,b.socptmax_pt_ord" + (",b.sum_lin" if freq else ""))
        self.w("      from jm_aval_trans2 as a left join socptmax_pt_ord as b")
        self.w("        on a.jm_block=b.jm_block and a.block_num=b.block_num and")
        self.w("           a.jm_aval_label=b.jm_aval_label and")
        self.w("           a.jm_aval_namec=b.jm_aval_namec;")
        self.w("   quit;")
        self.blank()
        self.w("   data jm_aval_trans2x;")
        self.w("      set jm_aval_trans2x;")
        self.w(f"      if jm_block='{term_block}' then jm_block='{group_block}';")
        self.w("      if _name_='' then delete;")
        self.w("      jm_aval_namen=input(scan(grpvar,1,':'),best.);")
        if freq:
            self.w(f"      if aedecod_lin ne 999999 and sum_lin ne . and block_num={term_num} then")
            self.w("         aedecod_lin=sum_lin;")
        self.w("   run;")
        self.blank()
        self.w("   proc sql noprint;")
        self.w("      select max(jm_aval_namen) into: max_row_byvar_val")
        self.w("      from jm_aval_trans2x;")
        self.w("   quit;")
        self.blank()
        self.w("   proc sort data=jm_aval_trans2x;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namec grpvar;")
        self.w("   run;")
        self.blank()
        self.w("   data jm_aval_trans2y;")
        self.w("      set jm_aval_trans2x(in=a where=(jm_aval_namen=1))")
        self.w("          jm_aval_trans2x(in=b);")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namec grpvar;")
        self.w("      if a then do;")
        self.w("         jm_aval_namen=0;")
        self.w("         rec_num=0;")
        self.w(f"         if block_num eq {term_num} then")
        self.w("            jm_aval_namec=tranwrd(jm_aval_namec,'^{nbspace 2}',")
        self.w("                                  '^{nbspace 4}');")
        self.w("         array mytrtarr{*} $ trtn:;")
        self.w("         do i=1 to dim(mytrtarr);")
        self.w("            mytrtarr(i)='';")
        self.w("            _name_=' ';")
        self.w("            _type_=' ';")
        self.w("         end;")
        self.w("         output;")
        self.w("      end;")
        self.w("      if b then do;")
        self.w(f"         if row_block ne {term_num} and block_num ne {term_num} then")
        self.w("            jm_aval_namec='^{nbspace 2}'||strip(scan(grpvar,2,':'));")
        self.w(f"         else if row_block ne {term_num} and block_num eq {term_num} then")
        self.w("            jm_aval_namec='^{nbspace 4}'||strip(scan(grpvar,2,':'));")
        self.w("         else jm_aval_namec='^{nbspace 6}'||strip(scan(grpvar,2,':'));")
        self.w("         output;")
        self.w("      end;")
        self.w("      drop i;")
        self.w("   run;")
        self.blank()
        self.w("   proc sort data=jm_aval_trans2y;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namen jm_aval_namec grpvar;")
        self.w("   run;")
        self.blank()
        self.w("   *** Renumber JM_BLOCK so each group starts a new reporting block ***;")
        self.w("   data jm_aval_trans2;")
        self.w("      set jm_aval_trans2y;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namen jm_aval_namec grpvar;")
        self.w("      retain x 0;")
        self.w("      if jm_aval_label ne lag(jm_aval_label) then x+1;")
        self.w("      jm_block=strip(put(100+x,best.));")
        self.w("   run;")
        self.blank()
        self.w("   proc sort data=jm_aval_trans2;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namen jm_aval_namec grpvar;")
        self.w("   run;")
        self.blank()
        self.w("   data jm_aval_trans2;")
        self.w("      set jm_aval_trans2;")
        self.w("      by jm_block jm_aval_label block_num socptmax_pt_ord")
        self.w("         jm_aval_namen jm_aval_namec grpvar;")
        self.w("      if first.jm_block then xx=0;")
        self.w("      xx+1;")
        self.w("      retain xx;")
        self.w("      jm_aval_namen=xx;")
        self.w("      drop x xx;")
        self.w("   run;")
        self.blank()

    def _pagebreak(self) -> None:
        r = self.r
        if self.generator_kind == "desc_param_visit":
            self._desc_param_visit_pagebreak()
            return
        self.w(*banner("PAGE BREAKS"))
        self.w("   %LET _DEFAULT_BYVARS=;")
        args = []
        if self.has_summ:
            args.append("JM_INDSN1=JM_AVAL_TRANS1")
        if self.has_count:
            args.append(f"JM_INDSN2={self._count_pagebreak_dataset()}")
        args.append(f"JM_BREAKCNT={r['tab_page_size']}")
        args.append(f"JM_CONTOPT={r['tab_continued_text'] or 'N'}")
        args.append(f"JM_GROUPOPT={self.profile['pagebreak']['groupopt']}")
        args.append("JM_OUTDSN=JM_AVAL_ALLREPORT1")
        args.append(f"JM_REPTYPE={self.profile['pagebreak']['reptype']}")
        args.append(f"JM_FCOL_WIDTH={r['tab_firstcol_nchar']}")
        self.w("   %JM_PGBRK(" + ",".join(args[:2]) + ",")
        for arg in args[2:-1]:
            self.w(f"             {arg},")
        self.w(f"             {args[-1]});")
        self.blank()
        self.w("   %let max_page_allrep1=1;")
        self.w("   proc sql noprint;")
        self.w("      select max(pageno) into: max_page_allrep1")
        self.w("      from jm_aval_allreport1;")
        self.w("   quit;")
        self.blank()

    def _desc_param_visit_pagebreak(self) -> None:
        r = self.r
        byvars = self._ordered_byvars(self.summ_rows)
        byset = {item.lower() for item in byvars}
        has_period = "aperiod" in byset and "aperiodc" in byset
        has_visit = "avisitn" in byset
        baseline = self._baseline_avisitn()
        lead = [self.subgrp_var] if self.subgrp_var else []
        rest = [b for b in byvars if b.lower() != self.subgrp_var]
        report_sort = lead + ["pageno"] + rest + [
            "JM_BLOCK", "JM_AVAL_LABEL", "JM_AVAL_NAMEN", "JM_AVAL_NAMEC",
        ]
        self.w(*banner("PAGE BREAKS"))
        if self.subgrp_var:
            self.w("   *** Subgroup tables page and report BY the subgroup first ***;")
            self.w("   %let _DEFAULT_BYVARS=" + " ".join(byvars + ["avisit_ord"]) + ";")
            self.blank()
        self.w("   %JM_PGBRK(JM_INDSN1=JM_AVAL_TRANS4,JM_INDSN2=,")
        self.w(f"             JM_BREAKCNT={r['tab_page_size']},JM_CONTOPT={r['tab_continued_text'] or 'N'},")
        self.w(f"             JM_GROUPOPT={self.profile['desc']['groupopt']},JM_OUTDSN=JM_AVAL_ALLREPORT1,")
        self.w(f"             JM_FCOL_WIDTH={r['tab_firstcol_nchar']});")
        self.blank()
        self.w("   data jm_aval_allreport1;")
        self.w("      set jm_aval_allreport1;")
        for variable, format_name in self._by_var_formats().items():
            if variable in {item.lower() for item in report_sort}:
                self.w(f"      format {variable} {format_name};")
        if has_visit and baseline is not None:
            self.w(f"      if o_avisitn={baseline} then avisit_ord=1.0;")
        self.w("      pageno=avisit_ord;")
        self.w("      array myarr{*} $ trtn:;")
        self.w("      do i=1 to dim(myarr);")
        if self.profile["display"]["zero_tidy"]:
            self.w("         if _name_='JM_NC' and addrec ne 'Y' and myarr(i)='' then")
            self.w("            myarr(i)='0';")
        self.w("      end;")
        self.w("      drop i;")
        self.w("   run;")
        self.blank()
        self.w("   proc sort data=jm_aval_allreport1;")
        self.w(*_by_statement(report_sort))
        self.w("   run;")
        self.blank()
        self.w("   data jm_aval_allreport1;")
        self.w("      set jm_aval_allreport1;")
        self.w(*_by_statement(report_sort))
        self.w("      _type_='';")
        self.w("      output;")
        if has_period:
            self.blank()
            self.w("      if first.pageno and jm_aval_namec ne aperiodc then do;")
            self.w("         jm_aval_namec=strip(aperiodc)||' (Continued)';")
            self.w("         jm_aval_namen=-1;")
            self.w("         output;")
            self.w("      end;")
        self.w("   run;")
        self.blank()
        self.w("   proc sort data=jm_aval_allreport1;")
        self.w(*_by_statement(report_sort))
        self.w("   run;")
        self.blank()
        groups = []
        if self.desc_columns:
            groups = [(index, self._desc_column_label(row, index + 1))
                      for index, row in enumerate(self.summ_rows[1:], start=1)]
        for index, label in groups:
            # Label only the columns that exist; a static trtn1..trtn99 list
            # creates uninitialized variables for treatments with no data.
            self.w(f"   %let __jm_lbl{index}=;")
            self.w("   proc sql noprint;")
            self.w(f"      select cats(name,'=',quote({q(label)})) into :__jm_lbl{index}")
            self.w("         separated by ' '")
            self.w("      from dictionary.columns")
            self.w("      where libname='WORK' and memname='JM_AVAL_ALLREPORT1'")
            self.w(f"        and prxmatch('/^trtn\\d+_{index}$/i',strip(name));")
            self.w("   quit;")
            self.blank()
        self.w("   data jm_aval_allreport1;")
        self.w("      set jm_aval_allreport1;")
        self.w("      jm_aval_namen=_n_;")
        for index, _label in groups:
            self.w(f"      %if %length(&__jm_lbl{index}.) %then %do;")
            self.w(f"      label &__jm_lbl{index}.;")
            self.w("      %end;")
        if self.subgrp_var and self.subgrp_fmt:
            self.w(f"      format {self.subgrp_var} {self.subgrp_fmt}.;")
        self.w("   run;")
        self.blank()

    def _post_pagebreak_sort(self) -> None:
        r = self.r
        kind = self.generator_kind
        if kind == "desc_param_visit":
            return
        freq = r["tab_sort_ord"] == "FREQ"
        desc = ["descending", "aedecod_lin"] if freq else []
        self.w(*banner("REPORT ORDER AND CONTINUATION SPACING"))
        if kind == "soc_pt":
            if self.soc_pt_order:
                # rec_num is the final group -> term sequence; (Continued)
                # rows carry no rec_num, so they lead their group on a page.
                by = _by_statement(
                    ["pageno", "jm_block", "jm_aval_label", "rec_num",
                     "jm_aval_namen"])
                self.w("   *** rec_num is the SOC/PT hierarchy sequence ***;")
            else:
                by = _by_statement(
                    ["pageno", "jm_block", "jm_aval_label", "row_block",
                     "block_num"] + desc + ["rec_num", "jm_aval_namen"])
            self.w("   proc sort data=jm_aval_allreport1;")
            self.w(*by)
            self.w("   run;")
            self.blank()
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            self.w(*by)
            self.w("      if last.jm_aval_label and last.pageno ne 1 then")
            self.w(f"         jm_aval_namec=strip(jm_aval_namec)||{q(self.profile['layout']['group_spacing'])};")
            self.w("      if first.jm_aval_label then new_rec_cnt=0;")
            self.w("      else new_rec_cnt+1;")
            self.w("      retain new_rec_cnt;")
            self.w("      jm_aval_namen=new_rec_cnt;")
            self.w("   run;")
        elif kind == "pt_only":
            by = _by_statement(
                ["jm_block"] + desc
                + ["jm_aval_label", "row_block", "block_num", "rec_num",
                   "jm_aval_namen"])
            self.w("   proc sort data=jm_aval_allreport1;")
            self.w(*by)
            self.w("   run;")
            self.blank()
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            self.w(*by)
            self.w("      if index(lowcase(row_var),'decod') eq 0 then")
            self.w(f"         jm_aval_namec=strip(jm_aval_label)||{q(self.profile['layout']['group_spacing'])};")
            self.w("      if first.jm_block then new_rec_cnt=0;")
            self.w("      else new_rec_cnt+1;")
            self.w("      retain new_rec_cnt;")
            self.w("      jm_aval_namen=new_rec_cnt;")
            self.w("   run;")
            self.blank()
            self._simple_repage()
        elif kind == "ae_soc_pt_max":
            self.w("   proc sort data=jm_aval_allreport1;")
            self.w("      by pageno jm_block jm_aval_namen;")
            self.w("   run;")
            self.blank()
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            self.w("      by pageno jm_block jm_aval_namen;")
            self.w("      if input(scan(grpvar,1,':'),best.)=&max_row_byvar_val. and")
            self.w("         last.pageno ne 1 then")
            self.w(f"         jm_aval_namec=strip(jm_aval_namec)||{q(self.profile['layout']['group_spacing'])};")
            self.w("   run;")
        else:
            self._simple_repage()
            self.blank()
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            self.w("      if pageno=. then pageno=0;")
            self.w("      if row_pageno ne . then pageno=row_pageno;")
            self.w("   run;")
            self.blank()
            self.w("   proc sort data=jm_aval_allreport1;")
            self.w("      by pageno row_block block_num jm_block rec_num jm_aval_namen;")
            self.w("   run;")
            self.blank()
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            self.w("      by pageno row_block block_num jm_block rec_num jm_aval_namen;")
            self.w("      if last.row_block and last.pageno ne 1 and row_var ne '' then")
            self.w(f"         jm_aval_namec=strip(jm_aval_namec)||{q(self.profile['layout']['group_spacing'])};")
            self.w("   run;")
        self.blank()

    def _simple_repage(self) -> None:
        size = self.r["tab_page_size"]
        self.w("   data jm_aval_allreport1;")
        self.w("      set jm_aval_allreport1;")
        self.w(f"      if &max_page_allrep1. eq 1 and _n_ > {size} then")
        self.w(f"         pageno=ceil(_n_/{size});")
        self.w("      else if &max_page_allrep1. gt 1 then pageno=pageno;")
        self.w("      else pageno=1;")
        self.w("   run;")

    def _cosmetics(self) -> None:
        if self.generator_kind == "desc_param_visit":
            # The reference dsum templates have no count/percent tidy step.
            # It is written for n (%) cells: on descriptive statistics it
            # turns "0.0, 0.0" into "0", pads "(SD)" cells, and hits INPUT
            # errors on "na"/"NE" values. row_var is not on this dataset.
            self._desc_box()
            return
        # Percentage alignment belongs to %JM_AVAL_ALLDATA, which sets the
        # table-wide count and percent spacing. Nothing generated after it may
        # re-pad a percentage or rewrite 100.0 as 100: that would overwrite the
        # spacing ALLDATA established. Only the zero-count tidy and the CMDECOD
        # separator clean-up remain here.
        display = self.profile["display"]
        if display["zero_tidy"] or display["cmdecod_semicolon"]:
            self.w("   *** Tidy zero counts. Percentage alignment is handled by M_AVAL_ALLDATA. ***;")
            self.w("   data jm_aval_allreport1;")
            self.w("      set jm_aval_allreport1;")
            if display["zero_tidy"]:
                self.w("      array mytrtarr{*} $ trtn:;")
                self.w("      do i=1 to dim(mytrtarr);")
                self.w("         if input(compress(mytrtarr(i),' ()[].,'),?? best.) eq 0 then")
                self.w("            mytrtarr(i)='0';")
                self.w("      end;")
            if display["cmdecod_semicolon"]:
                self.w("      if lowcase(row_var)='cmdecod' then")
                self.w("         jm_aval_namec=tranwrd(jm_aval_namec,'; ',';');")
            if display["zero_tidy"]:
                self.w("      drop i;")
            self.w("   run;")
            self.blank()
        self.w("   %let _default_box=&_default_boxx.;")
        self.blank()

    def _desc_box(self) -> None:
        if self.r.get("tab_box"):
            self.w("   %let _default_box=&_default_boxx.;")
        else:
            byset = {b.lower() for b in self._ordered_byvars(self.summ_rows)}
            box = (self.profile["desc"]["box_with_period"]
                   if {"aperiod", "aperiodc"} <= byset
                   else self.profile["desc"]["box_without_period"])
            self.w("   *** Tab_Box is blank: reference-template first-column header ***;")
            self.w(f"   %let _default_box={box};")
        self.blank()

    def _title_overrides(self) -> None:
        """Emit the FOOTNOTE statements for a report that defines its own.

        Titles are owned by %JM_TF. The macro builds the standard header block
        (TITLE1-TITLE2) and then writes the report title from the study TOC as
        TITLE3 in the form ``<Type> <Number>^n <Title_Text>``, the population
        line as TITLE4, and any further TOC title lines below that. It leaves
        the highest line it used in &lasttitlenum.

        TLF Studio must not re-issue those lines. A literal TITLE3 here is a
        new TITLE3, and SAS replaces the macro's line -- dropping the table
        number, the ^n split and the title font -- and clears every TITLE
        below it. The TOC is the authoritative source of the number, so the
        title text held in TLF Studio is used for the shell, the program
        header and the TOC round-trip only; it is never written into the
        program as a TITLE statement.

        Footnotes are still written, numbered below the reserved footnote
        block (see JM_TF_HEADER_FOOTNOTES).
        """
        titles = self.r.get("titles") or []
        footnotes = self.r.get("footnotes") or []

        if titles:
            self.warnings.append(
                "Titles are taken from the study TOC through %M_TF so the "
                "table number prints with the title; the TLF Studio title "
                "text is not written into the program. Correct the TOC if the "
                "printed title is wrong."
            )

        if not footnotes:
            return

        self.blank()
        self.w("   " + sas_comment(
            "Footnotes from TLF Studio. Titles come from the TOC through "
            "M_TF above"
        ))
        reserved_count = int(self.profile["toc"]["reserved_footnotes"])
        reserved = ("FOOTNOTE1" if reserved_count == 1
                    else f"FOOTNOTE1-FOOTNOTE{reserved_count}")
        self.w("   " + sas_comment(
            f"Numbered below the reserved footnote block ({reserved}) so it "
            "survives"
        ))
        for offset, footnote in enumerate(footnotes, start=1):
            index = reserved_count + offset
            self.w(f"   FOOTNOTE{index} j={self.profile['toc']['footnote_just']} "
                   f"{q(footnote.get('footnote_text'))};")

    def _report(self) -> None:
        r = self.r
        p = self.profile
        breakvar = r["tab_breakvar"] or "pageno"
        raw_breakvar = S.as_text(self.raw.get("tab_breakvar")).strip()
        if raw_breakvar.lower() == "jm_aval_label":
            # Retain the original case in SAS generated from legacy metadata.
            breakvar = raw_breakvar[3:]
        elif breakvar == "aval_label":
            # Normalized metadata no longer carries the original casing.
            template = _template_text(file_name(r["tab_program_name"]))
            if re.search(r"(?i:\b(?:jm_)?breakvar\s*=\s*(?:jm_)?)AVAL_LABEL\b", template):
                breakvar = "AVAL_LABEL"
        span = "Y" if r["tab_span_header"] else "N"
        self.w(*banner("TITLES, FOOTNOTES AND REPORT"))
        self.w("   *TITLE AND FOOTNOTES;")
        self.w("   %JM_TF(")
        self.w(f"      JM_INFILE={p['toc']['infile']},")
        self.w("      JM_PROG_NAME=%jm_get_pgmname,")
        self.w(f"      JM_PRODUCE_STATEMENTS={p['toc']['produce_statements']},")
        self.w("      JM_OUT_NUMBER=,")
        self.w(f"      JM_TOCVER={p['toc']['tocver']}")
        self.w("   );")
        self._title_overrides()
        self.blank()
        self.w("   *DELETE TABLE FROM TLFDATA OF PREVIOUS ITERATION;")
        self.w("   %JM_DATAPREP;")
        self.blank()
        self.w("   *ODS OPEN - OPENS RTF DESTINATION;")
        self.w(f"   %JM_ODSOPEN(JM_OUTREPORT=,JM_BODYTITLEOPT={p['style']['body_title_opt']},JM_STYLE={p['style']['ods_style']});")
        self.blank()
        self.w("   *REPORT - PROC REPORT MODULE;")
        guarded = self.has_count or self.has_summ
        nodata_call = guarded and (
            self.generator_kind == "desc_param_visit"
            or breakvar.lower() not in self.NODATA_VARIABLES)
        if nodata_call:
            # The no-data row has no page-by or custom break variable.
            self.w("   %if &_tlf_nodata. %then %do;")
            self.w("      %JM_AVAL_REPORT(JM_INDSN=jm_aval_allreport1,JM_BIGNDSN=jm_bign1,")
            self.w("                      jm_spanheadopt=N,JM_INDENTOPT=N,")
            self.w("                      jm_breakopt=N,jm_breakvar=pageno);")
            self.w("   %end;")
            self.w("   %else %do;")
        if self.generator_kind == "desc_param_visit":
            report_by = self._desc_page_by_vars()
            if not report_by:
                raise GenerationError("DESC_PARAM_VISIT requires Tab_Page_By_Var.")
            span = "Y" if self.desc_columns or r["tab_span_header"] else "N"
            self.w("   options nobyline;")
            offset = 1
            if self.subgrp_var:
                prefix = self.subgrp_label or f"#BYVAR({self.subgrp_var})"
                self.w(f"   title%eval(&lasttitlenum.+{offset}) "
                       f"j=l \"{prefix}: #BYVAL({self.subgrp_var})\";")
                offset += 1
            by_label = r.get("tab_by_label") or p["desc"]["by_label"]
            title_var = report_by[-1]
            self.w(f"   title%eval(&lasttitlenum.+{offset}) "
                   f"j=l \"{by_label}: #BYVAL({title_var})\";")
            self.w("   %JM_AVAL_REPORT(")
            self.w("      JM_INDSN=jm_aval_allreport1,JM_BIGNDSN=" +
                   ("jm_bign1_rpt" if self.desc_columns and self.subgrp_var else "jm_bign1") + ",")
            self.w(f"      jm_spanheadopt={span},JM_INDENTOPT={p['report']['indent_opt']},")
            self.w(f"      jm_breakopt={p['report']['break_opt']},jm_breakvar=,")
            self.w(f"      jm_byvar={' '.join(report_by)},")
            cellwidth = V.report_width(r["tab_cellwidth"]) or p["desc"]["cellwidth"]
            trtwidth = V.report_width(r["tab_trtuidth"]) or p["desc"]["trtwidth"]
            self.w(f"      JM_CELLWIDTH={cellwidth},JM_TRTWIDTH={trtwidth});")
            if nodata_call:
                self.w("   %end;")
            self.blank()
            self.w("   *ODS CLOSE - CLOSES RTF DESTINATION;")
            self.w("   %JM_ODSCLOSE;")
            self.blank()
            return
        self.w(f"   options formchar={q(p['style']['formchar'])};")
        self.w("   %JM_AVAL_REPORT(JM_INDSN=jm_aval_allreport1,JM_BIGNDSN=jm_bign1,")
        self.w(f"                   jm_spanheadopt={span},JM_INDENTOPT={p['report']['indent_opt']},")
        widths = []
        cellwidth = V.report_width(r["tab_cellwidth"])
        trtwidth = V.report_width(r["tab_trtuidth"])
        if cellwidth:
            widths.append(f"JM_CELLWIDTH={cellwidth}")
        if trtwidth:
            widths.append(f"JM_TRTWIDTH={trtwidth}")
        ending = "," + ",".join(widths) if widths else ""
        self.w(f"                   jm_breakopt={p['report']['break_opt']},jm_breakvar={breakvar}{ending});")
        if nodata_call:
            self.w("   %end;")
        self.blank()
        self.w("   *ODS CLOSE - CLOSES RTF DESTINATION;")
        self.w("   %JM_ODSCLOSE;")
        self.blank()

    def _closing(self) -> None:
        self.w("   *OUTPUT REPORTING DATASET;")
        self.w(f"   data {self.profile['output']['dataset']};")
        self.w("      set jm_aval_allreport1;")
        self.w(f"      keep {self.profile['output']['keep']};")
        self.w("   run;")
        self.blank()
        self.w("   *DELETE WORK LIBRARY DATA AND CHECK FOR LOG ISSUES;")
        self.w("   " + self.profile["session"]["clean_end"])
        self.blank()
        self.w(f"%mend {self.macro()};")
        self.blank()
        self.w(f"%{self.macro()};")


# ---------------------------------------------------------------------------
# Module-level helpers
# ---------------------------------------------------------------------------

def _prev(suffix: str) -> str:
    return {"soc": "1", "pt": "2"}.get(suffix, "")


def _step(suffix: str) -> str:
    return {"subj": "1", "soc": "2", "pt": "3"}[suffix]


def _macro_arg_safe(text: str) -> str:
    """Make text safe as a ``%bquote(...)`` macro argument.

    ``%bquote`` masks commas, parentheses and unmatched quotes, but a
    semicolon inside the argument still ends the macro call, so it is the one
    character that has to go.
    """
    return str(text).replace(";", ",")


def _comment_safe(text: str) -> str:
    """Make text safe inside a SAS ``*** ... ***;`` comment.

    An asterisk comment ends at the first semicolon and cannot contain an
    unmatched quotation mark -- SAS would swallow the rest of the program
    looking for the close. Balanced quotes are left alone so a WHERE clause
    still reads as one; an odd count has that quote character stripped.
    Descriptive comments also avoid percent-prefixed macro names, because
    source-scanning SAS macros can mistake them for executable calls.
    """
    out = str(text).replace("*/", "* /").replace(";", ",")
    for macro in ("JM_TF", "JM_BIGN", "JM_AVAL_COUNT", "JM_AVAL_SUM",
                  "JM_AVAL_ALLDATA", "M_TF", "M_BIGN", "M_AVAL_COUNT",
                  "M_AVAL_SUM", "M_AVAL_ALLDATA"):
        out = re.sub(rf"%\s*({macro})\b", r"\1", out, flags=re.I)
    for mark in ("'", '"'):
        if out.count(mark) % 2:
            out = out.replace(mark, "")
    return out[:110]


def _wrap(text: str, width: int) -> list:
    words, lines, current = str(text).split(), [], ""
    for word in words:
        candidate = f"{current} {word}".strip()
        if len(candidate) > width and current:
            lines.append(current)
            current = word
        else:
            current = candidate
    if current:
        lines.append(current)
    return lines or [""]


def _chunk(items: list, size: int) -> list:
    return [items[i:i + size] for i in range(0, len(items), size)]


def _by_statement(terms: list, indent: str = "      ", width: int = 74) -> list:
    """A BY statement wrapped at ``width``, never splitting DESCENDING off
    the variable it modifies."""
    units, index = [], 0
    while index < len(terms):
        if terms[index].lower() == "descending" and index + 1 < len(terms):
            units.append(f"descending {terms[index + 1]}")
            index += 2
        else:
            units.append(terms[index])
            index += 1
    lines, current = [], indent + "by"
    for unit in units:
        if len(current) + 1 + len(unit) > width and current.strip() != "by":
            lines.append(current)
            current = indent + "   " + unit
        else:
            current += " " + unit
    lines.append(current + ";")
    return lines


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

# Typographic characters that survive a copy from Word/Excel. The SAS
# session is not guaranteed to be UTF-8, so the generated program stays
# 7-bit ASCII (see the byte(160) note in the header step).
_ASCII_FOLD = {
    "\u2013": "-", "\u2014": "-", "\u2012": "-", "\u2212": "-",
    "\u2018": "'", "\u2019": "'", "\u201c": '"', "\u201d": '"',
    "\u00a0": " ", "\u2026": "...", "\u00b1": "+/-",
}

_FOLD_SKIP = frozenset(_ASCII_FOLD) - {"±"}


def ascii_fold_sas(sas: str) -> tuple[str, list[str]]:
    """Fold known typographic characters to ASCII; report anything else.

    U+FFFD means the character was already lost before it reached the
    metadata (a lossy import), so it is reported, not guessed at.
    """
    warnings: list[str] = []
    for src, dst in _ASCII_FOLD.items():
        sas = sas.replace(src, dst)
    if "\ufffd" in sas:
        lines = [n for n, line in enumerate(sas.splitlines(), 1)
                 if "\ufffd" in line]
        warnings.append(
            "Metadata text contains U+FFFD (a character lost on import) at "
            f"generated line(s) {', '.join(map(str, lines[:10]))}; "
            "correct the Row_Text / title in TLF Studio.")
    others = sorted({ch for ch in sas if ord(ch) > 127 and ch != "\ufffd"})
    if others:
        warnings.append(
            "Generated program contains non-ASCII characters "
            + " ".join(f"U+{ord(c):04X}" for c in others)
            + "; they may not render in a non-UTF-8 SAS session.")
    return sas, warnings


def lost_character_errors(sas: str) -> list[str]:
    lines = [number for number, line in enumerate(sas.splitlines(), 1)
             if "\ufffd" in line]
    if not lines:
        return []
    return ["Generation error: metadata text contains U+FFFD at generated "
            f"line(s) {', '.join(map(str, lines[:10]))}. Run "
            "'python tlf_studio.py migrate-lost-characters' or correct "
            "the text in TLF Studio."]


def executable_python_token_errors(sas: str) -> list[str]:
    """Reject Python spellings that appear in executable SAS code."""
    clean = strip_sas_comments_and_literals(sas)
    bad = sorted(set(re.findall(
        r"(?<![\w.&])(None|True|False|nan|NaN)(?![\w])", clean)))
    if not bad:
        return []
    return [
        "Generation validation failed: executable SAS contains Python token(s) "
        + ", ".join(bad)
        + "."
    ]



def generate_report(report: dict, include_timestamp: bool = False,
                    today: date | None = None,
                    protocol_number: str = "", profile: dict | None = None) -> dict:
    """Generate SAS for one report.

    Returns ``{"file_name", "sas", "warnings", "errors", "generated"}``.
    """
    status, reason = S.study_status(report)
    if status == "not_applicable":
        normalized = V.normalize_report(report)
        return {
            "tab_number": normalized["tab_number"],
            "file_name": file_name(normalized["tab_program_name"] or
                                   normalized["tab_number"] or "tlf_report"),
            "sas": "", "warnings": [f"Not applicable to this study: {reason or '(no reason given)'}"],
            "errors": [], "generated": False, "skipped": True,
            "status": "not_applicable",
        }
    try:
        generator = SasGenerator(report, include_timestamp=include_timestamp,
                                 today=today,
                                 protocol_number=protocol_number, profile=profile)
    except GenerationError as exc:
        normalized = V.normalize_report(report)
        errors = [str(exc)]
        stub = SasGenerator.__new__(SasGenerator)
        stub.r = normalized
        stub.today = today
        sas = normalize_generated_header(
            SasGenerator._stub(stub, errors), today, protocol_number)
        return {
            "tab_number": normalized["tab_number"],
            "file_name": file_name(normalized["tab_program_name"] or
                                   normalized["tab_number"] or "tlf_report"),
            "sas": sas,
            "warnings": [],
            "errors": errors,
            "generated": False, "skipped": False,
        }
    issues = V.validate_report(report)
    errors = [i.message for i in issues if i.severity == V.ERROR]
    warnings = [i.message for i in issues if i.severity == V.WARNING]
    # The study variable map is applied by bind_template only.
    map_ignored = ([
        "variable_map is stored for this report but was not applied: only "
        "programs generated from a bound hand-written template use it."]
        if _variable_map(generator.r)[0] else [])

    # A report with no row metadata cannot be meaningfully recreated by the
    # generic JM_AVAL_* generator.  These are the template-driven programs in
    # the specification (figures and several efficacy tables).  Use the
    # matching hand-written SAS file directly when it exists.
    output_name = file_name(generator.r["tab_program_name"] or
                            generator.r["tab_number"] or "tlf_report")
    template_path = TEMPLATE_DIR / output_name
    template_reasons: list[str] = []
    if not errors and generator.rows and template_path.is_file():
        template_reasons = template_driven_reasons(
            generator.r, _template_text(output_name))
    if not errors and (not generator.rows or template_reasons):
        if template_path.is_file():
            # newline="" keeps the template's original CRLF/LF style so the
            # pass-through output is byte-identical after write_text().
            sas = _template_text(output_name)
            original_template = sas
            bind_errors: list[str] = []
            direct = not generator.rows and any(
                _call_arguments(sas, macro) for macro in DIRECT_CALL_BINDINGS)
            if direct:
                sas, bind_warnings, bind_errors = bind_direct_call(sas, generator.r)
                warnings.extend(bind_warnings)
            if template_reasons:
                sas, bind_warnings, bind_errors = bind_template(sas, generator.r)
                sas, decimal_warnings = bind_template_decimals(sas, generator.r)
                warnings.extend(decimal_warnings)
                # Newly bound category templates use portable spacing and
                # the generated comment convention. Keep older bindings intact.
                if not any(reason.startswith(("it %includes", "TARGET is built"))
                           for reason in template_reasons):
                    sas = re.sub("\u00a0+", lambda m: "^{nbspace " + str(len(m.group())) + "}", sas)
                    sas = normalize_generated_comments(sas)
                warnings.append(
                    "Generated from the hand-written template, with its macro "
                    "parameters bound to the TLF Studio metadata, because "
                    + "; ".join(template_reasons) + ". Row_Parameters cannot "
                    "describe that logic.")
                warnings.extend(bind_warnings)
            if not template_reasons:
                sas, format_warnings, format_errors = _format_preflight(sas, generator.r)
                warnings.extend(format_warnings)
                bind_errors.extend(format_errors)
            dictionary = _load_data_dictionary()
            pre_warnings, pre_errors = _dataset_preflight(sas, generator.r, dictionary)
            warnings.extend(pre_warnings)
            bind_errors.extend(pre_errors)
            if direct and pre_errors:
                # Explain the resolved legacy source without adding another
                # error when the study library is missing a different input.
                original_reads, _ = _template_dataset_reads(original_template)
                bound_reads, _ = _template_dataset_reads(sas)
                for name in sorted(original_reads - bound_reads):
                    if name == "ADSL_":
                        warnings.append(
                            "Note: the template's legacy WORK.ADSL_ source was replaced with ADSL by the metadata binder.")
            if pre_warnings and not direct:
                reads, created = _template_dataset_reads(sas)
                sources = [S.as_text(d).upper() for d in generator.r.get("tab_datasets") or []]
                created = {n.split(".")[-1] for n in created}
                needs = sources + sorted({n.split(".")[-1] for n in reads
                    if n.split(".")[-1] not in created})
                datasets = " ".join(dict.fromkeys(n.lower() for n in needs))
                sas, guard_errors = _insert_runtime_checks(sas,
                    [f"%_tlf_require_ds(ds={datasets});"], [REQUIRE_DS_DEFINITION])
                bind_errors.extend(guard_errors)
            owner_notes = [w for w in warnings if w.startswith("Owner review:")]
            if owner_notes:
                end_header = sas.find("*/")
                if end_header >= 0:
                    sas = sas[:end_header] + "\n" + "\n".join(" * " + _comment_safe(w) for w in owner_notes) + "\n " + sas[end_header:]
            sas = normalize_generated_header(sas, today, generator.protocol_number)
            sas = normalize_jm_tf_tocver(sas)
            sas = inject_title_guard(sas, _expected_title_count(report),
                                     generator.profile["toc"].get("title_guard", "fix"),
                                     lines=[T.sas_inline_text(line, _FOLD_SKIP)
                                            for line in TOC.ordered_lines(report, "titles", "title_text")],
                                     number=TOC.output_number(generator.r))
            warnings.extend(header_override_findings(sas))
            tf_errors = bind_errors + jm_tf_validation_errors(sas, expected=1)
            if tf_errors:
                sas = normalize_generated_header(
                    generator._stub(tf_errors + owner_notes), today, generator.protocol_number)
                return {
                    "tab_number": generator.r["tab_number"],
                    "file_name": output_name,
                    "sas": sas,
                    "warnings": [strip_legacy_prefix(message) for message in warnings],
                    "errors": [strip_legacy_prefix(message) for message in tf_errors],
                    "generated": False, "skipped": False,
                }
            if not template_reasons and not direct:
                warnings.append(
                    f"No row metadata; generated from matching template "
                    f"{template_path}."
                )
                warnings.extend(map_ignored)
            sas = to_m_macros(sas)
            sas = strip_legacy_prefix(sas)
            # This CTCAE template uses three private dataset names with an
            # embedded prefix. Rename those names without changing the library rule.
            sas = re.sub(r"\baa_jm_(aval_(?:trans[12]|allreport1))\b",
                         r"aa_\1", sas, flags=re.I)
            lost_errors = lost_character_errors(sas)
            return {
                "tab_number": generator.r["tab_number"],
                "file_name": output_name,
                "sas": sas,
                "warnings": [strip_legacy_prefix(message) for message in warnings],
                "errors": [strip_legacy_prefix(message) for message in lost_errors],
                "generated": not lost_errors, "skipped": False,
            }

        errors = [
            "This report has no row metadata and no matching hand-written "
            f"template was found at {template_path}."
        ]
        sas = normalize_generated_header(
            generator._stub(errors), today, generator.protocol_number)
        return {
            "tab_number": generator.r["tab_number"],
            "file_name": output_name,
            "sas": sas,
            "warnings": [strip_legacy_prefix(message) for message in warnings],
            "errors": [strip_legacy_prefix(message) for message in errors],
            "generated": False, "skipped": False,
        }

    sas = normalize_generated_header(
        generator.generate(), today, generator.protocol_number)
    sas = normalize_jm_tf_tocver(sas)
    sas = inject_title_guard(sas, _expected_title_count(report),
                             generator.profile["toc"].get("title_guard", "fix"),
                             lines=[T.sas_inline_text(line, _FOLD_SKIP)
                                    for line in TOC.ordered_lines(report, "titles", "title_text")],
                             number=TOC.output_number(generator.r))
    format_errors = []
    if not generator.errors:
        sas, format_warnings, format_errors = _format_preflight(sas, generator.r)
        generator.warnings.extend(format_warnings)
    tf_errors = [] if generator.errors else format_errors + (
        jm_tf_validation_errors(sas, expected=1)
        + executable_python_token_errors(sas)
        + ["Generation validation failed: " + finding
           for finding in header_override_findings(sas)]
    )
    if tf_errors:
        sas = normalize_generated_header(
            generator._stub(tf_errors), today, generator.protocol_number)
        return {
            "tab_number": generator.r["tab_number"],
            "file_name": file_name(generator.r["tab_program_name"] or
                                   generator.r["tab_number"] or "tlf_report"),
            "sas": sas,
            "warnings": [strip_legacy_prefix(message) for message in generator.warnings],
            "errors": [strip_legacy_prefix(message) for message in tf_errors],
            "generated": False, "skipped": False,
        }
    sas, fold_warnings = ascii_fold_sas(sas)
    if not generator.errors:
        sas = to_m_macros(sas)
        sas = strip_legacy_prefix(sas)
    lost_errors = lost_character_errors(sas)
    errors = generator.errors + lost_errors
    warnings = generator.warnings + map_ignored + [
        warning for warning in fold_warnings
        if not (lost_errors and "U+FFFD" in warning)]
    return {
        "tab_number": generator.r["tab_number"],
        "file_name": file_name(generator.r["tab_program_name"] or
                               generator.r["tab_number"] or "tlf_report"),
        "sas": sas,
        "warnings": [strip_legacy_prefix(message) for message in warnings],
        "errors": [strip_legacy_prefix(message) for message in errors],
        "generated": not errors, "skipped": False,
    }


def generate_document(document: dict, include_timestamp: bool = False,
                      today: date | None = None,
                      protocol_number: str = "") -> list:
    """Generate SAS for every report in a TLF Studio file."""
    protocol = S.as_text(protocol_number or document.get("project_id", "")).strip()
    return [generate_report(r, include_timestamp, today, protocol)
            for r in document.get("reports") or []]


def find_report(document: dict, selector: str) -> dict | None:
    """Look a report up by TLF number or program name, case-insensitively."""
    needle = (selector or "").strip().lower()
    normalized_needle = S.normalize_tlf_number(selector).lower()
    if not needle:
        return None
    for report in document.get("reports") or []:
        number = S.normalize_tlf_number(report.get("tab_number", "")).lower()
        program = S.as_text(report.get("tab_program_name", "")).strip().lower()
        program_stem = re.sub(r"\.sas$", "", program)
        if needle in (number, program, program_stem) or normalized_needle == number:
            return report
    return None
