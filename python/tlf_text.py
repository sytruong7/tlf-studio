# SPDX-License-Identifier: Apache-2.0
"""Lossless SAS template decoding and repair of lossy imported text."""
from __future__ import annotations

import re
from pathlib import Path

LOST = "\ufffd"
NBSP = "\u00a0"


def decode_sas_bytes(data: bytes) -> str:
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        pass
    try:
        return data.decode("cp1252")
    except UnicodeDecodeError:
        return data.decode("latin-1")


def read_sas_source(path: Path) -> str:
    return decode_sas_bytes(Path(path).read_bytes())


def repair_from_source(damaged: str, source: str) -> str | None:
    if LOST not in damaged or not source:
        return None
    pattern = "".join("(.)" if ch == LOST else re.escape(ch) for ch in damaged)
    matches = {m.group(0) for m in re.finditer(pattern, source)}
    if len(matches) != 1:
        return None
    fixed = matches.pop()
    return None if LOST in fixed else fixed


def repair_leading_indent(segment: str) -> str:
    body = segment.lstrip(LOST)
    return NBSP * (len(segment) - len(body)) + body


def repair_report_text(report: dict, source: str) -> list[tuple[str, str, str]]:
    changes = []

    def walk(node, path):
        if isinstance(node, dict):
            for key, value in node.items():
                sub = f"{path}.{key}" if path else key
                if isinstance(value, str) and LOST in value:
                    fixed = repair_from_source(value, source)
                    if (fixed is None and sub.startswith("tab_box")
                            and LOST not in value.lstrip(LOST)):
                        fixed = repair_leading_indent(value)
                    if fixed is not None:
                        node[key] = fixed
                        changes.append((sub, value, fixed))
                else:
                    walk(value, sub)
        elif isinstance(node, list):
            for index, value in enumerate(node):
                sub = f"{path}[{index}]"
                if isinstance(value, str) and LOST in value:
                    fixed = repair_from_source(value, source)
                    if (fixed is None and sub.startswith("tab_box")
                            and LOST not in value.lstrip(LOST)):
                        fixed = repair_leading_indent(value)
                    if fixed is not None:
                        node[index] = fixed
                        changes.append((sub, value, fixed))
                else:
                    walk(value, sub)

    walk(report, "")
    return changes


def lost_character_paths(report: dict) -> list[str]:
    found = []

    def walk(node, path):
        if isinstance(node, str):
            if LOST in node:
                found.append(path)
        elif isinstance(node, dict):
            for key, value in node.items():
                walk(value, f"{path}.{key}" if path else key)
        elif isinstance(node, list):
            for index, value in enumerate(node):
                walk(value, f"{path}[{index}]")

    walk(report, "")
    return found
