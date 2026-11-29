# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Visible defaults for SAS program generation."""

from __future__ import annotations

import copy
import hashlib
import json
from pathlib import Path

DEFAULT_PROFILE = {
    "name": "default",
    "session": {"init": "%M_INIT;", "clean_start": "%M_DEL_DT_START;",
                "clean_end": "%M_DEL_DT_END;", "pre_macro": "m_tlf_pre"},
    "style": {"ods_style": "TLFSTYLE", "body_title_opt": "0",
              "pointsize": "", "formchar": "|_---|+|---+=|-/\\<>*"},
    "toc": {"infile": "&tocpath.", "tocver": "2", "produce_statements": "Y",
            "reserved_footnotes": 1, "footnote_just": "l",
            "title_guard": "fix"},
    "report": {"indent_opt": "N", "break_opt": "N"},
    "pagebreak": {"groupopt": "Y", "reptype": "Table"},
    "keys": {"subject": "usubjid", "study": "studyid",
             "trtn": "trtn", "trt": "trt"},
    "treatment": {"total_value": 99, "total_label": "Total",
                  "club_value": 98, "club_label": "Combined"},
    "merge": {"generic": "if a;", "desc_param_visit": "if a and b;"},
    "layout": {"span_suffix": " ^{nbspace 33} ^n", "box_nbsp": 2,
               "label_line_extra_indent": 2, "fmt_label_indent": 2,
               "group_spacing": "^n"},
    "summary": {"trans_vars": "NC MEANSTDC MEDIANC RANGEC Q1C_Q3C",
                "q1q3_above_range": True,
                "relabel": {"N:N": "n", "MEANSTD:Mean SD": "Mean (SD)"}},
    "display": {"zero_tidy": True, "cmdecod_semicolon": True,
                "event_count_format": "[{n}]",
                "event_block_offset": 900},
    "desc": {"cellwidth": "2.0in", "trtwidth": "0.5in",
             "lines_per_visit": 4, "max_visits_per_page": 6,
             "indent_with_period": 4, "indent_without_period": 2,
             "column_offset": 0.1, "groupopt": "N", "by_label": "Parameter",
             "box_with_period": "Study Period^{newline}^{nbspace 2}Visit",
             "box_without_period": "Visit"},
    "output": {"dataset": "tlfdata.&valoutnm.",
               "keep": "block aval_label aval_namec trt:"},
}


#: Keys that no longer do anything. Percentage alignment is owned by
#: %M_AVAL_ALLDATA, so the generator never re-pads percentages; an old
#: override that still sets these is ignored (and reported).
RETIRED_KEYS = (("display", "short_100"), ("display", "pad_percent"))


def retired_keys_in(override: dict) -> list[str]:
    found = []
    for section, key in RETIRED_KEYS:
        block = override.get(section)
        if isinstance(block, dict) and key in block:
            found.append(f"{section}.{key}")
    return found


def _strip_retired(override: dict) -> dict:
    for section, key in RETIRED_KEYS:
        block = override.get(section)
        if isinstance(block, dict):
            block.pop(key, None)
    return override


def _normalize_legacy_names(override: dict) -> dict:
    # Import here because the generator also reads generation profiles.
    from tlf_generate_sas import strip_legacy_prefix

    def normalize_values(settings):
        for key, value in settings.items():
            if isinstance(value, dict):
                normalize_values(value)
            elif isinstance(value, str):
                settings[key] = strip_legacy_prefix(value)

    normalize_values(override)
    summary = override.get("summary")
    relabel = summary.get("relabel") if isinstance(summary, dict) else None
    if isinstance(relabel, dict):
        for key in ("N:N", "MEANSTD:Mean SD"):
            legacy_key = "JM_" + key
            if legacy_key in relabel:
                relabel.setdefault(key, relabel.pop(legacy_key))
    return override


def validate_profile(profile) -> list[str]:
    """Validate a complete profile without changing the submitted object."""
    if not isinstance(profile, dict):
        return ["profile must be an object"]
    profile = _strip_retired(copy.deepcopy(profile))
    errors = []

    def validate(value, default, path):
        if path == "summary.relabel":
            if not isinstance(value, dict) or any(
                    not isinstance(key, str) or not key.strip() or not isinstance(text, str)
                    for key, text in value.items()):
                errors.append(f"{path} must be an object with non-empty string keys and string values")
        elif isinstance(default, dict):
            if not isinstance(value, dict):
                errors.append(f"{path or 'profile'} must be an object")
                return
            for key in value:
                if key not in default:
                    errors.append(f"{path + '.' if path else ''}{key} is not a recognized setting")
            for key, expected in default.items():
                child = f"{path}.{key}" if path else key
                if key not in value:
                    errors.append(f"{child} is required")
                else:
                    validate(value[key], expected, child)
        elif isinstance(default, bool):
            if type(value) is not bool:
                errors.append(f"{path} must be a boolean")
        elif isinstance(default, int):
            if type(value) is not int:
                errors.append(f"{path} must be a whole number")
        elif isinstance(default, float):
            if type(value) not in (int, float):
                errors.append(f"{path} must be a number")
        elif not isinstance(value, str):
            errors.append(f"{path} must be a string")

    validate(profile, DEFAULT_PROFILE, "")
    return errors


def override_from(profile: dict) -> dict:
    """Return per-section overrides, retaining changed relabel maps whole."""
    profile = _strip_retired(copy.deepcopy(profile))
    override = {}
    for section, default in DEFAULT_PROFILE.items():
        if isinstance(default, dict):
            values = {key: copy.deepcopy(value) for key, value in profile[section].items()
                      if value != default[key]}
            if values:
                override[section] = values
        elif profile[section] != default:
            override[section] = copy.deepcopy(profile[section])
    return override


def retired_keys_in_file(data_dir: Path) -> list[str]:
    path = Path(data_dir) / "tlf_generation_profile.json"
    if not path.exists():
        return []
    try:
        override = json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        return []
    return retired_keys_in(override) if isinstance(override, dict) else []


def _merge(base: dict, override: dict) -> dict:
    for key, value in override.items():
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            _merge(base[key], value)
        else:
            base[key] = value
    return base


def load_profile(data_dir: Path) -> dict:
    """Deep merge optional ``tlf_generation_profile.json`` over defaults."""
    profile = copy.deepcopy(DEFAULT_PROFILE)
    path = Path(data_dir) / "tlf_generation_profile.json"
    if path.exists():
        override = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(override, dict):
            raise ValueError("Generation profile must be a JSON object.")
        _merge(profile, _normalize_legacy_names(_strip_retired(override)))
    return profile


def profile_hash(profile: dict) -> str:
    return hashlib.sha256(json.dumps(profile, sort_keys=True).encode("utf-8")).hexdigest()
