# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""The release version, read from ``js/tlf-version.js`` (the single source)."""

from __future__ import annotations

import re
import sys
from pathlib import Path


def _root() -> Path:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS)
    return Path(__file__).resolve().parent.parent


VERSION_FILE = _root() / "js" / "tlf-version.js"


def read(path: Path = VERSION_FILE) -> dict:
    """Return ``{"version", "released", "repository"}`` from the JS file."""
    text = Path(path).read_text(encoding="utf-8")
    values = {}
    for key in ("version", "released", "repository"):
        match = re.search(rf"\b{key}\s*:\s*'([^']*)'", text)
        values[key] = match.group(1) if match else ""
    return values


try:
    _VALUES = read()
except OSError:
    _VALUES = {"version": "unknown", "released": "", "repository": ""}

VERSION: str = _VALUES["version"]
RELEASED: str = _VALUES["released"]
REPOSITORY: str = _VALUES["repository"]
