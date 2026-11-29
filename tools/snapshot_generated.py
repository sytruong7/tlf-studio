# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Write every report's generated SAS with a fixed date and protocol."""

import json
import sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "python"))

import tlf_generate_sas as G  # noqa: E402


def main() -> None:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    document = json.loads((ROOT / "data" / "tlf_metadata.json").read_text(encoding="utf-8"))
    status = {}
    for report in document["reports"]:
        result = G.generate_report(
            report, today=date(2026, 9, 26), protocol_number="DEMO-999-123")
        with (out / result["file_name"]).open("w", encoding="utf-8", newline="") as handle:
            handle.write(result["sas"])
        status[result["file_name"]] = {
            "generated": result["generated"],
            "errors": result["errors"],
        }
    (out / "_status.json").write_text(json.dumps(status, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main()
