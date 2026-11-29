# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Regression checks for dropping the legacy SAS identifier prefix."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))
sys.path.insert(0, str(ROOT / "tools"))

from strip_jm_prefix import rewrite_source  # noqa: E402
import tlf_generate_sas as G  # noqa: E402


def test_strip_legacy_prefix():
    cases = (
        ("BIGN=jm_bign1,", "BIGN=bign1,"),
        ("*     (jm_bign1), TRTEMFL (input dataset 2).",
         "*     (bign1), TRTEMFL (input dataset 2)."),
        ("*** Create JM_BIGN(n) by calling JM_BIGN macro ***;",
         "*** Create BIGN(n) by calling M_BIGN macro ***;"),
        ("x=index(memname,'JM_AVAL_COUNT');", "x=index(memname,'AVAL_COUNT');"),
        ("create table __jm_aval_count101 as", "create table __aval_count101 as"),
        ("%put &jm_pgmpath;", "%put &pgmpath;"),
        ("rename jm_block=oldjm_block;", "rename block=oldblock;"),
        ("set v_jm_bign1;", "set v_jm_bign1;"),
        ("%jm_sum_bor(trtvar=x)", "%jm_sum_bor(trtvar=x)"),
        ("/* see jm_pbgrk */\r\nx='/* JM_BIGN */';", "/* see m_pgbrk */\r\nx='/* BIGN */';"),
        ("*** JM_JM_AVAL_SUMxx;\nset JM_JM_BIGN1;", "*** AVAL_SUMxx;\nset BIGN1;"),
    )
    for original, expected in cases:
        actual = G.strip_legacy_prefix(original)
        assert actual == expected, f"{original!r}: expected {expected!r}, got {actual!r}"
        assert G.strip_legacy_prefix(actual) == actual, f"not idempotent: {actual!r}"


def test_macro_library():
    paths = sorted((ROOT / "macros").glob("m_*.sas")) + [ROOT / "templates/m_tlf_pre.sas"]
    assert len(paths) == 23
    prefix = re.compile(r"(?<![A-Za-z0-9_%])_*jm_", re.I)
    for path in paths:
        source = path.read_bytes().decode("latin-1")
        remaining = {match[0].lower() for match in prefix.finditer(source)}
        if path.name == "m_aval_sum.sas":
            identifiers = set(re.findall(r"(?i)(?<![A-Za-z0-9_%])(_*jm_\w+)", source))
            assert {name.lower() for name in identifiers} == {"jm_version", "jm_sigd"}
            assert rewrite_source(path, source) == source
        else:
            assert not remaining, f"legacy prefix in {path.name}: {remaining}"
    assert "%global pgmpath fullpath fulllog" in (ROOT / "macros/m_init.sas").read_text(encoding="latin-1")
    assert "OUT = BIGN&SUFFIX." in (ROOT / "macros/m_bign.sas").read_text(encoding="latin-1")
    assert "%let pointsize=8;" in (ROOT / "templates/m_tlf_pre.sas").read_text(encoding="latin-1")


if __name__ == "__main__":
    test_strip_legacy_prefix()
    test_macro_library()
    print("Legacy prefix and SAS macro library checks passed.")
