# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Regression tests for scientific text in SAS and the study TOC."""

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

import tlf_generate_sas as G  # noqa: E402
import tlf_text as T  # noqa: E402
import tlf_toc as TOC  # noqa: E402


def sample_report():
    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    # The first report in both editions is a figure with no row metadata.
    return next(report for report in document["reports"] if report.get("rows"))


def test_inline_text():
    assert T.sas_inline_text("Temp (°C) ± SD") == "Temp (^{unicode 00B0}C) ^{unicode 00B1} SD"
    assert T.sas_inline_text("kg/m^{super 2}") == "kg/m^{super 2}"
    assert T.sas_inline_text("\u00a0x") == "\u00a0x"
    assert T.sas_inline_text("a – b", skip={"–"}) == "a – b"


def test_generated_sas_is_ascii():
    report = sample_report()
    report["footnotes"] = [{"footnote_text": "ᵃ p ≤ 0.05"}]
    report["rows"][0]["row_text"] = "Dose (µg)"
    result = G.generate_report(report, protocol_number="SCI-001")
    assert result["generated"], result["errors"]
    assert result["sas"].isascii(), [line for line in result["sas"].splitlines()
                                     if not line.isascii()]
    assert "^{unicode 2264}" in result["sas"]
    assert "^{unicode 00B5}" in result["sas"]
    assert report["rows"][0]["row_text"] == "Dose (µg)"


def test_generator_preserves_filter_literals():
    report = sample_report()
    report["rows"][0]["row_where"] = "avalc='µ'"
    generator = G.SasGenerator(report, protocol_number="SCI-001")
    assert generator.r["rows"][0]["row_where"] == "avalc='µ'"


def test_toc_encodes_titles_and_footnotes():
    report = {"titles": [{"title_text": "α level"}],
              "footnotes": [{"footnote_text": "p ≤ 0.05"}]}
    row = TOC.build_toc_row(report)
    assert row["title1"] == "^{unicode 03B1} level"
    assert row["foot1"] == "p ^{unicode 2264} 0.05"
