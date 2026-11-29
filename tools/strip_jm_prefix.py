#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Preview or write the legacy identifier rename in SAS sources."""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))

from tlf_generate_sas import strip_legacy_prefix, strip_sas_comments_and_literals  # noqa: E402


IDENTIFIER = re.compile(r"%?[A-Za-z_][A-Za-z0-9_]*")
LINE_END = re.compile(r"\r\n|\n|\r")
# M_AVAL_SUM validates character arguments and numeric conversions in
# the same DATA steps. Keep the two character scratch variables distinct.
_SUM_LOCAL_VALIDATION = re.compile(
    r'(?m)^[ \t]*(?:JM_VERSION\s*=\s*(?:strip\("&VERSION"\)|tranwrd\(JM_VERSION,[^;\r\n]+\));'
    r'|if compress\(jm_version\) ne '
    r'|JM_SIGD\s*=\s*strip\("&SIGD"\);|if JM_SIGD not in |sigd\s*=\s*input\(jm_sigd,best\.\);)',
    re.I,
)


def rewrite_source(path: Path, source: str) -> str:
    updated = strip_legacy_prefix(source)
    if path.name != "m_aval_sum.sas":
        return updated

    original_lines = source.splitlines(keepends=True)
    return "".join(before if _SUM_LOCAL_VALIDATION.match(before) else after
                   for before, after in zip(original_lines, updated.splitlines(keepends=True)))


def identifier_lines(source: str) -> dict[str, set[int]]:
    """Collect code tokens, ignoring occurrences in comments and strings."""
    identifiers: dict[str, set[int]] = {}
    code = strip_sas_comments_and_literals(source)
    for number, line in enumerate(LINE_END.split(code), 1):
        for match in IDENTIFIER.finditer(line):
            identifiers.setdefault(match[0].lower(), set()).add(number)
    return identifiers


def collisions(source: str, updated: str) -> list[tuple[str, str, set[int], set[int]]]:
    original = identifier_lines(source)
    renamed = identifier_lines(updated)
    found = []
    for name, lines in sorted(original.items()):
        replacement = strip_legacy_prefix(name)
        changed_at = lines - renamed.get(name, set())
        if replacement != name and changed_at and replacement in original and replacement in renamed:
            found.append((name, replacement, changed_at, original[replacement]))
    return found


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", type=Path, nargs="+")
    parser.add_argument("--write", action="store_true", help="rewrite each source in place")
    args = parser.parse_args()
    report = []
    for path in args.files:
        with path.open(encoding="latin-1", newline="") as handle:
            source = handle.read()
        updated = rewrite_source(path, source)
        changed = sum(a != b for a, b in zip(LINE_END.split(source), LINE_END.split(updated)))
        print(f"{path}: {changed} changed lines")
        for old, new, old_lines, new_lines in collisions(source, updated):
            changed_at = ", ".join(map(str, sorted(old_lines)))
            existing_at = ", ".join(map(str, sorted(new_lines)))
            report.append(f"{path}: {old} -> {new} at {changed_at}; existing {new} at {existing_at}")
        if args.write and updated != source:
            with path.open("w", encoding="latin-1", newline="") as handle:
                handle.write(updated)
    print("Collision report:")
    print("\n".join(report) if report else "None.")


if __name__ == "__main__":
    main()
