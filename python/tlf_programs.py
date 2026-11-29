# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
SAS program inventory helpers.

TLF Studio's navigator is driven only by metadata ``Tab_Program_Name`` values.
The template library also contains a few hand-maintained support programs that
must be counted and validated separately from the TLF shell programs.
"""

from __future__ import annotations

import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_generate_sas as G
import tlf_paths as P

ROOT = P.resource_dir()
TEMPLATE_DIR = P.template_dir()

SUPPORT_SAS_PROGRAMS = {
    "setup.sas",
    "m_tlf_pre.sas",
    "rk_ds_post.sas",
    "rk_ds_post_lab.sas",
}


def normalized_sas_name(value: str) -> str:
    return G.file_name(value or "")


def metadata_program_names(metadata: dict) -> set[str]:
    return {
        normalized_sas_name(report.get("tab_program_name") or "")
        for report in metadata.get("reports") or []
        if report.get("tab_program_name")
    }


def classify_sas_file(file_name: str, metadata_names: set[str]) -> str:
    name = normalized_sas_name(file_name)
    if name in SUPPORT_SAS_PROGRAMS:
        return "support"
    if name in metadata_names:
        return "tlf"
    return "other"


def inventory(metadata: dict, template_dir: Path = TEMPLATE_DIR) -> dict:
    metadata_names = metadata_program_names(metadata)
    content_available = Path(template_dir).is_dir()
    files = {
        path.name.lower()
        for path in template_dir.glob("*.sas")
        if path.is_file()
    } if content_available else set()
    tlf_shells = sorted(name for name in files if name in metadata_names)
    support = sorted(name for name in files if name in SUPPORT_SAS_PROGRAMS)
    other = sorted(
        name for name in files
        if classify_sas_file(name, metadata_names) == "other"
    )
    missing = sorted(metadata_names - files)
    return {
        "tlfShellPrograms": tlf_shells,
        "supportUtilityPrograms": support,
        "otherPrograms": other,
        "missingMetadataPrograms": missing,
        "contentAvailable": content_available and bool(files),
        "counts": {
            "tlfShellPrograms": len(tlf_shells),
            "supportUtilityPrograms": len(support),
            "totalSasFiles": len(files),
            "missingMetadataPrograms": len(missing),
            "otherPrograms": len(other),
        },
    }
