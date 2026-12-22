# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Regression checks for the public M_ macro names in generated SAS."""

import json
import re
import sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

import tlf_generate_sas as G  # noqa: E402


_failures: list[str] = []


def check(condition, description):
    if not condition:
        _failures.append(description)
        print("FAIL:", description)


def equal(actual, expected, description):
    check(actual == expected, f"{description}: expected {expected!r}, got {actual!r}")


def test_macro_translation():
    translations = (
        ("%JM_AVAL_COUNT(JM_INDSN=t,JM_BIGN=jm_bign1,JM_AVAL_LABEL=%bquote(a, b));",
         "%M_AVAL_COUNT(INDSN=t,BIGN=jm_bign1,AVAL_LABEL=%bquote(a, b));"),
        ("%jm_gen_trt_fmt(jm_indsn=t,jm_intrtvar=trt)",
         "%m_gen_trt_fmt(indsn=t,intrtvar=trt)"),
        ("%JM_TF(JM_PROG_NAME=%jm_get_pgmname)", "%M_TF(PROG_NAME=%m_get_pgmname)"),
        ("%jm_read_tlf_meta2(jm_meta_file=x)", "%m_read_tlf_meta2(meta_file=x)"),
        ("%JM_AVAL_SUM(JM_AVAL_LABEL='a, b',JM_VAR=x)",
         "%M_AVAL_SUM(AVAL_LABEL='a, b',VAR=x)"),
        ("/* %JM_BIGN */ %nrstr(%jm_fmt)", "/* %M_BIGN */ %nrstr(%m_fmt)"),
        ("%jm_tlf_pre(dtnames=adsl);", "%m_tlf_pre(dtnames=adsl);"),
        ("%nrstr(%jm_tlf_pre)", "%nrstr(%m_tlf_pre)"),
        ("%JM_TLF_PRE;", "%M_TLF_PRE;"),
        ('%include "jm_tlf_pre.sas";', '%include "m_tlf_pre.sas";'),
    )
    untouched = (
        "jm_aval_countc=strip(jm_aval_countc);",
        "requires_post_jm_tlf_pre_inventory",
        "%jm_sum_bor(trtvar=x)",
        "%jm_fig_example(trtvar=x)",
        "%JM_AVAL_COUNT_EXTRA(JM_INDSN=t)",
        "%let jm_pointsize=9; %put &jm_pgmpath;",
    )
    source = "\n".join([old for old, _ in translations] + list(untouched))
    expected = "\n".join([new for _, new in translations] + list(untouched))
    actual = G.to_m_macros(source)
    equal(actual, expected, "translate calls and arguments, preserving values and legacy names")
    equal(G.to_m_macros(actual), actual, "translation is idempotent")


def test_generated_macro_signatures():
    obsolete_text = (
        "the JM_TF call", "jm_read_tlf_meta.sas", "JM_AVAL_REPORT expects",
        "JM_AVAL_REPORT builds", "matches JM_PGBRK", "JM_PGBRK pages",
        "as JM_PGBRK does", "JM_PGBRK will use", "handled by JM_AVAL_ALLDATA",
        "JM_AVAL_SUM_TRANS sorted", "which JM_AVAL_SUM_TRANS", "JM_TF above",
    )
    files = {path.stem[2:]: path for path in (ROOT / "macros").glob("m_*.sas")}
    equal(sorted(G.M_MACRO_NAMES), sorted(files), "macro names match the shipped files")
    signatures = {}
    for name, path in files.items():
        source = path.read_text(encoding="latin-1")
        match = re.search(rf"%macro\s+m_{re.escape(name)}\s*(?:\((.*?)\)\s*)?;",
                          source, re.I | re.S)
        if match is None:
            check(False, f"missing declaration in {path.name}")
            continue
        signatures[name] = set(re.findall(r"(?:^|,)\s*([a-z_]\w*)\s*=",
                                          (match[1] or "").lower()))

    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    generated = 0
    for report in document["reports"]:
        output = G.generate_report(report, today=date(2026, 9, 26),
                                   protocol_number="DEMO-999-123")
        sas, filename = output["sas"], output["file_name"]
        check("jm_tlf_pre" not in sas.lower(), f"{filename}: obsolete preprocessing macro in SAS")
        for message in output["warnings"] + output["errors"]:
            check("jm_tlf_pre" not in message.lower(),
                  f"{filename}: obsolete preprocessing macro in {message}")
        if not output["generated"]:
            continue
        generated += 1
        check(re.search(r"jm_", sas, re.I) is None, f"{filename}: legacy identifier in SAS")
        remaining = [phrase for phrase in obsolete_text if phrase in sas]
        check(not remaining, f"{filename}: obsolete generated text {remaining}")
        check("after the M_TF call" in sas, f"{filename}: title guard names M_TF")
        for message in output["warnings"] + output["errors"]:
            check(not re.search(r"jm_", message, re.I),
                  f"{filename}: obsolete macro name in {message}")
        call_names = set(re.findall(r"%m_(\w+)\s*\(", sas.lower()))
        for name in sorted(call_names):
            if name == "tlf_pre":
                for _, _, arguments in G._call_arguments(sas, "m_tlf_pre"):
                    check(all(key == "dtnames" for key, _, _ in arguments),
                          f"{filename}: preprocessing call uses the DTNAMES keyword")
                continue
            check(name in signatures, f"{filename}: missing signature for %m_{name}")
            if name not in signatures:
                continue
            for _, _, arguments in G._call_arguments(sas, "m_" + name):
                unknown = {key for key, _, _ in arguments} - signatures[name]
                check(not unknown, f"{filename}: %m_{name} has unknown arguments {sorted(unknown)}")
    equal(generated, 107, "number of generated reports")
    print(f"Checked {generated} generated SAS programs against {len(signatures)} macro signatures.")


def test_generation_messages():
    message = G.jm_tf_validation_errors("", expected=1)[0]
    check("M_TF call" in message and "JM_TF" not in message, message)
    message = G.header_override_findings('%JM_TF(JM_INFILE=x);\ntitle4 "x";\n')[0]
    check("%M_TF" in message and "%JM_TF" not in message, message)
    equal(G._comment_safe("see %M_TF"), "see M_TF", "comment-safe M_TF name")


def test_help_text():
    import tlf_analysis_spec as A
    import tlf_schema as S

    def help_strings(value):
        if isinstance(value, dict):
            for key, item in value.items():
                if key in {"sas_note", "help", "description"} and isinstance(item, str):
                    yield item
                else:
                    yield from help_strings(item)
        elif isinstance(value, list):
            for item in value:
                yield from help_strings(item)

    legacy = re.compile(r"%jm_get_pgmname|JM_AVAL_REPORT|JM_BYVAR|JM_SUBGRP|"
                        r"JM_PGBRK|jm_read_tlf_meta|JM_INDSN|JM_AVAL_COUNT (/|and)")
    documents = [S.schema_document()]
    for path in ("data/tlf_schema.json", "data/tlf_templates.json"):
        documents.append(json.loads((ROOT / path).read_text(encoding="utf-8")))
    for document in documents:
        for value in help_strings(document):
            check(not legacy.search(value), f"obsolete help text: {value}")

    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    for row_type, expected in (("count", "M_AVAL_COUNT"), ("summ", "M_AVAL_SUM")):
        report = next(report for report in document["reports"]
                      if any(row.get("row_summary") == row_type and row.get("row_var")
                             for row in report.get("rows", [])))
        spec = A.build_analysis_spec(report)
        macros = {analysis["provenance"]["source_macro"] for analysis in spec["analyses"]}
        check(expected in macros and macros <= {"M_AVAL_COUNT", "M_AVAL_SUM"},
              f"incorrect {row_type} analysis provenance: {sorted(macros)}")


def test_session_macro_defaults():
    from tlf_generation_profile import DEFAULT_PROFILE

    session = DEFAULT_PROFILE["session"]
    for key, expected in (
        ("init", "%M_INIT;"),
        ("clean_start", "%M_DEL_DT_START;"),
        ("clean_end", "%M_DEL_DT_END;"),
        ("pre_macro", "m_tlf_pre"),
    ):
        equal(session[key], expected, f"default session {key}")

    for prefix in ("%M_", "%JM_"):
        statement = f"x;\n{prefix}DEL_DT_START;"
        equal(G._executable_statement_end(statement + "\ny;", "JM_DEL_DT_START"),
              len(statement), f"statement ends after {prefix}DEL_DT_START")
    pre = "%jm_tlf_pre(dtnames=a);"
    equal(G._executable_statement_end(pre, "jm_tlf_pre"), len(pre),
          "study preprocessing call is still recognized")
    equal(G._bound_pre_datasets("%m_tlf_pre(dtnames=adsl adae);"), {"ADSL", "ADAE"},
          "new preprocessing call binds its datasets")


def test_pre_program_files():
    from copy import deepcopy
    import os
    from tempfile import TemporaryDirectory
    from unittest import mock
    from tlf_generation_profile import DEFAULT_PROFILE

    template = ROOT / "templates" / "m_tlf_pre.sas"
    check(template.is_file(), "renamed preprocessing program exists")
    if template.is_file():
        check(bool(re.search(r"%macro\s+m_tlf_pre\s*\(dtnames=\)",
                             template.read_text(encoding="latin-1"), re.I)),
              "preprocessing program defines the new macro")
    check(not (template.parent / "jm_tlf_pre.sas").exists(),
          "old preprocessing program has been moved")
    with TemporaryDirectory() as folder, mock.patch.dict(
            os.environ, {"TLF_STUDIO_HOME": folder, "TLF_STUDIO_CONTENT": str(ROOT)}):
        import tlf_server

        files = tlf_server._load_support_dependencies([])
        import tlf_log
        tlf_log.close()  # Windows cannot delete the folder while the log is open
    support = {item["fileName"]: item["status"] for item in files}
    equal(support.get("m_tlf_pre.sas"), "pending", "save and download use the new support file")
    check("jm_tlf_pre.sas" not in support, "legacy preprocessing file is not exported")

    profile = deepcopy(DEFAULT_PROFILE)
    profile["session"]["pre_macro"] = "jm_tlf_pre"
    metadata = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    report = next(report for report in metadata["reports"]
                  if G.file_name(report["tab_program_name"]) == "t_ae_soc_001.sas")
    output = G.generate_report(report, today=date(2026, 9, 26),
                               protocol_number="DEMO-999-123", profile=profile)
    sas = output["sas"].lower()
    check(output["generated"] and "%m_tlf_pre(" in sas and "jm_tlf_pre" not in sas,
          "saved profile with the old name generates the renamed call")


def test_legacy_prefix_output():
    examples = {
        "t_ae_soc_001.sas": (
            "BIGN=bign1,", "(bign1)", "set bign1 end=eos;",
            "keep block aval_label aval_namec trt:;",
        ),
        "t_ecg_abnormal_001.sas": ("by calling M_BIGN macro",),
        "t_aesi_tte_001_desc.sas": ("M_PGBRK",),
        "t_lab_ctcae_002.sas": ("data aa_aval_trans1;", "indsn2=aa_aval_trans2",
                               "set aa_aval_allreport1;"),
    }
    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    for name, expected in examples.items():
        report = next(report for report in document["reports"]
                      if G.file_name(report["tab_program_name"]) == name)
        output = G.generate_report(report, today=date(2026, 9, 26),
                                   protocol_number="DEMO-999-123")
        check(output["generated"], f"{name}: expected a generated program")
        for text in expected:
            check(text in output["sas"], f"{name}: expected {text!r}")


if __name__ == "__main__":
    test_macro_translation()
    test_generation_messages()
    test_help_text()
    test_session_macro_defaults()
    test_pre_program_files()
    test_legacy_prefix_output()
    test_generated_macro_signatures()
    if not _failures:
        print("Macro rename tests passed.")
    sys.exit(bool(_failures))
