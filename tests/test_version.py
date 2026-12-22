# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""The release version is written once, in js/tlf-version.js."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "python"))

import tlf_version  # noqa: E402

_failures = []


def check(condition, description):
    print(("PASS " if condition else "FAIL ") + description)
    if not condition:
        _failures.append(description)


def main():
    info = tlf_version.read()
    version, released = info["version"], info["released"]
    check(bool(re.fullmatch(r"\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?", version)),
          f"js/tlf-version.js version is SemVer ({version})")
    check(bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", released)),
          f"js/tlf-version.js released is an ISO date ({released})")
    check(info["repository"].startswith("https://"), "js/tlf-version.js has a repository URL")

    citation = (ROOT / "CITATION.cff").read_text(encoding="utf-8")
    check(re.search(rf'^version:\s*"?{re.escape(version)}"?\s*$', citation, re.M) is not None,
          "CITATION.cff version matches")
    check(re.search(rf'^date-released:\s*"?{re.escape(released)}"?\s*$', citation, re.M) is not None,
          "CITATION.cff date-released matches")

    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    check(f"## [{version}] - {released}" in changelog,
          f"CHANGELOG.md has a '## [{version}] - {released}' heading")

    literal = re.compile(r"\d+\.\d+\.\d+-beta|Build 20\d\d")
    allowed = {"js/tlf-version.js"}
    offenders = []
    for path in [ROOT / "index.html", *sorted((ROOT / "js").rglob("*.js")),
                 *sorted((ROOT / "python").rglob("*.py"))]:
        rel = path.relative_to(ROOT).as_posix()
        if rel in allowed or rel.startswith("js/vendor/"):
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if literal.search(line):
                offenders.append(f"{rel}:{number}")
    check(not offenders, "no other version literal in index.html, js/ or python/"
          + (f" ({', '.join(offenders)})" if offenders else ""))

    if _failures:
        print(f"{len(_failures)} version check(s) failed.")
        return 1
    print("Version checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
