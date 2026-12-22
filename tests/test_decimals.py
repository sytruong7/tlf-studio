# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Regression checks for count and summary decimal places."""

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

import tlf_analysis_spec as A  # noqa: E402
import tlf_generate_sas as G  # noqa: E402
import tlf_validate as V  # noqa: E402


def sample_report(program="t_pop_001.sas"):
    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    return next(report for report in document["reports"]
                if report["tab_program_name"] == program)


def macro_args(report, macro):
    result = G.generate_report(report, protocol_number="DECIMAL-001")
    assert result["generated"], result["errors"]
    sas = result["sas"]
    return [{key: sas[start:end].strip() for key, start, end in arguments}
            for _, _, arguments in G._call_arguments(sas, macro)]


def test_count_defaults_to_one_percent_decimal():
    report = sample_report()
    report["rows"][0]["row_decimal"] = None
    assert macro_args(report, "m_aval_count")[0].get("sigd") == "1"


def test_count_and_event_count_use_explicit_percent_decimals():
    report = sample_report("t_ae_pt_sev_001_grp.sas")
    report["rows"][0]["row_decimal"] = 2
    count, event, *_ = macro_args(report, "m_aval_count")
    assert count.get("sigd") == "2"
    assert event.get("aval_label") == "Event_count1"
    assert event.get("sigd") == "2"


def test_summary_retains_its_decimal_places():
    report = sample_report()
    report["rows"][0].update(row_summary="summ", row_var="age", row_decimal=3)
    assert macro_args(report, "m_aval_sum")[0].get("sigd") == "3"


def test_analysis_spec_displays_effective_count_decimals():
    report = sample_report()
    report["rows"] = report["rows"][:2]
    report["rows"][0]["row_decimal"] = 0
    report["rows"][1]["row_decimal"] = 2
    spec = A.build_analysis_spec(V.normalize_report(report))
    assert spec["display_rules"]["percent_decimals"] == "per row"
    assert [analysis["display"]["decimals"] for analysis in spec["analyses"]] == [0, 2]

    saved_display = report["analysis_spec"]["display_rules"].copy()
    assert A.normalize_report(report)["analysis_spec"]["display_rules"]["percent_decimals"] == "per row"
    assert report["analysis_spec"]["display_rules"] == saved_display

    report["rows"][0]["row_decimal"] = 2
    spec = A.build_analysis_spec(V.normalize_report(report))
    assert spec["display_rules"]["percent_decimals"] == 2

    report["rows"] = []
    spec = A.build_analysis_spec(V.normalize_report(report))
    assert spec["display_rules"]["percent_decimals"] == 1


def test_template_count_calls_receive_decimal_places():
    report = sample_report("t_lab_shift_001.sas")
    for row in report["rows"]:
        row["row_decimal"] = 2
    calls = macro_args(report, "m_aval_count")
    assert [call.get("sigd") for call in calls] == ["2", "2", "2"]


def test_template_keeps_its_precision_when_rows_disagree():
    report = sample_report("t_ecg_abnormal_001_grp.sas")
    report["rows"][0]["row_decimal"] = 0
    report["rows"][1]["row_decimal"] = 2
    result = G.generate_report(report, protocol_number="DECIMAL-001")
    assert result["generated"], result["errors"]
    sas = result["sas"]
    calls = G._call_arguments(sas, "m_aval_count")
    assert [sas[start:end].strip() for _, _, args in calls
            for key, start, end in args if key == "sigd"] == ["1", "1", "1"]
    assert "Decimal places differ between rows; the template's SIGD was kept." in result["warnings"]


def test_decimal_places_outside_range_block_generation():
    for value in (-1, 7):
        report = sample_report()
        report["rows"][0]["row_decimal"] = value
        issues = V.validate_report(report)
        assert any(issue.rule == "row_decimal_range" and issue.severity == V.ERROR
                   and issue.field == "row_decimal" and issue.row_order == 1
                   for issue in issues)
        result = G.generate_report(report, protocol_number="DECIMAL-001")
        assert not result["generated"]
        assert "Decimal places must be a whole number from 0 to 6." in result["errors"]
