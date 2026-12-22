# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Regression tests for the Save Programs TOC message."""

import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))


@pytest.fixture
def missing_toc_results(tmp_path, monkeypatch):
    monkeypatch.setenv("TLF_STUDIO_HOME", str(tmp_path / "home"))
    import tlf_server as server

    folder = tmp_path / "study" / "pgm" / "tlf"
    folder.mkdir(parents=True)
    files = [{"kind": "tlf", "status": "unchanged",
              "relativePath": "t_ae_001.sas", "fileName": "t_ae_001.sas"}]
    task = SimpleNamespace(problem=[].append)
    return server._sync_study_tocs(folder, files, {"reports": []}, task)


def test_missing_toc_message_names_expected_location(missing_toc_results):
    result, = missing_toc_results
    assert result["status"] == "not_found"
    assert result["message"] == (
        "TLF_TOC.xlsx was not found in the study’s utilities folder relative to the program folder "
        r"(e.g., ..\..\utilities\TLF_TOC.xlsx)."
    )


def test_missing_toc_message_has_no_old_wording(missing_toc_results):
    result, = missing_toc_results
    assert "up to four parent folders" not in result["message"]
