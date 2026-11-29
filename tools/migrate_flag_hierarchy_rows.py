# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Move flag-count hierarchy terms into Row_Var and record a file snapshot.

Run from this repository with: python tools/migrate_flag_hierarchy_rows.py
Use --metadata PATH to migrate an isolated copy with the same JSON serializer.
The default save updates the app bootstrap and records a filesystem version;
no Git initialization or commit is performed. Reruns leave files untouched.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "python"))

import tlf_generate_sas as G
import tlf_schema as S

DESCRIPTION = "Move SOC/PT term from Row_Byvar to Row_Var"


def migrate_document(document: dict) -> list[dict]:
    """Mutate only term placement and explicit shell fields; return changes."""
    changes = []
    for report in document.get("reports") or []:
        migrated = []
        for row in report.get("rows") or []:
            var = S.as_text(row.get("row_var")).strip()
            by = S.as_text(row.get("row_byvar")).split()
            if (row.get("row_summary") != "count"
                    or row.get("row_label_line") == "Y"
                    or S.as_text(row.get("row_fmt")).strip()
                    or G.is_dictionary_term_var(var) or not by
                    or not G.DICTIONARY_TERM_RE.match(by[-1])
                    or by[-1].lower() == var.lower()):
                continue
            row["row_var"] = by[-1]
            row["row_byvar"] = " ".join(by[:-1])
            migrated.append(row.get("order"))
        if not migrated:
            continue
        term_rows = [row for row in report.get("rows") or []
                     if row.get("row_summary") == "count"
                     and row.get("row_label_line") != "Y"
                     and G.is_dictionary_term_var(S.as_text(row.get("row_var")))]
        one_level = any(not S.as_text(row.get("row_byvar")).strip() for row in term_rows)
        two_level = any(len(S.as_text(row.get("row_byvar")).split()) == 1
                        for row in term_rows)
        shell_changed = one_level and two_level and report.get("tab_shell_template") != "SOC_PT"
        if one_level and two_level:
            report["tab_shell_template"] = "SOC_PT"
        changes.append({"program": report.get("tab_program_name"),
                        "rows": migrated, "shell_changed": shell_changed})
    return changes


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata", type=Path,
                        default=ROOT / "data" / "tlf_metadata.json")
    args = parser.parse_args(argv)
    path = args.metadata.resolve()
    document = json.loads(path.read_text(encoding="utf-8"))
    changes = migrate_document(document)
    if not changes:
        print("No rows require migration; files unchanged.")
        return 0
    if path == (ROOT / "data" / "tlf_metadata.json").resolve():
        # Explicitly target this checkout, including open-project per-user mode.
        os.environ["TLF_STUDIO_HOME"] = str(ROOT)
        import tlf_cli as C
        import tlf_server
        original = tlf_server.GIT.git_usable
        try:
            tlf_server.GIT.git_usable = lambda *args, **kwargs: False
            C._save_migration(document, C.DEFAULT_DATA, DESCRIPTION,
                              [entry["program"] for entry in changes])
        finally:
            tlf_server.GIT.git_usable = original
    else:
        # Copies use the server's serializer and the same filesystem versions.
        from tlf_versions import VersionStore
        payload = json.dumps(document, indent=2, ensure_ascii=False) + "\n"
        temp = path.with_suffix(".json.tmp")
        temp.write_text(payload, encoding="utf-8")
        temp.replace(path)
        result = VersionStore(path).save(payload, DESCRIPTION)
        if not result.get("ok"):
            raise RuntimeError(result.get("error") or "Could not record snapshot")
    for entry in changes:
        print(f"{entry['program']}: moved {len(entry['rows'])} term row(s)"
              + ("; template=SOC_PT" if entry["shell_changed"] else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
