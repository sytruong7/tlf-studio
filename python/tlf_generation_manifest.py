# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- generated SAS freshness manifest.

Each packaged generated SAS file is tied to the report metadata and generator
version that produced it.  The server and CLI use this to avoid serving stale
generated programs after generator, schema or preprocessing logic changes.
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import sys
import threading
import time

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_analysis_spec as A  # noqa: E402
import tlf_generate_sas as G  # noqa: E402
import tlf_schema as S  # noqa: E402
import tlf_validate as V  # noqa: E402
import tlf_log as LOG  # noqa: E402
import tlf_generation_profile as GP  # noqa: E402
import tlf_paths as P  # noqa: E402

MANIFEST_NAME = "tlf_generation_manifest.json"
_LOCK = threading.RLock()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def normalize_protocol_number(value: str) -> str:
    protocol = S.as_text(value).strip()
    return "" if protocol.lower() == "default" else protocol


def canonical_report(report: dict, protocol_number: str = "") -> dict:
    normalized = A.normalize_report(report)
    protocol = normalize_protocol_number(protocol_number)
    return {
        "schema_version": S.SCHEMA_VERSION,
        "analysis_spec_version": A.ANALYSIS_SPEC_VERSION,
        "generation_profile": GP.profile_hash(GP.load_profile(P.work_dir() / "data")),
        "protocol_number": protocol,
        "generator": {
            "name": G.GENERATOR_NAME,
            "version": G.GENERATOR_VERSION,
        },
        "report": normalized,
    }


def report_hash(report: dict, protocol_number: str = "") -> str:
    payload = json.dumps(canonical_report(report, protocol_number),
                         sort_keys=True,
                         separators=(",", ":"), ensure_ascii=True)
    return sha256_text(payload)


def file_hash(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load(generated_dir: Path) -> dict:
    with _LOCK:
        path = generated_dir / MANIFEST_NAME
        if not path.exists():
            return {"version": 1, "generator_version": G.GENERATOR_VERSION,
                    "schema_version": S.SCHEMA_VERSION,
                    "analysis_spec_version": A.ANALYSIS_SPEC_VERSION,
                    "programs": {}}
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {"version": 1, "programs": {}}


def _replace_with_retry(temp: Path, target: Path) -> None:
    last_exc: OSError | None = None
    for attempt in range(5):
        try:
            os.replace(temp, target)
            return
        except PermissionError as exc:
            last_exc = exc
            if attempt == 4:
                break
            time.sleep(0.05)
    if last_exc:
        raise last_exc


def save(generated_dir: Path, manifest: dict) -> None:
    with _LOCK:
        generated_dir.mkdir(parents=True, exist_ok=True)
        manifest["version"] = 1
        manifest["generator"] = G.GENERATOR_LABEL
        manifest["generator_version"] = G.GENERATOR_VERSION
        manifest["schema_version"] = S.SCHEMA_VERSION
        manifest["analysis_spec_version"] = A.ANALYSIS_SPEC_VERSION
        manifest.setdefault("programs", {})
        path = generated_dir / MANIFEST_NAME
        temp = path.with_name(path.name + ".tmp")
        payload = json.dumps(manifest, indent=2, sort_keys=True) + "\n"
        try:
            with temp.open("w", encoding="utf-8") as handle:
                handle.write(payload)
                handle.flush()
                os.fsync(handle.fileno())
            _replace_with_retry(temp, path)
        except OSError as exc:
            try:
                temp.unlink(missing_ok=True)
            except OSError:
                pass
            LOG.event("WARN", f"Could not write generation manifest {path}: {exc}")


def entry_for(report: dict, file_name: str, sas_text: str,
              protocol_number: str = "", generated: bool = True) -> dict:
    normalized = V.normalize_report(report)
    protocol = normalize_protocol_number(protocol_number)
    return {
        "file_name": file_name,
        "tab_number": normalized.get("tab_number", ""),
        "tab_program_name": normalized.get("tab_program_name", ""),
        "report_hash": report_hash(report, protocol),
        "generated_hash": sha256_text(sas_text),
        "generated": generated,
        "generator": G.GENERATOR_LABEL,
        "generator_version": G.GENERATOR_VERSION,
        "schema_version": S.SCHEMA_VERSION,
        "analysis_spec_version": A.ANALYSIS_SPEC_VERSION,
        "protocol_number": protocol,
    }


def update(generated_dir: Path, report: dict, file_name: str,
           sas_text: str, protocol_number: str = "", generated: bool = True) -> dict:
    with _LOCK:
        manifest = load(generated_dir)
        manifest.setdefault("programs", {})[file_name] = entry_for(
            report, file_name, sas_text, protocol_number, generated)
        save(generated_dir, manifest)
        return manifest


def remove(generated_dir: Path, file_name: str) -> None:
    """Forget a program that no longer applies to the study."""
    with _LOCK:
        manifest = load(generated_dir)
        if file_name in manifest.get("programs", {}):
            del manifest["programs"][file_name]
            save(generated_dir, manifest)


def current_status(generated_dir: Path, report: dict, file_name: str,
                   protocol_number: str = "") -> dict:
    status, reason = S.study_status(report)
    if status == "not_applicable":
        return {"current": True, "status": status, "reason": status,
                "detail": reason}
    manifest = load(generated_dir)
    entry = (manifest.get("programs") or {}).get(file_name)
    target = generated_dir / file_name
    if not target.is_file():
        return {"current": False, "reason": "missing_file", "entry": entry}
    if not entry:
        return {"current": False, "reason": "missing_manifest", "entry": entry}
    protocol = normalize_protocol_number(protocol_number)
    expected = report_hash(report, protocol)
    if entry.get("report_hash") != expected:
        return {"current": False, "reason": "metadata_changed", "entry": entry}
    if entry.get("protocol_number") != protocol:
        return {"current": False, "reason": "protocol_changed", "entry": entry}
    if entry.get("generator_version") != G.GENERATOR_VERSION:
        return {"current": False, "reason": "generator_changed", "entry": entry}
    if entry.get("schema_version") != S.SCHEMA_VERSION:
        return {"current": False, "reason": "schema_changed", "entry": entry}
    if entry.get("analysis_spec_version") != A.ANALYSIS_SPEC_VERSION:
        return {"current": False, "reason": "analysis_spec_changed", "entry": entry}
    actual_hash = file_hash(target)
    if entry.get("generated_hash") != actual_hash:
        return {"current": False, "reason": "file_changed", "entry": entry}
    return {"current": True, "reason": "current", "entry": entry}
