# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- local editing server.

    python tlf_studio.py                      # starts this and opens the editor

Editing metadata is the point of TLF Studio, and a browser cannot write to
disk. This is the small local server that lets it: it serves the editor's
static files and exposes a handful of endpoints that read and write the TLF
Studio file, recording every save as a version.

Versions go to Git when Git can be used. When it cannot -- not installed, or
installed but unable to make a repository here -- saves are versioned as dated
copies under ``data/versions/`` instead (see :mod:`tlf_versions`). The editor
is told which, but nothing else changes: the same list, the same viewer, the
same restore. Saving the file itself never depends on either.

It is stdlib only -- ``http.server`` and ``subprocess`` -- so there is nothing
to install and nothing to build. It binds to loopback by default and is not
meant to be exposed; there is no authentication, because the only thing it can
reach is one file in one folder that the person running it already owns.

Endpoints
---------
``GET  /api/state``       everything the editor needs to start
``POST /api/save``        write the TLF Studio file and record a version
``GET  /api/history``     version list, newest first
``GET  /api/version``     the TLF Studio file at one version
``GET  /api/diff``        unified diff between two versions
``POST /api/restore``     bring a version back as a new version
``POST /api/generate``    run the SAS generator (async: true starts a job)
``POST /api/programs-bundle`` bundle SAS programs (async: true starts a job)
``GET  /api/job``         poll progress/result with ?id=<jobId>
``GET  /api/sas``         a generated program's text
``POST /api/qc-template`` compare metadata-generated SAS to template SAS
``POST /api/author``      set the name and e-mail versions are attributed to
``POST /api/protocol``    set the protocol number shown in the editor
``POST /api/git/install`` install Git -- only ever from an explicit user action
``POST /api/shutdown``    stop this local TLF Studio server after replying

Every response is JSON with an ``ok`` flag. Errors carry a message written for
somebody looking at the editor, not at a stack trace.
"""

from __future__ import annotations

import json
import base64
import binascii
import hmac
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path, PurePosixPath, PureWindowsPath
from urllib.parse import urlparse, parse_qs, unquote

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_git as GIT          # noqa: E402
import tlf_versions as FSV     # noqa: E402
import tlf_schema as S         # noqa: E402
import tlf_validate as V       # noqa: E402
import tlf_adam_import as ADAM  # noqa: E402
import tlf_analysis_spec as A  # noqa: E402
import tlf_generate_sas as G   # noqa: E402
import tlf_generation_manifest as M  # noqa: E402
import tlf_toc as TOC          # noqa: E402
import tlf_shells as SHELLS    # noqa: E402
import tlf_programs as PROGS    # noqa: E402
import tlf_qc_template as QC    # noqa: E402
import tlf_log as LOG          # noqa: E402
import tlf_paths as P          # noqa: E402
import tlf_text as T  # noqa: E402
import tlf_generation_profile as GP  # noqa: E402
import tlf_version as VERSION  # noqa: E402
import tlf_run as RUN

RESOURCE_DIR = P.resource_dir()
ROOT = P.work_dir()
MIGRATED_FILES = P.migrate_legacy_state(
    RESOURCE_DIR, ROOT, log=lambda message: LOG.event("INFO", message))
SEEDED_WORK_DIR = P.ensure_seeded(RESOURCE_DIR, ROOT)
DATA_DIR = ROOT / "data"
GENERATED_DIR = ROOT / "generated"
METADATA_FILE = DATA_DIR / "tlf_metadata.json"
GIT_USAGE_FILE = DATA_DIR / "git_usage.json"
PROTOCOL_FILE = ROOT / "protocol.txt"
CURRENT_SELECTIONS_FILE = DATA_DIR / "current_selections.json"
PROGRAM_FOLDER_FILE = DATA_DIR / "program_folder.json"
STUDIES_FILE = DATA_DIR / "studies.json"
LOG.configure(ROOT)
if MIGRATED_FILES:
    LOG.event("INFO", f"migrated {len(MIGRATED_FILES)} files from "
              f"{RESOURCE_DIR} to {ROOT}", "-", "NOTE")

DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 8770
SESSION_TOKEN = secrets.token_urlsafe(32)
TOKEN_HEADER = "X-TLF-Token"
LOOPBACK_HOSTS = ("127.0.0.1", "localhost", "::1")
GIT_NOTICE_CHOICE = "continue_without_git"
VALID_SELECTION_TABS = ("report", "rows", "analysis", "preview", "sas", "history")

#: One writer at a time. Two browser tabs saving at once would otherwise
#: interleave a write and a commit and produce a version that matches neither.
_WRITE_LOCK = threading.Lock()

# Tk folder pickers have to run one at a time, and outside the request thread.
_PICKER_LOCK = threading.Lock()

#: One installer at a time. Package managers take their own locks and fail
#: confusingly when two run together.
_INSTALL_LOCK = threading.Lock()
_CLIENT_LOG_LOCK = threading.Lock()
_CLIENT_LOG_TASKS: dict[str, dict] = {}

MAX_BODY_BYTES = 32 * 1024 * 1024
PROGRAM_NAME_RE = re.compile(r"^[a-z0-9_.-]+\.sas$")
SUPPORT_PROGRAMS = ("m_tlf_pre.sas", "rk_ds_post.sas", "rk_ds_post_lab.sas")
STATIC_RESOURCE_FILES = frozenset({
    "index.html", "favicon.ico", "favicon.svg", "favicon-16.png",
    "favicon-32.png", "apple-touch-icon.png", "tlf_studio.ico"})
STATIC_RESOURCE_DIRS = ("css", "js", "user_manual", "schemas")
# Under user_manual/ only the built manual is served: no source/, README or
# anything a stray copy of the app might leave there.
MANUAL_STATIC_SUFFIXES = (".html", ".css", ".png", ".svg", ".jpg", ".woff2")
STATIC_DATA_FILES = frozenset({
    "tlf_metadata.json", "tlf_schema.json", "tlf_templates.json",
    "tlf_projects.json", "tlf_bootstrap.js"})
PICKER_SCRIPT = r"""
import json
import sys
try:
    import tkinter as tk
    from tkinter import filedialog
except Exception as exc:
    print(json.dumps({"ok": False, "error": str(exc)}))
    raise SystemExit(2)

initial = sys.argv[1] if len(sys.argv) > 1 else ""
try:
    root = tk.Tk()
    root.withdraw()
    root.attributes("-topmost", True)
    path = filedialog.askdirectory(
        initialdir=initial or None,
        mustexist=True,
        title="Select the program folder",
    )
    print(json.dumps({"path": path or ""}))
    root.destroy()
except Exception as exc:
    print(json.dumps({"ok": False, "error": str(exc)}))
    raise SystemExit(1)
"""


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _safe_stream_write(stream, text: str) -> None:
    try:
        if stream is not None:
            stream.write(text)
    except Exception:
        pass


def _console(text: str = "") -> None:
    _safe_stream_write(sys.stdout, text + "\n")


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


def _atomic_write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp")
    with temp.open("w", encoding="utf-8", newline="") as handle:
        handle.write(text)
        handle.flush()
        os.fsync(handle.fileno())
    _replace_with_retry(temp, path)


def _repo() -> GIT.Repo:
    return GIT.Repo(str(ROOT), str(METADATA_FILE)).open()


def _store() -> FSV.VersionStore:
    """The filesystem version store -- the fallback when Git cannot be used."""
    return FSV.VersionStore(METADATA_FILE, str(ROOT))


def _versioning():
    """Pick where versions go, once, and hand back both handles.

    Returns ``(repo, store, using_git)``. ``using_git`` is decided by
    :func:`tlf_git.git_usable`, which is the whole opening sequence and not
    just "is the binary there" -- so a machine with Git installed but a folder
    it cannot make a repository in falls through to snapshots instead of
    silently saving without history.

    The repository is opened once here and reused, because opening it costs
    several Git processes and every endpoint would otherwise pay for it twice.
    """
    repo = _repo()
    using_git = GIT.git_usable(str(ROOT), str(METADATA_FILE), repo=repo)
    return repo, _store(), using_git


def _read_json_file(path: Path, fallback=None):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return fallback


def _read_git_usage() -> dict:
    payload = _read_json_file(GIT_USAGE_FILE, {})
    if not isinstance(payload, dict):
        return {}
    if not (payload.get("continue_without_git") is True or
            payload.get("choice") == GIT_NOTICE_CHOICE):
        return {}
    return payload


def _write_git_usage(choice: str) -> dict:
    if choice != GIT_NOTICE_CHOICE:
        raise ValueError("Unsupported Git preference.")
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    payload = {
        "choice": choice,
        "continue_without_git": True,
        "updated_at": datetime.now(timezone.utc)
        .replace(microsecond=0).isoformat().replace("+00:00", "Z"),
    }
    target = GIT_USAGE_FILE
    temp = target.with_suffix(".json.tmp")
    temp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    temp.replace(target)
    return payload


def _read_protocol() -> str:
    try:
        return PROTOCOL_FILE.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def _read_user_profile() -> dict:
    def looks_like_email(value: str) -> bool:
        return "@" in value and "." in value.rsplit("@", 1)[-1]

    name = ""
    email = ""
    path = ROOT / GIT.USER_NAME_FILE
    try:
        if path.is_file():
            for raw in path.read_text(encoding="utf-8", errors="ignore").splitlines():
                line = raw.strip()
                if not line:
                    continue
                label, _, value = line.partition(":")
                if value.strip():
                    label, value = label.strip().lower(), value.strip()
                else:
                    label, value = "", line
                if label in ("name", "user name", "username", "full name"):
                    name = name or value
                elif label in ("email", "e-mail"):
                    email = email or value
                elif looks_like_email(value) or GIT.valid_author_email(value):
                    email = email or value
                else:
                    name = name or value
    except OSError:
        pass
    return {
        "configured": bool(name),
        "name": name,
        "email": email,
    }


def _profile_key(profile: dict) -> str:
    email = S.as_text(profile.get("email")).strip().lower()
    if email:
        return email
    return S.as_text(profile.get("name")).strip().lower()


def _read_current_selections() -> dict:
    payload = _read_json_file(CURRENT_SELECTIONS_FILE, {})
    if not isinstance(payload, dict):
        return {"users": {}}
    users = payload.get("users")
    if not isinstance(users, dict):
        payload["users"] = {}
    return payload


def _write_current_selections(payload: dict) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    target = CURRENT_SELECTIONS_FILE
    temp = target.with_suffix(".json.tmp")
    temp.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n",
                    encoding="utf-8")
    temp.replace(target)


def _normalize_selection_tab(value: str) -> str:
    tab = S.as_text(value).strip()
    if tab == "file":
        tab = "history"
    return tab if tab in VALID_SELECTION_TABS else "report"


def _migrate_current_selection_profile(old_profile: dict, new_profile: dict) -> None:
    """Move the remembered location when a saved user's e-mail changes.

    Current selections are keyed by e-mail when one exists. If the same named
    profile changes only that stable contact value, carry the old selection
    forward rather than making the user start from the default report again.
    """
    if not (old_profile.get("configured") and new_profile.get("configured")):
        return
    old_key = _profile_key(old_profile)
    new_key = _profile_key(new_profile)
    if not old_key or not new_key or old_key == new_key:
        return
    old_name = S.as_text(old_profile.get("name")).strip().lower()
    new_name = S.as_text(new_profile.get("name")).strip().lower()
    if not old_name or old_name != new_name:
        return

    payload = _read_current_selections()
    users = payload.get("users") or {}
    if old_key not in users:
        return
    if new_key not in users:
        users[new_key] = users[old_key]
    users[new_key]["user_name"] = S.as_text(new_profile.get("name"))
    del users[old_key]
    payload["users"] = users
    _write_current_selections(payload)


def _current_selection_for_profile(profile: dict) -> dict | None:
    if not profile.get("configured"):
        return None
    key = _profile_key(profile)
    if not key:
        return None
    entry = (_read_current_selections().get("users") or {}).get(key)
    if not isinstance(entry, dict):
        return None
    selected_tlf = entry.get("selected_tlf")
    selected_tab = entry.get("selected_tab")
    if not isinstance(selected_tlf, dict):
        selected_tlf = {}
    selected_tab = _normalize_selection_tab(selected_tab)
    return {
        "selected_tlf": {
            "tlf_number": S.normalize_tlf_number(
                selected_tlf.get("tlf_number")),
            "program_name": S.as_text(selected_tlf.get("program_name")),
        },
        "selected_tab": selected_tab,
    }


def _save_current_selection(body: dict) -> dict:
    profile = _read_user_profile()
    if not profile.get("configured"):
        return {"saved": False, "reason": "No saved User Profile is configured."}
    key = _profile_key(profile)
    if not key:
        return {"saved": False, "reason": "No saved User Profile is configured."}

    selected_tlf = body.get("selected_tlf") or {}
    if not isinstance(selected_tlf, dict):
        selected_tlf = {}
    selected_tab = _normalize_selection_tab(body.get("selected_tab"))

    payload = _read_current_selections()
    users = payload.setdefault("users", {})
    users[key] = {
        "user_name": S.as_text(profile.get("name")),
        "selected_tlf": {
            "tlf_number": S.normalize_tlf_number(
                selected_tlf.get("tlf_number")),
            "program_name": S.as_text(selected_tlf.get("program_name")),
        },
        "selected_tab": selected_tab,
        "updated_at": datetime.now(timezone.utc)
        .replace(microsecond=0).isoformat().replace("+00:00", "Z"),
    }
    _write_current_selections(payload)
    return {"saved": True, "currentSelection": _current_selection_for_profile(profile)}


def _write_protocol(value: str) -> str:
    protocol = S.as_text(value).strip()
    _atomic_write_text(PROTOCOL_FILE, protocol + ("\n" if protocol else ""))
    return protocol


def _mapped_drives() -> dict[str, str]:
    if os.name != "nt":
        return {}
    import ctypes

    try:
        connection = ctypes.WinDLL("mpr").WNetGetConnectionW
        connection.argtypes = [ctypes.c_wchar_p, ctypes.c_wchar_p,
                               ctypes.POINTER(ctypes.c_ulong)]
        connection.restype = ctypes.c_ulong
        drives = {}
        for letter in "ABCDEFGHIJKLMNOPQRSTUVWXYZ":
            buffer = ctypes.create_unicode_buffer(32768)
            size = ctypes.c_ulong(len(buffer))
            drive = f"{letter}:"
            if connection(drive, buffer, ctypes.byref(size)) == 0:
                drives[drive] = buffer.value.rstrip("\\")
        return drives
    except (OSError, AttributeError):
        return {}


def _to_mapped_drive(path: str) -> str:
    normalized = path.replace("/", "\\")
    if normalized[:8].upper() == "\\\\?\\UNC\\":
        normalized = "\\\\" + normalized[8:]
    if not normalized.startswith("\\\\"):
        return path
    matches = []
    for drive, share in _mapped_drives().items():
        share = share.replace("/", "\\").rstrip("\\")
        if (normalized.casefold() == share.casefold() or
                normalized.casefold().startswith(share.casefold() + "\\")):
            matches.append((drive, share))
    if not matches:
        return path
    drive, share = sorted(matches, key=lambda item: (-len(item[1]), item[0]))[0]
    rest = normalized[len(share):]
    return drive + (rest or "\\")


def _read_program_folder() -> str:
    payload = _read_json_file(PROGRAM_FOLDER_FILE, {})
    if not isinstance(payload, dict):
        return ""
    return _to_mapped_drive(S.as_text(payload.get("folder")).strip())


def _read_studies() -> dict:
    empty = {"active": "", "studies": []}
    payload = _read_json_file(STUDIES_FILE, empty)
    if (not isinstance(payload, dict) or not isinstance(payload.get("active"), str)
            or not isinstance(payload.get("studies"), list)):
        return empty
    studies = []
    for item in payload["studies"]:
        if (not isinstance(item, dict) or not isinstance(item.get("name"), str)
                or not item["name"].strip() or len(item["name"]) > 60
                or not isinstance(item.get("folder"), str) or not item["folder"].strip()):
            return empty
        studies.append({"name": item["name"].strip(),
                        "folder": _to_mapped_drive(item["folder"].strip())})
    return {"active": payload["active"], "studies": studies}


def _remember_study(name: str, folder: Path) -> None:
    payload = _read_studies()
    study = {"name": name, "folder": _to_mapped_drive(str(folder))}
    for index, item in enumerate(payload["studies"]):
        if item["name"].casefold() == name.casefold():
            payload["studies"][index] = study
            break
    else:
        payload["studies"].append(study)
    payload["active"] = name
    _atomic_write_text(STUDIES_FILE, json.dumps(payload, indent=2) + "\n")


def api_active_study(query: dict, body: dict) -> tuple:
    name = body.get("name")
    if not isinstance(name, str):
        return {"ok": False, "error": "Unknown study name."}, HTTPStatus.BAD_REQUEST
    with _WRITE_LOCK:
        payload = _read_studies()
        study = next((item for item in payload["studies"]
                      if item["name"].casefold() == name.strip().casefold()), None)
        if study is None:
            return {"ok": False, "error": "Unknown study name."}, HTTPStatus.BAD_REQUEST
        try:
            folder = _validate_local_folder(study["folder"])
        except ValueError as exc:
            return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
        payload["active"] = study["name"]
        study["folder"] = str(folder)
        _write_program_folder(folder)
        _atomic_write_text(STUDIES_FILE, json.dumps(payload, indent=2) + "\n")
        return {"ok": True, "folder": str(folder), "studies": payload}, HTTPStatus.OK


def _write_program_folder(folder: Path) -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    payload = {
        "folder": str(folder),
        "updated": datetime.now(timezone.utc)
        .replace(microsecond=0).isoformat().replace("+00:00", "Z"),
    }
    temp = PROGRAM_FOLDER_FILE.with_suffix(".json.tmp")
    temp.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    temp.replace(PROGRAM_FOLDER_FILE)


def _write_metadata(document: dict) -> str:
    """Write the TLF Studio file and return exactly what was written.

    Written to a sibling temp file and moved into place so a failure halfway
    through cannot leave a truncated file where the metadata used to be. The
    text comes back so a snapshot can be a copy of the bytes on disk rather
    than a second serialisation of the same object.
    """
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(document, indent=2, ensure_ascii=False) + "\n"
    temp = METADATA_FILE.with_suffix(".json.tmp")
    temp.write_text(payload, encoding="utf-8")
    temp.replace(METADATA_FILE)
    return payload


def _normalize_tlf_numbers(document: dict) -> int:
    changed = 0
    for report in document.get("reports") or []:
        if not isinstance(report, dict):
            continue
        normalized = S.normalize_tlf_number(report.get("tab_number", ""))
        if normalized != S.as_text(report.get("tab_number", "")).strip():
            changed += 1
        report["tab_number"] = normalized
    return changed


def _write_bootstrap(document: dict) -> None:
    """Refresh the file:// fallback so it never lags behind a save."""
    try:
        import tlf_import_excel as IMPORTER
        IMPORTER.write_bootstrap(DATA_DIR, {
            "metadata": document,
            "schema": _read_json_file(DATA_DIR / "tlf_schema.json", {}),
            "templates": _read_json_file(DATA_DIR / "tlf_templates.json", {}),
            "projects": _read_json_file(DATA_DIR / "tlf_projects.json", {}),
        })
    except Exception:
        # The fallback is a convenience; failing to refresh it must never fail
        # a save that has already been written and committed.
        pass


def _validation_summary(document: dict) -> dict:
    reports = document.get("reports") or []
    numbers = [S.normalize_tlf_number(r.get("tab_number")) for r in reports]
    programs = [r.get("tab_program_name", "") for r in reports]
    errors = warnings = 0
    per_report = {}
    for report in reports:
        issues = V.validate_report(report, numbers, programs)
        summary = V.summarize(issues)
        errors += summary["errors"]
        warnings += summary["warnings"]
        per_report[S.normalize_tlf_number(report.get("tab_number"))] = summary
    return {"errors": errors, "warnings": warnings, "reports": per_report}


def _migrate_document(document: dict) -> dict:
    try:
        return A.migrate_document(document, P.template_dir())
    except Exception as exc:
        LOG.exception("-", exc, "metadata migration")
        return document


def _template_count() -> int:
    templates = P.template_dir()
    return len(list(templates.glob("*.sas"))) if templates.is_dir() else 0


def _log_template_inventory() -> int:
    templates = P.template_dir()
    count = _template_count()
    LOG.event("INFO" if count else "ERROR",
              f"templates dir={templates} sas_templates={count}",
              "-", "NOTE")
    return count


def _protocol_number(document: dict | None = None, explicit: str = "") -> str:
    value = S.as_text(explicit).strip()
    if not value:
        value = _read_protocol()
    if not value and isinstance(document, dict):
        value = S.as_text(document.get("project_id")).strip()
    return "" if value.lower() == "default" else value


def _require_protocol(document: dict | None = None, explicit: str = "") -> str:
    if document is not None:
        V.require_unique_program_names(document)
    value = _protocol_number(document, explicit)
    if not value:
        raise ValueError(
            "Protocol Number is required before generating SAS programs or "
            "TLF shells."
        )
    return value


def _validate_program_name(name: object) -> str:
    value = S.as_text(name).strip()
    if (not value or "/" in value or "\\" in value or ".." in value or
            value.startswith(".") or not PROGRAM_NAME_RE.match(value)):
        raise ValueError(f"Invalid SAS program name: {value or '(blank)'}")
    return value


def _program_report_lookup(document: dict) -> dict[str, dict]:
    lookup: dict[str, dict] = {}
    for report in document.get("reports") or []:
        name = G.file_name(report.get("tab_program_name") or
                           report.get("tab_number") or "")
        if name:
            lookup[name] = report
    return lookup


def _generate_one(report: dict, protocol: str) -> dict:
    result = G.generate_report(report, protocol_number=protocol)
    if result.get("skipped", False):
        M.remove(GENERATED_DIR, result["file_name"])
        (GENERATED_DIR / result["file_name"]).unlink(missing_ok=True)
        return result
    GENERATED_DIR.mkdir(parents=True, exist_ok=True)
    target = GENERATED_DIR / result["file_name"]
    _atomic_write_text(target, result["sas"])
    M.update(GENERATED_DIR, report, result["file_name"], result["sas"],
             protocol, generated=result["generated"])
    return result


def _scan_support_dependencies(content: str, dependencies: set[str]) -> None:
    source = str(content or "").lower()
    if "rk_ds_post.sas" in source:
        dependencies.add("rk_ds_post.sas")
    if "rk_ds_post_lab.sas" in source:
        dependencies.add("rk_ds_post_lab.sas")


def _load_support_dependencies(entries: list[dict]) -> list[dict]:
    dependencies = {"m_tlf_pre.sas"}
    for entry in entries:
        _scan_support_dependencies(entry.get("content", ""), dependencies)

    support: list[dict] = []
    loaded: set[str] = set()
    while True:
        pending = [name for name in SUPPORT_PROGRAMS
                   if name in dependencies and name not in loaded]
        if not pending:
            return support
        for name in pending:
            path = P.template_dir() / name
            if not path.is_file():
                support.append({
                    "fileName": name,
                    "status": "failed",
                    "kind": "support",
                    "tabNumber": "",
                    "warnings": [],
                    "errors": [f"Required support program {name} was not found."],
                })
                loaded.add(name)
                continue
            content = T.read_sas_source(path)
            support.append({
                "fileName": name,
                "content": content,
                "status": "pending",
                "kind": "support",
                "tabNumber": "",
                "warnings": [],
                "errors": [],
            })
            loaded.add(name)
            _scan_support_dependencies(content, dependencies)


MACRO_DESTINATION = "destination folder"
PROGRAM_LOCATION = "study location"


def _validate_local_folder(value: object, label: str = PROGRAM_LOCATION) -> Path:
    """A folder the user typed: absolute, local (no UNC path) and existing.

    ``label`` names it in messages: "destination folder" for Save SAS Macros,
    "study location" for Save Study Programs. Missing folders are never
    created: a typo would silently make a stray folder.
    """
    raw = _to_mapped_drive(S.as_text(value).strip())
    if not raw:
        saving = "SAS macros" if label == MACRO_DESTINATION else "SAS programs"
        raise ValueError(f"Choose a {label} before saving {saving}.")
    folder = Path(raw)
    if not folder.is_absolute() and not PureWindowsPath(raw).is_absolute():
        raise ValueError(f"The {label} must be an absolute path.")
    normalized = raw.replace("/", "\\")
    if normalized.startswith("\\\\"):
        device = normalized.startswith(("\\\\?\\", "\\\\.\\"))
        if not device or normalized[4:8].upper() == "UNC\\":
            raise ValueError(rf"The {label} uses a network UNC path. Use a mapped drive path, such as C:\StudyData.")
    if not folder.is_dir():
        raise ValueError(f"The {label} {raw} does not exist. "
                         "Create it first or choose another folder.")
    return Path(os.path.abspath(folder))


def _validate_export_folder(value: object, label: str = PROGRAM_LOCATION) -> Path:
    folder = _validate_local_folder(value, label=label)
    generated = GENERATED_DIR.resolve()
    resolved = folder.resolve()
    exact, trees = _refused_export_roots()
    if resolved in exact or any(resolved == t or t in resolved.parents
                                for t in trees):
        raise ValueError("Choose a project folder, not a system, home or "
                         "TLF Studio folder.")
    try:
        resolved.relative_to(generated)
        raise ValueError("Choose a folder outside TLF Studio's generated folder.")
    except ValueError as exc:
        if str(exc).startswith("Choose a folder"):
            raise
    try:
        with tempfile.NamedTemporaryFile(dir=folder, prefix=".tlf-studio-",
                                         suffix=".tmp", delete=True):
            pass
    except OSError as exc:
        target = "folder" if label == PROGRAM_LOCATION else label
        raise ValueError(f"The {target} is not writable: {exc}") from exc
    return folder


def _validate_run_folder(value: object, create_generated: bool = False) -> Path:
    folder = Path(S.as_text(value).strip())
    generated = GENERATED_DIR.resolve()
    try:
        in_generated_folder = folder.is_absolute() and folder.resolve() == generated
    except (OSError, RuntimeError):
        in_generated_folder = False
    if in_generated_folder:
        if not generated.is_dir():
            if not create_generated or generated.exists():
                raise ValueError("Generate SAS first, then Run Programs.")
            try:
                GENERATED_DIR.mkdir(parents=True, exist_ok=True)
            except OSError as exc:
                raise ValueError(f"Could not create the generated folder: {exc}") from exc
        return generated
    return _validate_export_folder(value)


def _refused_export_roots() -> tuple[set, tuple]:
    """Return exact folders and folder trees refused for program export."""
    home = Path.home().resolve()
    exact = {home, Path(home.anchor).resolve(), ROOT.resolve(),
             RESOURCE_DIR.resolve()}
    trees = []
    if os.name == "nt":
        for var in ("SystemRoot", "ProgramFiles", "ProgramFiles(x86)",
                    "ProgramData"):
            if os.environ.get(var):
                trees.append(Path(os.environ[var]).resolve())
    else:
        trees += [Path(p) for p in ("/etc", "/bin", "/sbin", "/usr", "/boot",
                                    "/dev", "/proc", "/sys", "/System",
                                    "/Library", "/private/etc")]
    return exact, tuple(trees)


def _index_sas_targets(root: Path) -> dict[str, list[dict]]:
    index: dict[str, list[dict]] = {}
    for current, dirnames, filenames in os.walk(root, followlinks=False):
        dirnames[:] = [d for d in dirnames
                       if not d.startswith(".") and d.lower() not in ("_not_applicable", "archive") and
                       not (Path(current) / d).is_symlink()]
        current_path = Path(current)
        rel_dir_path = current_path.relative_to(root)
        rel_dir = ("" if str(rel_dir_path) == "."
                   else PurePosixPath(*rel_dir_path.parts).as_posix())
        for filename in filenames:
            if filename.startswith(".") or not filename.lower().endswith(".sas"):
                continue
            index.setdefault(filename.lower(), []).append({
                "dir": rel_dir,
                "fileName": filename,
            })
    return index


def _relative_sas_path(rel_dir: str, filename: str) -> str:
    if rel_dir:
        return PurePosixPath(rel_dir, filename).as_posix()
    return PurePosixPath(filename).as_posix()


def _resolve_target(root: Path, index: dict[str, list[dict]], file_name: str
                    ) -> tuple[str, Path | None, list[str]]:
    matches = index.get(file_name.lower(), [])
    if len(matches) > 1:
        paths = [_relative_sas_path(match["dir"], match["fileName"])
                 for match in matches]
        return "", None, paths
    if matches:
        rel_path = _relative_sas_path(matches[0]["dir"], matches[0]["fileName"])
    else:
        rel_path = _relative_sas_path("", file_name)
    target = root / Path(*PurePosixPath(rel_path).parts)
    try:
        target.resolve().relative_to(root.resolve())
    except ValueError:
        return rel_path, None, [rel_path]
    return rel_path, target, []



def _root_target(root: Path, index: dict[str, list[dict]], file_name: str
                 ) -> tuple[str, Path | None, list[str]]:
    matches = index.get(file_name.lower(), [])
    roots = [match for match in matches if match["dir"] == ""]
    exact = next((match for match in roots if match["fileName"] == file_name), None)
    chosen = exact or (roots[0] if roots else None)
    rel = chosen["fileName"] if chosen else file_name
    others = [_relative_sas_path(match["dir"], match["fileName"])
              for match in matches if match["dir"] != ""]
    target = root / rel
    try:
        target.resolve().relative_to(root.resolve())
    except ValueError:
        return rel, None, others
    return rel, target, others


def _target_uses_crlf(target: Path) -> bool:
    if not target.exists() or not target.is_file():
        return False
    try:
        data = target.read_bytes()
    except OSError:
        return False
    return b"\r\n" in data


def _archive_program_file(target: Path, root: Path) -> Path:
    archive = root / "archive"
    archive.mkdir(exist_ok=True)
    try:
        archive.resolve().relative_to(root.resolve())
    except ValueError as exc:
        raise OSError("Archive folder is outside the selected folder.") from exc
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    stem = f"{target.stem}_{stamp}"
    archived = archive / f"{stem}.sas"
    number = 2
    while archived.exists():
        archived = archive / f"{stem}_{number}.sas"
        number += 1
    os.replace(target, archived)
    return archived


def _find_orphan_programs(folder: Path, target_index: dict, document: dict) -> list[str]:
    known = {G.file_name(S.as_text(report.get("tab_program_name"))).lower()
             for report in document.get("reports") or []}
    known.update(name.lower() for name in SUPPORT_PROGRAMS)
    orphans = []
    for name, matches in target_index.items():
        if name.lower() in known:
            continue
        for match in matches:
            rel = _relative_sas_path(match["dir"], match["fileName"])
            _, target, _ = _resolve_target(folder, {name: [match]}, name)
            if (target is None or target.is_symlink()
                    or any(parent.is_symlink() for parent in target.parents
                           if parent != folder and parent.is_relative_to(folder))):
                continue
            try:
                with target.open(encoding="utf-8-sig", errors="replace") as source:
                    opening = "".join(source.readline() for _ in range(40))
            except OSError:
                continue
            header, delimiter, _ = opening.partition("*/")
            if (delimiter and header.lstrip().startswith("/*")
                    and re.search(r"(?m)^\s*\*?\s*GENERATED BY:[ \t]*TLF Studio\b[^\n]*$", header)
                    and re.search(r"(?im)^\s*\*?\s*PROGRAM NAME:[ \t]*"
                                  + re.escape(match["fileName"]) + r"[ \t]*\r?$", header)):
                orphans.append(rel)
    return orphans


def _write_program_file(target: Path, content: str, root: Path) -> tuple[str, str]:
    text = str(content or "")
    if _target_uses_crlf(target):
        text = text.replace("\r\n", "\n").replace("\n", "\r\n")
    data = text.encode("utf-8")
    existed = target.exists()
    if existed and target.read_bytes() == data:
        return "unchanged", ""
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_suffix(".sas.tmp")
    archived = None
    try:
        temp.write_bytes(data)
        if existed:
            archived = _archive_program_file(target, root)
        try:
            os.replace(temp, target)
        except OSError:
            if archived is not None:
                os.replace(archived, target)
            raise
    except ValueError as exc:
        raise OSError("Archive folder is outside the selected folder.") from exc
    finally:
        temp.unlink(missing_ok=True)
    return ("updated", archived.relative_to(root).as_posix()) if existed else ("created", "")


def _git_setup_payload() -> dict:
    """What the editor needs to talk about Git at startup rather than at save.

    Missing Git is a setup problem, and a setup problem should be visible
    before the work, not after it. ``canAttemptInstall`` says whether this
    machine has a package manager we could drive; it never means anything has
    been installed, and nothing is installed without the user asking.
    """
    installed = GIT.is_installed()
    if installed:
        return {"required": False, "installed": True,
                "canAttemptInstall": False, "gitVersion": GIT.version(),
                "hint": {}, "continueWithoutGit": bool(_read_git_usage())}
    hint = GIT.install_hint()
    return {
        "required": True,
        "installed": False,
        "canAttemptInstall": bool(hint.get("automatic")),
        "gitVersion": "",
        "hint": hint,
        "continueWithoutGit": bool(_read_git_usage()),
    }


def _state_payload(history_limit: int = 30) -> dict:
    document = _read_json_file(METADATA_FILE, {"version": 1, "reports": []})
    _normalize_tlf_numbers(document)
    document = _migrate_document(document)
    user_profile = _read_user_profile()
    repo, store, using_git = _versioning()
    history = repo.history(history_limit) if using_git \
        else store.history(history_limit)
    git_status = repo.status()
    git_status["storage"] = "git" if using_git else "files"
    if not using_git:
        # Versioning is not off -- it has moved. The editor says so rather
        # than telling somebody their saves are unversioned when they are not.
        git_status["versionsDir"] = str(store.dir)
    return {
        "ok": True,
        "server": {
            "mode": "server",
            "appVersion": VERSION.VERSION,
            "root": str(ROOT),
            "workDir": str(ROOT),
            "resourceDir": str(RESOURCE_DIR),
            "frozen": bool(getattr(sys, "frozen", False)),
            "contentDir": str(P.content_dir()),
            "contentAvailable": P.content_available(),
            "templateDir": str(P.template_dir()),
            "templateCount": _template_count(),
            "metadataFile": str(METADATA_FILE),
            "generatedDir": str(GENERATED_DIR),
            "programFolder": _read_program_folder(),
            "logFile": str(LOG.LOG_FILE),
        },
        "metadata": document,
        "schema": _read_json_file(DATA_DIR / "tlf_schema.json", {}),
        "templates": _read_json_file(DATA_DIR / "tlf_templates.json", {}),
        "projects": _read_json_file(DATA_DIR / "tlf_projects.json", {}),
        "git": git_status,
        "gitSetup": _git_setup_payload(),
        "protocol": _read_protocol(),
        "studies": _read_studies(),
        "userProfile": user_profile,
        "currentSelection": _current_selection_for_profile(user_profile),
        "storage": git_status["storage"],
        "history": history.get("commits", []),
        "validation": _validation_summary(document),
        "sasPrograms": PROGS.inventory(document),
    }


# ---------------------------------------------------------------------------
# Endpoint handlers
# ---------------------------------------------------------------------------

def _int_param(query: dict, name: str, default: int) -> int:
    """Read an integer query parameter, defaulting blank values and clamping to 1–1000."""
    raw = query.get(name, [""])[0]
    if raw == "":
        return default
    try:
        return max(1, min(1000, int(raw)))
    except (ValueError, TypeError):
        raise ValueError(f"Invalid {name}: {str(raw)[:40]!r}; expected an integer.") from None


def api_state(query: dict, body: dict) -> tuple:
    try:
        limit = _int_param(query, "limit", 30)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    return _state_payload(limit), HTTPStatus.OK


RUN_SETTINGS_FILE = "tlf_run_settings.json"
DEFAULT_RUN_SETTINGS = {"sasPath": "sas", "sasOptions": "", "mode": "sequential", "maxJobs": 2,
                        "completionSound": True}


def load_run_settings() -> dict:
    stored = _read_json_file(DATA_DIR / RUN_SETTINGS_FILE, {})
    if not isinstance(stored, dict):
        stored = {}
    return {key: stored.get(key, value) for key, value in DEFAULT_RUN_SETTINGS.items()}


def validate_run_settings(body) -> list[str]:
    if not isinstance(body, dict):
        return ["settings must be an object"]
    values = {**DEFAULT_RUN_SETTINGS, **body}
    errors = []
    for key in ("sasPath", "sasOptions"):
        if not isinstance(values[key], str):
            errors.append(f"{key} must be a string")
    if values["mode"] not in ("sequential", "simultaneous"):
        errors.append("mode must be sequential or simultaneous")
    if type(values["maxJobs"]) is not int or not 1 <= values["maxJobs"] <= 16:
        errors.append("maxJobs must be a whole number from 1 to 16")
    if not isinstance(values["completionSound"], bool):
        errors.append("completionSound must be a boolean")
    return errors


def api_run_programs(query: dict, body: dict, progress=None) -> tuple:
    try:
        folder = _validate_run_folder(body.get("folder"),
                                      create_generated=body.get("regenerate") is True)
        raw = body.get("programs")
        if not isinstance(raw, list) or not raw:
            raise ValueError("Select at least one TLF before running programs.")
        names = list(dict.fromkeys(_validate_program_name(name) for name in raw))
        settings = load_run_settings()
        errors = validate_run_settings(settings)
        if errors:
            raise ValueError("Run SAS settings: " + "; ".join(errors))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    with LOG.task("run-programs", "run SAS programs", folder=str(folder), programs=len(names),
                  mode=settings["mode"], maxJobs=settings["maxJobs"],
                  sasPath=settings["sasPath"], sasOptions=settings["sasOptions"]) as task:
        if RUN.resolve_executable(settings["sasPath"]) is None:
            message = (f"SAS executable '{settings['sasPath']}' was not found. "
                       "Set the full path to sas.exe (or the sas script) in Run SAS settings.")
            task.failure(message)
            return {"ok": False, "error": message}, HTTPStatus.BAD_REQUEST
        generation = None
        not_generated = {}
        if body.get("regenerate") is True:
            protocol = body.get("protocolNumber", "")
            if folder == GENERATED_DIR.resolve():
                document = _read_json_file(METADATA_FILE, {"reports": []})
                _normalize_tlf_numbers(document)
                try:
                    protocol = _require_protocol(document, protocol)
                except ValueError as exc:
                    return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
                lookup = _program_report_lookup(document)
                results = {}
                counts = {"generated": 0, "failed": 0, "skipped": 0}
                with _WRITE_LOCK:
                    for name in names:
                        report = lookup.get(name)
                        status = "failed"
                        errors = [f"No report matches {name}."]
                        if report is not None:
                            try:
                                result = _generate_one(report, protocol)
                            except OSError as exc:
                                errors = [f"Could not generate {name}: {exc}"]
                            else:
                                errors = result["errors"]
                                if result.get("skipped"):
                                    status = "skipped"
                                elif result["generated"]:
                                    status = "generated"
                        results[name] = {"status": status, "errors": errors}
                        counts[status] += 1
                generation = {"counts": counts}
                runnable = {"generated"}
            else:
                payload, status = api_generate_to_folder({}, {
                    "folder": str(folder), "programs": names, "protocolNumber": protocol,
                })
                if status != HTTPStatus.OK:
                    return payload, status
                generation = {"counts": payload["counts"]}
                if "toc" in payload:
                    generation["toc"] = payload["toc"]
                results = {item["fileName"]: item for item in payload["files"]
                           if item.get("kind") == "tlf" or item["status"] == "not_applicable"}
                runnable = {"created", "updated", "unchanged"}
            for name in names:
                result = results.get(name, {})
                if result.get("status") in runnable:
                    continue
                errors = result.get("errors") or []
                if result.get("status") in {"not_applicable", "skipped"}:
                    message = "Not applicable"
                else:
                    message = "Could not generate program."
                not_generated[name] = {"fileName": name, "status": "not_generated",
                                       "error": errors[0] if errors else message}

        index = _index_sas_targets(folder)
        paths = []
        for name in names:
            if name in not_generated:
                continue
            rel, target, _ = _root_target(folder, index, name)
            entry = {"fileName": name, "relativePath": rel, "path": target}
            if target is None:
                entry["status"] = "error"
                entry["error"] = "Resolved program is outside the selected folder."
            elif not target.is_file():
                entry["status"] = "missing"
                entry["error"] = f"Not found in {folder}. Save Programs first."
            paths.append(entry)
        script = None
        files = []
        if paths:
            try:
                script = RUN.write_run_script(folder, settings,
                                              [entry["path"] for entry in paths if not entry.get("status")])
            except OSError as exc:
                message = f"Could not write run script: {exc}"
                task.failure(message)
                return {"ok": False, "error": message}, HTTPStatus.INTERNAL_SERVER_ERROR
            task.info(f"script {script}")
            files = RUN.run_programs(paths, settings, progress, script=script)
        counts = {status: sum(item["status"] == status for item in files)
                  for status in ("ok", "error", "missing", "ambiguous")}
        if generation is not None:
            counts["not_generated"] = len(not_generated)
            ran = iter(files)
            files = [not_generated[name] if name in not_generated else next(ran) for name in names]
        for item in files:
            if item["status"] == "ok":
                task.info(f"{item['fileName']} ok exit={item['exitCode']} "
                          f"{item['elapsed']}s log={item['log']}")
            else:
                task.failure(f"{item['fileName']} {item['status']}: "
                             f"{item.get('error', '')} exit={item.get('exitCode')}")
                for line in item.get("output", "").splitlines()[-5:]:
                    task.failure(line)
            if item.get("command"):
                task.detail(item["command"])
        task.count(**counts)
        response = {"ok": True, "folder": str(folder), "files": files, "counts": counts,
                    "script": str(script) if script is not None else ""}
        if generation is not None:
            response["generation"] = generation
        return response, HTTPStatus.OK


def api_rtf(query: dict, body: dict) -> tuple:
    try:
        program = _validate_program_name(body.get("program"))
        run_folder = body.get("folder") or _read_program_folder() or str(GENERATED_DIR)
        folder = _validate_run_folder(run_folder)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    _, target, _ = _root_target(folder, _index_sas_targets(folder), program)
    if target is None:
        return {"ok": False, "error": "Resolved program is outside the selected folder."}, HTTPStatus.BAD_REQUEST
    if not target.is_file():
        return {"ok": False, "error": "Saved program was not found. Save Programs first."}, HTTPStatus.NOT_FOUND
    outputs = RUN.find_rtf_outputs(target.with_suffix(".log"))
    if not outputs:
        return {"ok": False, "error": "No RTF output was found in this program's log. Run the program first."}, HTTPStatus.NOT_FOUND
    path = Path(outputs[-1])
    if path.suffix.lower() != ".rtf":
        return {"ok": False, "error": "The log output is not an RTF file."}, HTTPStatus.BAD_REQUEST
    try:
        content = path.read_bytes()
    except OSError as exc:
        return {"ok": False, "error": f"RTF output is missing or unreadable: {exc}"}, HTTPStatus.NOT_FOUND
    return {"ok": True, "fileName": path.name, "path": str(path),
            "content": base64.b64encode(content).decode("ascii")}, HTTPStatus.OK


def api_run_settings(query: dict, body: dict) -> tuple:
    return {"ok": True, "settings": load_run_settings()}, HTTPStatus.OK


def api_save_run_settings(query: dict, body: dict) -> tuple:
    settings = body.get("settings")
    errors = validate_run_settings(settings)
    if errors:
        return {"ok": False, "error": "; ".join(errors)}, HTTPStatus.BAD_REQUEST
    settings = {key: settings.get(key, value) for key, value in DEFAULT_RUN_SETTINGS.items()}
    settings["sasPath"] = settings["sasPath"].strip() or "sas"
    try:
        with _WRITE_LOCK:
            _atomic_write_text(DATA_DIR / RUN_SETTINGS_FILE, json.dumps(settings, indent=2) + "\n")
    except OSError as exc:
        return {"ok": False, "error": f"Could not save Run SAS settings: {exc}"}, HTTPStatus.INTERNAL_SERVER_ERROR
    return {"ok": True, "settings": settings}, HTTPStatus.OK


def api_generation_profile(query: dict, body: dict) -> tuple:
    path = DATA_DIR / "tlf_generation_profile.json"
    profile = GP.load_profile(DATA_DIR)
    return {"ok": True, "profile": profile,
            "defaults": json.loads(json.dumps(GP.DEFAULT_PROFILE)),
            "source": "file" if path.exists() else "default",
            "path": str(path),
            "ignoredKeys": GP.retired_keys_in_file(DATA_DIR)}, HTTPStatus.OK



def api_save_generation_profile(query: dict, body: dict) -> tuple:
    profile = body.get("profile")
    errors = GP.validate_profile(profile)
    if errors:
        return {"ok": False, "error": "; ".join(errors)}, HTTPStatus.BAD_REQUEST
    override = GP.override_from(profile)
    path = DATA_DIR / "tlf_generation_profile.json"
    try:
        with _WRITE_LOCK:
            if override:
                _atomic_write_text(path, json.dumps(override, indent=2) + "\n")
            else:
                path.unlink(missing_ok=True)
            return api_generation_profile({}, {})
    except OSError as exc:
        return {"ok": False, "error": f"Could not save generation settings: {exc}"}, HTTPStatus.INTERNAL_SERVER_ERROR


def api_refresh_spec(query: dict, body: dict) -> tuple:
    if not P.content_available():
        return ({"ok": False, "needsContent": True,
                 "error": "This needs a SAS content pack (no templates found in "
                          f"{P.template_dir()})."},
                HTTPStatus.CONFLICT)
    name = str((query.get("report") or [""])[0]).strip()
    document = _read_json_file(METADATA_FILE, {"reports": []})
    report = next((item for item in document.get("reports", [])
                   if item.get("tab_program_name") == name), None)
    if report is None:
        return {"ok": False, "error": "Report was not found."}, HTTPStatus.NOT_FOUND
    old = report.get("analysis_spec") or {}
    refreshed = A.build_analysis_spec(V.normalize_report(report),
                                      P.template_dir(), harvest_templates=True)
    sections = sorted(set(old) | set(refreshed))
    changed = [key for key in sections if old.get(key) != refreshed.get(key)]
    return {"ok": True, "report": name, "analysis_spec": refreshed,
            "changed_sections": changed, "previous": old}, HTTPStatus.OK


def api_protocol(query: dict, body: dict) -> tuple:
    try:
        protocol = _write_protocol(body.get("protocol", ""))
    except OSError as exc:
        return ({"ok": False, "error": f"Could not save protocol.txt: {exc}"},
                HTTPStatus.INTERNAL_SERVER_ERROR)
    return {"ok": True, "protocol": protocol}, HTTPStatus.OK


def api_current_selection(query: dict, body: dict) -> tuple:
    try:
        result = _save_current_selection(body)
    except OSError as exc:
        return ({"ok": False,
                 "error": f"Could not save current_selections.json: {exc}"},
                HTTPStatus.INTERNAL_SERVER_ERROR)
    return {"ok": True, **result}, HTTPStatus.OK


def api_history(query: dict, body: dict) -> tuple:
    try:
        limit = _int_param(query, "limit", 100)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    repo, store, using_git = _versioning()
    result = repo.history(limit) if using_git else store.history(limit)
    return ({"ok": result["ok"], "commits": result.get("commits", []),
             "hasRepo": result.get("hasRepo", False),
             "storage": result.get("storage", "git"),
             "error": result.get("error", "")},
            HTTPStatus.OK if result["ok"] else HTTPStatus.INTERNAL_SERVER_ERROR)


def api_version(query: dict, body: dict) -> tuple:
    sha = (query.get("sha", [""])[0] or "").strip()
    repo, store, using_git = _versioning()
    result = repo.show(sha) if using_git else store.show(sha)
    if not result["ok"]:
        return {"ok": False, "error": result["error"]}, HTTPStatus.NOT_FOUND
    parsed = None
    try:
        parsed = json.loads(result["content"])
    except ValueError:
        pass
    return {"ok": True, "sha": result["sha"], "content": result["content"],
            "storage": result.get("storage", "git"),
            "metadata": parsed}, HTTPStatus.OK


def api_diff(query: dict, body: dict) -> tuple:
    older = (query.get("older", [""])[0] or "").strip()
    newer = (query.get("newer", [""])[0] or "").strip()
    repo, store, using_git = _versioning()
    result = repo.diff(older, newer) if using_git else store.diff(older, newer)
    status = HTTPStatus.OK if result["ok"] else HTTPStatus.BAD_REQUEST
    return {"ok": result["ok"], "diff": result.get("diff", ""),
            "older": result.get("older", ""), "newer": result.get("newer", ""),
            "storage": result.get("storage", "git"),
            "error": result.get("error", "")}, status


def api_save(query: dict, body: dict) -> tuple:
    document = body.get("metadata")
    if not isinstance(document, dict) or not isinstance(document.get("reports"), list):
        return ({"ok": False,
                 "error": "The payload is not a TLF Studio file -- no reports list."},
                HTTPStatus.BAD_REQUEST)

    description = str(body.get("description") or "").strip()
    base_sha = str(body.get("baseSha") or "").strip()
    force = bool(body.get("force"))

    with LOG.task("save", "save TLF Studio metadata",
                  reports=len(document.get("reports") or [])) as task:
        with _WRITE_LOCK:
            repo, store, using_git = _versioning()
            if body.get("versionStorage") == "files":
                using_git = False
            storage = "git" if using_git else "files"
            task.count(storage=storage)

            # Optimistic concurrency. If the file moved on since this editor loaded
            # it -- another tab, an import, a git pull -- overwriting silently would
            # discard somebody's work. The comparison is against whatever the
            # current version store calls "newest": a commit sha under Git, a
            # snapshot id under the filesystem fallback.
            if base_sha and not force:
                if using_git:
                    current = (repo.history(1).get("commits") or [{}])[0].get("sha", "")
                else:
                    current = store.latest_id()
                if current and current != base_sha:
                    task.problem(f"save conflict base={base_sha} current={current}")
                    return ({"ok": False, "conflict": True, "currentSha": current,
                             "error": "This file changed since you opened it. "
                                      "Reload to see the newer version, or save "
                                      "again to overwrite it."},
                            HTTPStatus.CONFLICT)

            previous = _read_json_file(METADATA_FILE, {"reports": []})
            _normalize_tlf_numbers(previous)
            _normalize_tlf_numbers(document)
            document = _migrate_document(document)
            for report in document["reports"]:
                for index, row in enumerate(report.get("rows") or []):
                    row["order"] = index + 1

            # The live file is written first and atomically, before anything to do
            # with versions. Whatever the version step then does or fails to do,
            # the user's work is already safely on disk and whole.
            try:
                written = _write_metadata(document)
            except OSError as exc:
                task.failure(f"Could not write metadata file: {exc}")
                return ({"ok": False, "error": f"Could not write the TLF Studio "
                                               f"file: {exc}"},
                        HTTPStatus.INTERNAL_SERVER_ERROR)
            _write_bootstrap(document)

            message = description or GIT.describe_changes(previous, document)
            if using_git:
                result = repo.commit(message)
                history = repo.history(100)
                note = result.get("error", "")
            else:
                result = store.save(written, message, GIT.read_author(str(ROOT)))
                history = store.history(100)
                note = result.get("error", "") or (
                    "Git is not available here, so versions are kept as dated "
                    "copies in data/versions/.")
            task.count(version=result.get("shortSha") or result.get("sha") or "")

        return ({"ok": True,
                 "saved": True,
                 "committed": result.get("committed", False),
                 "versioned": result.get("committed", False),
                 "storage": storage,
                 "sha": result.get("sha", ""),
                 "shortSha": result.get("shortSha", ""),
                 "message": message,
                 "gitError": note,
                 "history": history.get("commits", []),
                "validation": _validation_summary(document)},
                HTTPStatus.OK)


def api_program_folder_files(query: dict, body: dict) -> tuple:
    try:
        folder = _validate_local_folder(body.get("folder"))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    files = sorted(path.name.lower() for path in folder.iterdir()
                   if not path.name.startswith(".") and
                   path.suffix.lower() == ".sas" and path.is_file())
    return {"ok": True, "folder": str(folder), "files": files}, HTTPStatus.OK


def api_pick_folder(query: dict, body: dict) -> tuple:
    initial = _to_mapped_drive(S.as_text(body.get("initial")).strip() or _read_program_folder())
    normalized = initial.replace("/", "\\")
    if normalized.startswith("\\\\"):
        device = normalized.startswith(("\\\\?\\", "\\\\.\\"))
        if not device or normalized[4:8].upper() == "UNC\\":
            drives = sorted(_mapped_drives())
            initial = drives[0] + "\\" if drives else ""
    if not _PICKER_LOCK.acquire(blocking=False):
        return {"ok": False, "busy": True}, HTTPStatus.OK
    with LOG.task("pick-folder", "pick program folder",
                  initial=initial or "(blank)") as task:
        try:
            try:
                result = subprocess.run(
                    _picker_command(initial),
                    capture_output=True,
                    text=True,
                    timeout=600,
                )
            except subprocess.TimeoutExpired:
                task.count(unavailable=True)
                return ({"ok": False, "unavailable": True,
                         "error": "The folder picker timed out."},
                        HTTPStatus.OK)
            except OSError as exc:
                task.count(unavailable=True)
                task.problem(str(exc))
                return ({"ok": False, "unavailable": True,
                         "error": f"The folder picker could not start: {exc}"},
                        HTTPStatus.OK)

            line = (result.stdout or "").strip().splitlines()
            raw = line[-1] if line else ""
            try:
                payload = json.loads(raw) if raw else {}
            except ValueError:
                payload = {}
            if result.returncode != 0:
                message = payload.get("error") or result.stderr.strip() or \
                    "The folder picker is not available."
                task.count(unavailable=True)
                if result.stderr:
                    task.problem(result.stderr)
                return {"ok": False, "unavailable": True, "error": message}, HTTPStatus.OK
            path = S.as_text(payload.get("path")).strip()
            if not path:
                task.count(cancelled=True)
                return {"ok": True, "cancelled": True}, HTTPStatus.OK
            mapped = _to_mapped_drive(path)
            task.count(path=mapped)
            if mapped != path:
                task.info(f"mapped folder {path} to {mapped}")
                return {"ok": True, "path": mapped, "mappedFrom": path}, HTTPStatus.OK
            return {"ok": True, "path": path}, HTTPStatus.OK
        finally:
            _PICKER_LOCK.release()


def _picker_command(initial: str) -> list[str]:
    if getattr(sys, "frozen", False):
        return [sys.executable, "--pick-folder", initial]
    return [sys.executable, "-c", PICKER_SCRIPT, initial]


def _sync_study_tocs(folder: Path, files: list[dict], document: dict, task) -> list[dict]:
    groups = {}
    results = []
    for entry in files:
        if entry.get("kind") != "tlf" or entry["status"] not in {"created", "updated", "unchanged"}:
            continue
        program_dir = (folder / entry["relativePath"]).parent
        try:
            toc = TOC.find_study_toc(program_dir)
        except OSError:
            message = f"Close {TOC.FILE_NAME} and Save Programs again"
            results.append({"path": str(program_dir / "utilities" / TOC.FILE_NAME),
                            "status": "locked", "changedRows": 0, "backup": None,
                            "missing": [], "message": message})
            task.problem(f"TOC locked: {program_dir}. {message}")
            continue
        groups.setdefault((toc, program_dir if toc is None else None), set()).add(
            TOC._program_key(entry["fileName"]))

    for (toc, program_dir), programs in groups.items():
        result = {"path": str(toc or program_dir / "utilities" / TOC.FILE_NAME),
                  "status": "not_found", "changedRows": 0, "backup": None,
                  "missing": [], "message": ""}
        try:
            if toc is None:
                result["message"] = (
                    f"{TOC.FILE_NAME} was not found in the study’s utilities folder relative to the program folder "
                    rf"(e.g., ..\..\utilities\{TOC.FILE_NAME})."
                )
            else:
                selected = {"reports": [r for r in document.get("reports", [])
                                        if TOC._program_key(TOC.program_name(r)) in programs]}
                result["missing"] = sorted({f["program"] for f in TOC.audit_toc(toc, selected)
                                            if f["rule"] == "toc_row_missing"})
                # Stage the refresh so unchanged workbooks keep their bytes and
                # the original is backed up before any replacement.
                with tempfile.TemporaryDirectory(dir=toc.parent) as temporary:
                    staged = Path(temporary) / TOC.FILE_NAME
                    refreshed = TOC.refresh_toc(toc, document, staged,
                                                programs=programs, identity=True)
                    result["message"] = " ".join(
                        f"Kept TOC {kind} for {program} because TLF Studio has none."
                        for program, kind in (item.rsplit(" ", 1) for item in refreshed["kept"]))
                    changed = refreshed["changedRows"]
                    if changed:
                        backup_dir = toc.parent / "_tlf_toc_backup"
                        backup_dir.mkdir(exist_ok=True)
                        stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
                        backup = backup_dir / f"{toc.stem}_{stamp}.xlsx"
                        if backup.exists():
                            backup = backup_dir / f"{toc.stem}_{stamp}-{datetime.now():%f}.xlsx"
                        try:
                            shutil.copy2(toc, backup)
                            result["backup"] = str(backup)
                            os.replace(staged, toc)
                        except OSError:
                            result["backup"] = None
                            try:
                                backup.unlink(missing_ok=True)
                            except OSError as exc:
                                task.problem(f"Could not remove TOC backup {backup}: {exc}")
                            raise
                    result.update(status="updated" if changed else "unchanged", changedRows=changed)
        except OSError:
            result.update(status="locked", message=f"Close {toc.name} and Save Programs again")
        except TOC.TocError as exc:
            # Workbook loading wraps read errors; keep file-access problems actionable.
            if isinstance(exc.__cause__, OSError):
                result.update(status="locked", message=f"Close {toc.name} and Save Programs again")
            else:
                result.update(status="error", message=str(exc))
        log = task.problem if result["status"] not in {"updated", "unchanged"} or result["missing"] else task.info
        log(f"TOC {result['status']}: {result['path']} ({result['changedRows']} rows) "
            f"{result['message']}" + (f" Missing programs: {', '.join(result['missing'])}" if result['missing'] else ""))
        results.append(result)
    return results


def _sas_macro_files(source: Path) -> list[Path]:
    return sorted(
        path for path in source.glob("*")
        if path.name.lower().startswith("m_")
        and path.name.lower().endswith(".sas")
        and path.is_file()
    )


def api_save_macros(query: dict, body: dict, progress=None) -> tuple:
    source = P.macro_dir().resolve()
    with LOG.task("save-macros", "save SAS macros", source=str(source),
                  folder=body.get("folder")) as task:
        try:
            folder = _validate_export_folder(body.get("folder"), label=MACRO_DESTINATION).resolve()
            if folder == source or source in folder.parents:
                raise ValueError("Choose a destination outside the app's SAS macro folder.")
            macros = _sas_macro_files(source)
            if not macros:
                raise ValueError(f"No SAS macro programs (m_*.sas) found in {source}.")
        except ValueError as exc:
            task.failure(str(exc))
            return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST

        files = []
        counts = {"created": 0, "replaced": 0, "failed": 0}
        total = len(macros)
        with _WRITE_LOCK:
            for index, macro in enumerate(macros, 1):
                target = folder / macro.name
                entry = {"fileName": macro.name}
                try:
                    if target.is_symlink() or (target.exists() and not target.is_file()):
                        raise OSError(f"{target} is not a regular file.")
                    status = "replaced" if target.exists() else "created"
                    # Keep any existing macro intact if copying the new one fails.
                    with tempfile.TemporaryDirectory(dir=folder, prefix=".tlf-macro-") as temp:
                        staged = Path(temp) / macro.name
                        shutil.copy2(macro, staged)
                        staged.replace(target)
                    entry["status"] = status
                except OSError as exc:
                    entry.update(status="failed", error=str(exc))
                    task.problem(f"{macro.name} failed ({exc})")
                files.append(entry)
                counts[entry["status"]] += 1
                if progress is not None:
                    progress(index, total, macro.name)
        task.count(**counts)
        return {"ok": True, "folder": str(folder), "source": str(source),
                "total": total, "counts": counts, "files": files}, HTTPStatus.OK


def api_generate_to_folder(query: dict, body: dict, progress=None) -> tuple:
    study = body.get("study", "")
    if not isinstance(study, str) or len(study) > 60:
        return {"ok": False, "error": "Study Name must be a string of at most 60 characters."}, HTTPStatus.BAD_REQUEST
    study = study.strip()
    try:
        folder = _validate_export_folder(body.get("folder"))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST

    raw_programs = body.get("programs")
    if not isinstance(raw_programs, list) or not raw_programs:
        return ({"ok": False,
                 "error": "Select at least one TLF before saving SAS programs."},
                HTTPStatus.BAD_REQUEST)
    try:
        programs = []
        seen = set()
        for item in raw_programs:
            name = _validate_program_name(item)
            if name not in seen:
                seen.add(name)
                programs.append(name)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST

    document = _read_json_file(METADATA_FILE, {"reports": []})
    _normalize_tlf_numbers(document)
    try:
        protocol = _require_protocol(document, body.get("protocolNumber", ""))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    lookup = _program_report_lookup(document)

    files: list[dict] = []
    write_entries: list[dict] = []
    counts = {status: 0 for status in
              ("created", "updated", "unchanged", "ambiguous", "failed", "skipped", "removed", "stale", "archived")}

    with LOG.task("generate-to-folder", "generate SAS programs to folder",
                  folder=str(folder), programs=len(programs)) as task:
        with _WRITE_LOCK:
            for index, name in enumerate(programs, 1):
                try:
                    report = lookup.get(name)
                    if report is None:
                        files.append({
                            "fileName": name,
                            "relativePath": "",
                            "status": "failed",
                            "kind": "tlf",
                            "tabNumber": "",
                            "warnings": [],
                            "errors": ["No report matches"],
                        })
                        counts["failed"] += 1
                        task.problem(f"{name} failed (No report matches)")
                        continue
                    try:
                        result = _generate_one(report, protocol)
                    except OSError as exc:
                        files.append({
                            "fileName": name,
                            "relativePath": "",
                            "status": "failed",
                            "kind": "tlf",
                            "tabNumber": S.as_text(report.get("tab_number")),
                            "warnings": [],
                            "errors": [f"Could not generate {name}: {exc}"],
                        })
                        counts["failed"] += 1
                        task.problem(f"{name} failed (Could not generate)")
                        continue
                    entry = {
                        "fileName": result["file_name"],
                        "content": result["sas"],
                        "status": "pending",
                        "kind": "tlf",
                        "tabNumber": result["tab_number"],
                        "warnings": result["warnings"],
                        "errors": result["errors"],
                    }
                    if result.get("skipped", False):
                        skipped = {"fileName": name, "status": "not_applicable",
                                   "reason": "not_applicable", "detail": S.study_status(report)[1],
                                   "relativePath": "", "warnings": list(result["warnings"]), "errors": []}
                        files.append(skipped)
                        counts["skipped"] += 1
                        continue
                    if not result["generated"]:
                        files.append({
                            **{k: v for k, v in entry.items() if k != "content"},
                            "relativePath": "",
                            "status": "failed",
                        })
                        counts["failed"] += 1
                        task.problem(
                            f"{entry['fileName']} failed ({len(entry['errors'])} errors)")
                        continue
                    write_entries.append(entry)
                finally:
                    if progress:
                        progress(index, len(programs), name)

            support_entries = _load_support_dependencies(write_entries) \
                if write_entries else []
            for entry in support_entries:
                if entry.get("status") == "failed":
                    failed = {k: v for k, v in entry.items() if k != "content"}
                    failed["relativePath"] = ""
                    files.append(failed)
                    counts["failed"] += 1
                    task.problem(
                        f"{entry.get('fileName', '(unknown)')} failed "
                        "(support dependency)")
                else:
                    write_entries.append(entry)

            target_index = _index_sas_targets(folder)
            for entry in write_entries:
                rel_path, target, other_copies = _root_target(
                    folder, target_index, entry["fileName"])
                base = {k: v for k, v in entry.items() if k != "content"}
                base["warnings"] = list(entry.get("warnings") or [])
                base["warnings"].extend(f"Also found in {path}; left unchanged."
                                        for path in other_copies)
                if target is None:
                    files.append({
                        **base,
                        "relativePath": rel_path,
                        "status": "failed",
                        "errors": ["Resolved target is outside the selected folder."],
                    })
                    counts["failed"] += 1
                    task.problem(f"{entry['fileName']} failed (target outside folder)")
                    continue
                try:
                    status, archived_path = _write_program_file(target, entry["content"], folder)
                except OSError as exc:
                    files.append({
                        **base,
                        "relativePath": rel_path,
                        "status": "failed",
                        "errors": [f"Could not write {rel_path}: {exc}"],
                    })
                    counts["failed"] += 1
                    task.problem(f"{entry['fileName']} failed ({exc})")
                    continue
                files.append({
                    **base,
                    "relativePath": rel_path,
                    "status": status,
                    **({"archivedPath": archived_path} if archived_path else {}),
                })
                counts[status] += 1
                if status == "created":
                    target_index.setdefault(entry["fileName"].lower(), []).append({
                        "dir": "",
                        "fileName": entry["fileName"],
                    })

            # N/A rows are normally unchecked: sweep every matching file after Save.
            # A shared active/support basename must never be removed by an N/A row.
            protected_names = {
                G.file_name(S.as_text(r.get("tab_program_name"))).lower()
                for r in document.get("reports") or []
                if S.study_status(r)[0] != "not_applicable"
            }
            protected_names.update(f["fileName"].lower() for f in files
                                   if f.get("kind") == "support")
            swept = set()
            for report in document.get("reports") or []:
                status, reason = S.study_status(report)
                if status != "not_applicable":
                    continue
                name = G.file_name(S.as_text(report.get("tab_program_name")))
                for match in target_index.get(name.lower(), []):
                    rel = _relative_sas_path(match["dir"], match["fileName"])
                    if rel in swept:
                        continue
                    swept.add(rel)
                    # Validate each duplicate separately, without weakening active
                    # writes' existing ambiguous-match behavior.
                    _, target, _ = _resolve_target(folder, {name.lower(): [match]}, name)
                    entry = {"fileName": name, "relativePath": rel, "status": "stale",
                             "reason": "not_applicable", "detail": reason, "warnings": [], "errors": [
                                 "Report is Not applicable for this study, but "
                                 f"{rel} is still in the folder. Remove it or reactivate the report."]}
                    try:
                        safe = (target is not None and not target.is_symlink()
                                and not any(parent.is_symlink() for parent in target.parents
                                            if parent != folder and parent.is_relative_to(folder)))
                        if safe and name.lower() not in protected_names and target.is_file():
                            text = target.read_text(encoding="utf-8-sig", errors="replace")
                            if G.is_generated_stub(text, name):
                                target.unlink()
                                entry.update(status="removed", errors=[])
                            else:
                                entry["warnings"].append(
                                    f"{rel} is not a TLF Studio stub; left in place.")
                    except OSError as exc:
                        entry.update(status="failed", errors=[f"Could not remove {rel}: {exc}"])
                        entry["warnings"].append(f"Could not remove {rel}: {exc}; left in place.")
                    files.append(entry)
                    counts[entry["status"]] += 1
                    if entry["status"] in {"stale", "failed"}:
                        task.problem(entry["errors"][0])

            for rel in _find_orphan_programs(folder, target_index, document):
                target = folder / Path(*PurePosixPath(rel).parts)
                entry = {"fileName": target.name, "relativePath": rel,
                         "status": "archived", "reason": "report_deleted", "errors": []}
                try:
                    archived = _archive_program_file(target, folder)
                    entry["archivedPath"] = archived.relative_to(folder).as_posix()
                except OSError as exc:
                    entry.update(status="failed", errors=[f"Could not archive {rel}: {exc}"])
                    task.problem(entry["errors"][0])
                files.append(entry)
                counts[entry["status"]] += 1

            toc_results = _sync_study_tocs(folder, files, document, task)
            try:
                _write_program_folder(folder)
            except OSError:
                pass
            if study:
                _remember_study(study, folder)
        task.count(**counts)

        return {
            "ok": True,
            "studies": _read_studies(),
            "folder": str(folder),
            "files": files,
            "counts": counts,
            "toc": toc_results,
        }, HTTPStatus.OK


def api_restore(query: dict, body: dict) -> tuple:
    sha = str(body.get("sha") or "").strip()
    description = str(body.get("description") or "").strip()
    with LOG.task("restore", "restore TLF Studio metadata", sha=sha) as task:
        with _WRITE_LOCK:
            repo, store, using_git = _versioning()
            if using_git:
                result = repo.restore(sha, description)
                history_source = repo
            else:
                result = store.restore(sha, description,
                                       GIT.read_author(str(ROOT)))
                history_source = store
            if not result["ok"]:
                task.failure(result["error"])
                return {"ok": False, "error": result["error"]}, HTTPStatus.BAD_REQUEST
            document = _read_json_file(METADATA_FILE, {"reports": []})
            _write_bootstrap(document)
            history = history_source.history(100)
        # api_save acquires the plain write lock itself: repair/save only after
        # leaving the restore lock, and return the final repaired version.
        if A.repair_document_custom_blocks(document, P.template_dir()):
            saved, status = api_save({}, {"metadata": document,
                "description": "refresh-spec-custom-blocks (auto)", "force": True})
            if not saved.get("ok"):
                return saved, status
            result = saved
            history = {"commits": saved.get("history", [])}
        task.count(restoredFrom=sha, version=result.get("shortSha") or result["sha"])
        return ({"ok": True, "sha": result["sha"], "restoredFrom": sha,
                 "storage": result.get("storage", "git"),
                 "metadata": document, "history": history.get("commits", []),
                 "validation": _validation_summary(document)},
                HTTPStatus.OK)


def api_generate(query: dict, body: dict, progress=None) -> tuple:
    selector = str(body.get("report") or "").strip()
    document = _read_json_file(METADATA_FILE, {"reports": []})
    _normalize_tlf_numbers(document)
    try:
        protocol = _require_protocol(document, body.get("protocolNumber", ""))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    reports = document.get("reports") or []
    if selector:
        found = G.find_report(document, selector)
        if found is None:
            return ({"ok": False, "error": f"No report matches {selector!r}."},
                    HTTPStatus.NOT_FOUND)
        reports = [found]

    scope = f"report {selector}" if selector else "all reports"
    written = []
    with LOG.task("generate", f"generate {scope}",
                  reports=len(reports), protocol=protocol) as task:
        failed = 0
        warned = 0
        generated = 0
        skipped = 0
        for completed, report in enumerate(reports, start=1):
            try:
                try:
                    result = _generate_one(report, protocol)
                except OSError as exc:
                    name = G.file_name(report.get("tab_program_name") or
                                       report.get("tab_number") or "program")
                    task.failure(f"{name} not written ({exc})")
                    return ({"ok": False, "error": f"Could not write {name}: {exc}"},
                            HTTPStatus.INTERNAL_SERVER_ERROR)
                if result.get("skipped", False):
                    skipped += 1
                elif not result["generated"]:
                    failed += 1
                    task.problem(f"{result['file_name']} not generated "
                                 f"({len(result['errors'])} errors)")
                    for message in result["errors"][:LOG.MAX_ITEM_PROBLEMS]:
                        task.problem(f"  {message}")
                elif result["warnings"]:
                    warned += 1
                else:
                    task.detail(f"{result['file_name']} generated")
                if result["generated"]:
                    generated += 1
                written.append({
                    "tabNumber": result["tab_number"],
                    "fileName": result["file_name"],
                    "generated": result["generated"],
                    "skipped": result.get("skipped", False),
                    "status": result.get("status", "active"),
                    "warnings": result["warnings"],
                    "errors": result["errors"],
                    "lines": result["sas"].count("\n"),
                })
            finally:
                if progress is not None:
                    progress(completed, len(reports), G.file_name(
                        report.get("tab_program_name") or report.get("tab_number") or "program"))
        task.count(generated=generated, skipped=skipped, failed=failed, warnings=warned)
    return {"ok": True, "files": written}, HTTPStatus.OK


def _program_failure(file_name: str, reason: str, error: str,
                     errors: list[str] | None = None) -> dict:
    return {
        "fileName": file_name,
        "reason": reason,
        "error": error,
        "errors": errors or ([error] if error else []),
    }


def _validated_program_list(raw_programs) -> list[str]:
    if not isinstance(raw_programs, list) or not raw_programs:
        raise ValueError("Select at least one TLF before downloading SAS programs.")
    programs: list[str] = []
    seen: set[str] = set()
    for item in raw_programs:
        name = _validate_program_name(item)
        if name not in seen:
            seen.add(name)
            programs.append(name)
    if len(programs) > 500:
        raise ValueError("Select 500 or fewer SAS programs at a time.")
    return programs


def api_programs_bundle(query: dict, body: dict, progress=None) -> tuple:
    """Every selected program, generated once, under one lock."""
    try:
        programs = _validated_program_list(body.get("programs"))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST

    document = _read_json_file(METADATA_FILE, {"reports": []})
    _normalize_tlf_numbers(document)
    try:
        protocol = _require_protocol(document, body.get("protocolNumber", ""))
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    lookup = _program_report_lookup(document)

    files: list[dict] = []
    failed: list[dict] = []
    regenerated = 0
    skipped = []

    with LOG.task("programs-bundle", "bundle SAS programs",
                  programs=len(programs), protocol=protocol) as task:
        with _WRITE_LOCK:
            for completed, name in enumerate(programs, start=1):
                try:
                    report = lookup.get(name)
                    if report is None:
                        failure = _program_failure(
                            name, "missing_report", "No report matches this SAS program.")
                        failed.append(failure)
                        task.problem(f"{name} failed ({failure['reason']})")
                        continue

                    status, reason = S.study_status(report)
                    if status == "not_applicable":
                        _generate_one(report, protocol)
                        skipped.append({"fileName": name, "reason": status, "detail": reason})
                        continue
                    target = GENERATED_DIR / name
                    try:
                        status = M.current_status(GENERATED_DIR, report, name, protocol)
                        was_regenerated = False
                        if not status["current"]:
                            result = G.generate_report(report, protocol_number=protocol)
                            if not result["generated"]:
                                failure = _program_failure(
                                    name, "stale_metadata_errors",
                                    "Generated SAS is stale, but the report cannot "
                                    "be regenerated until metadata errors are fixed.",
                                    result["errors"])
                                failed.append(failure)
                                task.problem(f"{name} failed ({failure['reason']})")
                                continue
                            _generate_one(report, protocol)
                            was_regenerated = True
                            regenerated += 1
                        if not target.is_file():
                            failure = _program_failure(
                                name, "missing_file",
                                f"{name} has not been generated yet.")
                            failed.append(failure)
                            task.problem(f"{name} failed ({failure['reason']})")
                            continue
                        content = target.read_bytes().decode("utf-8", errors="replace")
                        entry = (M.load(GENERATED_DIR).get("programs") or {}).get(name) or {}
                        if (entry.get("generated") is False or
                                ("generated" not in entry and G.is_stub(content))):
                            failure = _program_failure(
                                name, "metadata_errors",
                                f"{name} has metadata errors; no SAS was generated.",
                                G.generate_report(report, protocol_number=protocol)["errors"])
                            failed.append(failure)
                            task.problem(f"{name} failed ({failure['reason']})")
                            continue
                        files.append({
                            "fileName": name,
                            "content": content,
                            "regenerated": was_regenerated,
                        })
                    except OSError as exc:
                        LOG.exception(task.id, exc, f"programs-bundle {target}")
                        failure = _program_failure(
                            name, "write_failed", f"Could not refresh {name}: {exc}")
                        failed.append(failure)
                        task.problem(f"{name} failed ({failure['reason']})")

                finally:
                    if progress is not None:
                        progress(completed, len(programs), name)

            if progress is not None:
                progress(len(programs), len(programs), "support programs")
            support: list[dict] = []
            if body.get("includeSupport", True) and files:
                for entry in _load_support_dependencies(files):
                    if entry.get("status") == "failed":
                        name = S.as_text(entry.get("fileName"))
                        failure = _program_failure(
                            name, "missing_file",
                            "; ".join(entry.get("errors") or []) or
                            f"Required support program {name} was not found.",
                            entry.get("errors") or [])
                        failed.append(failure)
                        task.problem(f"{name} failed ({failure['reason']})")
                    else:
                        support.append({
                            "fileName": entry["fileName"],
                            "content": entry.get("content", ""),
                        })

        counts = {
            "requested": len(programs),
            "returned": len(files),
            "regenerated": regenerated,
            "skipped": len(skipped),
            "failed": len(failed),
        }
        task.count(**counts)
        return {
            "ok": True,
            "files": files,
            "support": support,
            "failed": failed,
            "skipped": skipped,
            "counts": counts,
        }, HTTPStatus.OK


def api_sas(query: dict, body: dict) -> tuple:
    name = (query.get("file", [""])[0] or "").strip()
    if not name or "/" in name or "\\" in name or name.startswith("."):
        return {"ok": False, "error": "Invalid file name."}, HTTPStatus.BAD_REQUEST
    document = _read_json_file(METADATA_FILE, {"reports": []})
    _normalize_tlf_numbers(document)
    try:
        V.require_unique_program_names(document)
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    report = next(
        (r for r in document.get("reports") or []
         if G.file_name(r.get("tab_program_name") or r.get("tab_number") or "")
         == name),
        None,
    )
    if report is not None:
        status, reason = S.study_status(report)
        if status == "not_applicable":
            _generate_one(report, "")
            return ({"ok": True, "reason": status, "detail": reason,
                     "skipped": True, "content": ""}, HTTPStatus.OK)
        protocol = _protocol_number(document)
        with _WRITE_LOCK:
            status = M.current_status(GENERATED_DIR, report, name, protocol)
            if not status["current"]:
                try:
                    _generate_one(report, protocol)
                except OSError as exc:
                    target = GENERATED_DIR / name
                    LOG.exception("-", exc, f"/api/sas {target}")
                    return ({"ok": False,
                             "reason": "write_failed",
                             "error": f"Could not refresh {name}: {exc}"},
                            HTTPStatus.INTERNAL_SERVER_ERROR)
    else:
        return ({"ok": False, "reason": "missing_report",
                 "error": f"No report matches {name}."},
                HTTPStatus.NOT_FOUND)
    target = GENERATED_DIR / name
    if not target.is_file():
        return ({"ok": False, "reason": "missing_file",
                 "error": f"{name} has not been generated yet."},
                HTTPStatus.NOT_FOUND)
    content = target.read_bytes().decode("utf-8", errors="replace")
    entry = (M.load(GENERATED_DIR).get("programs") or {}).get(name) or {}
    generated = not (entry.get("generated") is False or
                     ("generated" not in entry and G.is_stub(content)))
    payload = {"ok": True, "fileName": name, "content": content,
               "generated": generated}
    if not generated:
        payload.update(reason="metadata_errors", errors=G.generate_report(
            report, protocol_number=protocol)["errors"])
    return payload, HTTPStatus.OK


def api_toc(query: dict, body: dict) -> tuple:
    metadata = body.get("metadata")
    if isinstance(metadata, dict):
        _normalize_tlf_numbers(metadata)
    with LOG.task("toc", "download TOC",
                  reports=len((metadata or {}).get("reports") or [])
                  if isinstance(metadata, dict) else 0) as task:
        try:
            result = TOC.generate(metadata)
        except TOC.TocError as exc:
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not create {TOC.FILE_NAME}: {exc}"},
                    HTTPStatus.BAD_REQUEST)
        except Exception as exc:  # pragma: no cover - defensive server boundary
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not create {TOC.FILE_NAME}: {exc}"},
                    HTTPStatus.INTERNAL_SERVER_ERROR)

        task.count(reports=result["count"], bytes=len(result["content"]))
        return ({
            "ok": True,
            "fileName": result["fileName"],
            "content": base64.b64encode(result["content"]).decode("ascii"),
            "count": result["count"],
        }, HTTPStatus.OK)


def api_toc_refresh(query: dict, body: dict) -> tuple:
    """Download a refreshed copy of an uploaded master; never change metadata."""
    try:
        data = base64.b64decode(S.as_text(body.get("content")), validate=True)
    except (ValueError, binascii.Error):
        return {"ok": False, "error": "The TOC upload is not valid base64."}, HTTPStatus.BAD_REQUEST
    if not data.startswith(b"PK"):
        return {"ok": False, "error": "The upload is not an .xlsx workbook."}, HTTPStatus.BAD_REQUEST
    document = _read_json_file(METADATA_FILE, {"reports": []})
    with LOG.task("toc-refresh", "refresh master TOC") as task:
        with tempfile.TemporaryDirectory() as folder:
            source, target = Path(folder) / "master.xlsx", Path(folder) / "refreshed.xlsx"
            source.write_bytes(data)
            try:
                result = TOC.refresh_toc(source, document, target)
                findings = TOC.audit_toc(target, document)
                content = target.read_bytes()
            except TOC.TocError as exc:
                task.failure(str(exc))
                return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
            except Exception as exc:  # Defensive API boundary for I/O failures.
                task.failure(str(exc))
                return {"ok": False, "error": f"Could not refresh the TOC: {exc}"}, HTTPStatus.INTERNAL_SERVER_ERROR
        task.count(rows=result["changedRows"], bytes=len(content))
    name = S.as_text(body.get("fileName")).replace("\\", "/").split("/")[-1] or TOC.FILE_NAME
    return ({"ok": True, "fileName": name,
             "content": base64.b64encode(content).decode("ascii"),
             "changedRows": result["changedRows"],
             "problems": [f for f in findings if f["rule"] != "toc_row_missing"],
             "missing": [f["program"] for f in findings if f["rule"] == "toc_row_missing"]},
            HTTPStatus.OK)


def api_tlf_shells(query: dict, body: dict) -> tuple:
    metadata = body.get("metadata")
    if isinstance(metadata, dict):
        _normalize_tlf_numbers(metadata)
    with LOG.task("tlf-shells", "download TLF shells",
                  reports=len((metadata or {}).get("reports") or [])
                  if isinstance(metadata, dict) else 0) as task:
        try:
            protocol = _require_protocol(metadata, body.get("protocolNumber", ""))
            author_name, _ = GIT.read_author(str(ROOT))
            result = SHELLS.generate(metadata, author_name=author_name,
                                     protocol_number=protocol)
        except SHELLS.ShellError as exc:
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not create TLF shells: {exc}"},
                    HTTPStatus.BAD_REQUEST)
        except Exception as exc:  # pragma: no cover - defensive server boundary
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not create TLF shells: {exc}"},
                    HTTPStatus.INTERNAL_SERVER_ERROR)

        task.count(reports=result["count"], bytes=len(result["content"]))
        return ({
            "ok": True,
            "fileName": result["fileName"],
            "content": base64.b64encode(result["content"]).decode("ascii"),
            "count": result["count"],
        }, HTTPStatus.OK)


def api_qc_template(query: dict, body: dict) -> tuple:
    mode = str(body.get("mode") or "batch").strip().lower()
    with LOG.task("qc-template", "QC against template", mode=mode) as task:
        try:
            if mode == "report":
                report = body.get("report") or {}
                if isinstance(report, dict):
                    report["tab_number"] = S.normalize_tlf_number(
                        report.get("tab_number", ""))
                result = QC.qc_report(report)
                task.count(programs=1, differences=1 if result.get("different") else 0)
                return {"ok": True, "result": result}, HTTPStatus.OK
            if mode == "batch":
                metadata = body.get("metadata") or {}
                if isinstance(metadata, dict):
                    _normalize_tlf_numbers(metadata)
                result = QC.qc_document(metadata)
                task.count(programs=result["count"],
                           differences=result["differences"])
                return {
                    "ok": True,
                    "fileName": result["fileName"],
                    "content": result["content"],
                    "count": result["count"],
                    "matched": result["matched"],
                    "differences": result["differences"],
                    "missingTemplate": result["missingTemplate"],
                    "cannotQc": result["cannotQc"],
                    "errors": result["errors"],
                }, HTTPStatus.OK
            task.failure("QC Against Template mode must be report or batch.")
            return ({"ok": False,
                     "error": "QC Against Template mode must be report or batch."},
                    HTTPStatus.BAD_REQUEST)
        except QC.QCError as exc:
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not run QC Against Template: {exc}"},
                    HTTPStatus.BAD_REQUEST)
        except Exception as exc:  # pragma: no cover - defensive server boundary
            task.failure(str(exc))
            return ({"ok": False,
                     "error": f"Could not run QC Against Template: {exc}"},
                    HTTPStatus.INTERNAL_SERVER_ERROR)


def api_git_install(query: dict, body: dict) -> tuple:
    """Install Git, because the user pressed the button.

    Reached only from an explicit action in the editor. The lock is not about
    data safety -- it stops an impatient second click from starting a second
    package-manager run on top of the first.
    """
    hint = GIT.install_hint()
    with LOG.task("git-install", "install Git",
                  method=hint.get("method", "")) as task:
        if getattr(sys, "frozen", False):
            message = ("Git is not installed. In the TLFStudio.exe build, "
                       "install Git from https://git-scm.com/downloads and "
                       "then reopen TLF Studio.")
            task.problem(message)
            result = {
                "ok": False,
                "installed": False,
                "gitVersion": "",
                "message": message,
                "manualSteps": hint.get("steps", []),
                "url": hint.get("url", "https://git-scm.com/downloads"),
            }
            return ({"ok": False,
                     "install": result,
                     "git": _repo().status(),
                     "gitSetup": _git_setup_payload(),
                     "history": []},
                    HTTPStatus.BAD_REQUEST)
        if not _INSTALL_LOCK.acquire(blocking=False):
            task.problem("install already running")
            return ({"ok": False,
                     "install": {"ok": False, "installed": False, "pending": True,
                                 "message": "An install is already running.",
                                 "manualSteps": []},
                     "git": _repo().status(),
                     "gitSetup": _git_setup_payload(),
                     "history": []},
                    HTTPStatus.CONFLICT)
        try:
            result = GIT.install_git()
            repo = _repo()
            payload = {
                "ok": bool(result.get("ok")),
                "install": result,
                "git": repo.status(),
                "gitSetup": _git_setup_payload(),
                "history": (repo.history(30).get("commits", [])
                            if repo.available else _store().history(30)["commits"]),
            }
        finally:
            _INSTALL_LOCK.release()

        task.count(ok=bool(result.get("ok")), pending=bool(result.get("pending")),
                   exitCode=result.get("returncode", result.get("exitCode", "")))
        if not payload["ok"] and not result.get("pending"):
            output = result.get("output") or result.get("stderr") or \
                result.get("message") or ""
            for line in str(output).splitlines()[-10:]:
                task.problem(line)

        # A pending macOS install is not a failure -- Apple's installer is still
        # open and the editor is expected to keep checking -- so it answers 200
        # with ok:false rather than an error status.
        status = HTTPStatus.OK if (payload["ok"] or result.get("pending")) \
            else HTTPStatus.BAD_REQUEST
        return payload, status


def api_git_preference(query: dict, body: dict) -> tuple:
    choice = str(body.get("choice") or "").strip()
    if choice != GIT_NOTICE_CHOICE:
        return ({"ok": False, "error": "Unsupported Git preference."},
                HTTPStatus.BAD_REQUEST)
    try:
        _write_git_usage(choice)
    except OSError as exc:
        return ({"ok": False,
                 "error": f"Could not remember the Git preference: {exc}"},
                HTTPStatus.INTERNAL_SERVER_ERROR)
    return ({"ok": True, "gitSetup": _git_setup_payload()},
            HTTPStatus.OK)


def _is_local_client(client: str) -> bool:
    return client in ("127.0.0.1", "::1", "localhost")


def _expire_client_log_tasks(now: float | None = None) -> None:
    moment = now if now is not None else datetime.now(timezone.utc).timestamp()
    for task_id, entry in list(_CLIENT_LOG_TASKS.items()):
        if entry.get("expires", 0) <= moment:
            task = entry.get("task")
            if task:
                task.failure("client task abandoned")
            _CLIENT_LOG_TASKS.pop(task_id, None)


def api_log_client(client: str, body: dict) -> tuple:
    if not _is_local_client(client):
        return {"ok": False, "error": "Logging is only available locally."}, HTTPStatus.FORBIDDEN

    event = str(body.get("event") or "").strip().lower()
    kind = LOG.clean(body.get("task") or "client-task")
    now = datetime.now(timezone.utc).timestamp()
    with _CLIENT_LOG_LOCK:
        _expire_client_log_tasks(now)
        if event == "start":
            if len(_CLIENT_LOG_TASKS) >= 32:
                oldest = sorted(_CLIENT_LOG_TASKS.items(),
                                key=lambda item: item[1].get("expires", 0))[0][0]
                old_task = _CLIENT_LOG_TASKS.pop(oldest).get("task")
                if old_task:
                    old_task.failure("client task evicted")
            fields = body.get("fields") if isinstance(body.get("fields"), dict) else {}
            safe_fields = {LOG.clean(k): LOG.clean(v) for k, v in fields.items()}
            task = LOG.Task(kind, LOG.clean(body.get("summary") or kind), safe_fields)
            task.start()
            _CLIENT_LOG_TASKS[task.id] = {
                "task": task,
                "expires": now + 600,
            }
            return {"ok": True, "id": task.id}, HTTPStatus.OK

        if event == "end":
            task_id = LOG.clean(body.get("id") or "")
            entry = _CLIENT_LOG_TASKS.pop(task_id, None)
            task = entry.get("task") if entry else None
            if not task:
                return {"ok": True, "missing": True}, HTTPStatus.OK
            counts = body.get("counts") if isinstance(body.get("counts"), dict) else {}
            task.count(**{LOG.clean(k): LOG.clean(v) for k, v in counts.items()})
            problems = body.get("problems") if isinstance(body.get("problems"), list) else []
            for problem in problems[:25]:
                task.problem(problem)
            if len(problems) > 25:
                task.problem(f"... and {len(problems) - 25} more")
            if body.get("ok", True):
                task.finish()
            else:
                task.failed("client task failed")
            return {"ok": True}, HTTPStatus.OK

    return {"ok": False, "error": "Unsupported log event."}, HTTPStatus.BAD_REQUEST


def api_author(query: dict, body: dict) -> tuple:
    name = str(body.get("name") or "").strip()
    email = str(body.get("email") or "").strip()
    if not name:
        return {"ok": False, "error": "A name is required."}, HTTPStatus.BAD_REQUEST
    if email and not GIT.valid_author_email(email):
        return {"ok": False, "error": "Enter a valid email address."}, HTTPStatus.BAD_REQUEST
    lines = [name]
    if email:
        lines.append(email)
    old_profile = _read_user_profile()
    try:
        (ROOT / GIT.USER_NAME_FILE).write_text("\n".join(lines) + "\n",
                                               encoding="utf-8")
    except OSError as exc:
        return ({"ok": False, "error": f"Could not save the author: {exc}"},
                HTTPStatus.INTERNAL_SERVER_ERROR)
    resolved_name, resolved_email = GIT.read_author(str(ROOT))
    profile = _read_user_profile()
    try:
        _migrate_current_selection_profile(old_profile, profile)
    except OSError:
        pass
    return ({"ok": True, "author": {"name": resolved_name,
                                    "email": resolved_email},
             "userProfile": profile},
            HTTPStatus.OK)


def api_adam_datasets(query: dict, body: dict) -> tuple:
    try:
        folder = body.get("folder")
        if not isinstance(folder, str) or not folder:
            raise ValueError("A dataset folder is required.")
        datasets = ADAM.list_datasets(folder)
        return {"ok": True, "folder": folder, "datasets": datasets,
                "readerAvailable": ADAM.reader_available()}, HTTPStatus.OK
    except (ValueError, OSError) as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST


def api_adam_import(query: dict, body: dict, progress=None) -> tuple:
    try:
        result = ADAM.run_import(body, DATA_DIR, METADATA_FILE, _WRITE_LOCK,
                                 _read_json_file, _atomic_write_text, progress)
        return result, HTTPStatus.OK
    except ValueError as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
    except (OSError, RuntimeError) as exc:
        return {"ok": False, "error": str(exc)}, HTTPStatus.INTERNAL_SERVER_ERROR


# Background jobs retain their result for ten minutes. Polling only takes this
# small registry lock; it never waits for a generator or the bundle WRITE lock.
_JOBS = {}
_JOBS_LOCK = threading.Lock()


def _start_job(handler, query: dict, body: dict, path: str = "") -> tuple:
    if handler is api_adam_import:
        try:
            ADAM.validate_request(body)
        except ValueError as exc:
            return {"ok": False, "error": str(exc)}, HTTPStatus.BAD_REQUEST
        total = len(body["datasets"])
    elif handler is api_generate:
        document = _read_json_file(METADATA_FILE, {"reports": []})
        total = 1 if body.get("report") else len(document.get("reports") or [])
    elif handler is api_save_macros:
        total = len(_sas_macro_files(P.macro_dir()))
    else:
        try:
            total = len(_validated_program_list(body.get("programs")))
        except ValueError:
            total = 0
    job_id = uuid.uuid4().hex
    now = time.time()
    job = {"id": job_id, "state": "running", "done": 0, "total": total,
           "label": "", "status": 202, "result": None, "created": now}
    with _JOBS_LOCK:
        for old_id, old_job in list(_JOBS.items()):
            if (old_job["state"] != "running" and
                    now - old_job.get("completed", old_job["created"]) > 600):
                del _JOBS[old_id]
        _JOBS[job_id] = job

    def job_progress(done, total, label, running=None, estimates=None):
        with _JOBS_LOCK:
            job["total"] = max(0, int(total))
            job["done"] = min(job["total"], max(job["done"], int(done)))
            job["label"] = str(label)
            if running is not None:
                job["running"] = list(running)
            if estimates is not None:
                job["estimates"] = dict(estimates)

    def work():
        try:
            result, status = handler(query, body, progress=job_progress)
        except Exception as exc:
            LOG.exception("-", exc, path)
            result = {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
            status = HTTPStatus.INTERNAL_SERVER_ERROR
        with _JOBS_LOCK:
            job["result"] = result
            job["status"] = int(status)
            job["state"] = "error" if int(status) >= 400 else "done"
            job["completed"] = time.time()

    threading.Thread(target=work, daemon=True).start()
    return {"ok": True, "jobId": job_id, "total": total}, HTTPStatus.ACCEPTED


def api_job(query: dict, body: dict) -> tuple:
    job_id = (query.get("id") or [""])[0]
    with _JOBS_LOCK:
        job = _JOBS.get(job_id)
        if job is None or (job["state"] != "running" and
                           time.time() - job.get("completed", job["created"]) > 600):
            return {"ok": False, "error": "That job is no longer available — try again."}, HTTPStatus.NOT_FOUND
        if job["state"] == "running":
            return {"ok": True, "state": "running", "done": job["done"],
                    "total": job["total"], "label": job["label"],
                    "running": job.get("running", []),
                    "estimates": job.get("estimates", {})}, HTTPStatus.OK
        return {"ok": True, "state": "done", "done": job["total"],
                "total": job["total"], "status": job["status"],
                "result": job["result"]}, HTTPStatus.OK


GET_ROUTES = {
    "/api/run-settings": api_run_settings,
    "/api/job": api_job,
    "/api/state": api_state,
    "/api/generation-profile": api_generation_profile,
    "/api/refresh-spec": api_refresh_spec,
    "/api/history": api_history,
    "/api/version": api_version,
    "/api/diff": api_diff,
    "/api/sas": api_sas,
}

POST_ROUTES = {
    "/api/rtf": api_rtf,
    "/api/run-programs": api_run_programs,
    "/api/run-settings": api_save_run_settings,
    "/api/generation-profile": api_save_generation_profile,
    "/api/adam-datasets": api_adam_datasets,
    "/api/adam-import": api_adam_import,
    "/api/save": api_save,
    "/api/restore": api_restore,
    "/api/generate": api_generate,
    "/api/programs-bundle": api_programs_bundle,
    "/api/pick-folder": api_pick_folder,
    "/api/program-folder-files": api_program_folder_files,
    "/api/generate-to-folder": api_generate_to_folder,
    "/api/save-macros": api_save_macros,
    "/api/toc": api_toc,
    "/api/toc-refresh": api_toc_refresh,
    "/api/tlf-shells": api_tlf_shells,
    "/api/qc-template": api_qc_template,
    "/api/author": api_author,
    "/api/protocol": api_protocol,
    "/api/active-study": api_active_study,
    "/api/current-selection": api_current_selection,
    "/api/git/install": api_git_install,
    "/api/git/preference": api_git_preference,
}


# ---------------------------------------------------------------------------
# HTTP plumbing
# ---------------------------------------------------------------------------

class Handler(SimpleHTTPRequestHandler):
    """Static files from TLF_Studio/, plus the /api/ routes above."""

    server_version = "TLFStudio/1.0"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(RESOURCE_DIR), **kwargs)

    # -- logging ---------------------------------------------------------

    def log_message(self, fmt, *args):
        # SimpleHTTPRequestHandler logs every static asset, which buries the
        # saves. Only API calls and failures are worth a line.
        if urlparse(self.path).path == "/api/job":
            return
        message = fmt % args
        if "/api/" in message or " 4" in message or " 5" in message:
            _safe_stream_write(sys.stderr, f"[TLF Studio] {message}\n")
        if " 4" in message or " 5" in message:
            LOG.event("WARN", message, "-", "HTTP")

    # -- helpers ---------------------------------------------------------

    def _send_json(self, payload: dict, status=HTTPStatus.OK) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(int(status))
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _host_allowed(self) -> bool:
        allowed = getattr(self.server, "allowed_hosts", None)
        if not allowed:
            return True
        return (self.headers.get("Host") or "").strip().lower() in allowed

    def _origin_allowed(self) -> bool:
        origin = self.headers.get("Origin")
        if origin is None:
            return True
        allowed = getattr(self.server, "allowed_hosts", set())
        return origin.strip().lower() in {f"http://{h}" for h in allowed}

    def _token_valid(self) -> bool:
        supplied = self.headers.get(TOKEN_HEADER) or ""
        return hmac.compare_digest(supplied.encode(), SESSION_TOKEN.encode())

    def _json_content_type(self) -> bool:
        value = (self.headers.get("Content-Type") or "").split(";")[0]
        return value.strip().lower() == "application/json"

    def _reject(self, status: HTTPStatus, message: str) -> None:
        LOG.event("WARN", f"refused {self.command} {urlparse(self.path).path}: "
                  f"{message}", "-", "HTTP")
        self._send_json({"ok": False, "error": message}, status)

    def _read_body_strict(self):
        """Return (body, None) or (None, (status, message))."""
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            return None, (HTTPStatus.BAD_REQUEST, "Invalid Content-Length.")
        if length < 0:
            return None, (HTTPStatus.BAD_REQUEST, "Invalid Content-Length.")
        if length > MAX_BODY_BYTES:
            return None, (HTTPStatus.REQUEST_ENTITY_TOO_LARGE,
                          "Request body is too large.")
        if length == 0:
            return {}, None
        raw = self.rfile.read(length)
        try:
            parsed = json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return None, (HTTPStatus.BAD_REQUEST,
                          "Request body is not valid JSON.")
        if not isinstance(parsed, dict):
            return None, (HTTPStatus.BAD_REQUEST,
                          "Request body must be a JSON object.")
        return parsed, None

    def _send_index(self) -> None:
        html = (RESOURCE_DIR / "index.html").read_text(encoding="utf-8")
        meta = f'<meta name="tlf-token" content="{SESSION_TOKEN}">'
        html = html.replace("<head>", "<head>\n" + meta, 1)
        body = html.encode("utf-8")
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _dispatch(self, routes: dict, body: dict) -> bool:
        parsed = urlparse(self.path)
        handler = routes.get(parsed.path)
        if handler is None:
            return False
        try:
            query = parse_qs(parsed.query)
            if (body.get("async") is True and routes is POST_ROUTES
                    and parsed.path in ("/api/generate", "/api/programs-bundle", "/api/adam-import",
                                        "/api/run-programs", "/api/generate-to-folder", "/api/save-macros")):
                payload, status = _start_job(handler, query, body, parsed.path)
            else:
                payload, status = handler(query, body)
        except Exception as exc:  # surfaced to the editor, not swallowed
            LOG.exception("-", exc, parsed.path)
            payload = {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
            status = HTTPStatus.INTERNAL_SERVER_ERROR
        self._send_json(payload, status)
        return True

    def _shutdown(self) -> None:
        client = self.client_address[0] if self.client_address else ""
        if not _is_local_client(client):
            self._send_json({"ok": False,
                             "error": "Shutdown is only available locally."},
                            HTTPStatus.FORBIDDEN)
            return
        LOG.event("INFO", f"clean shutdown via /api/shutdown root={ROOT}",
                  "-", "NOTE")
        self._send_json({"ok": True, "shutdown": True}, HTTPStatus.OK)
        threading.Timer(0.15, self.server.shutdown).start()

    # -- verbs -----------------------------------------------------------

    def do_GET(self):  # noqa: N802 - http.server's naming
        if not self._host_allowed():
            self._reject(HTTPStatus.FORBIDDEN, "Host not allowed.")
            return
        path = urlparse(self.path).path
        if path.startswith("/api/"):
            if not self._token_valid():
                self._reject(HTTPStatus.UNAUTHORIZED,
                             "Missing or invalid session token.")
                return
            if not self._dispatch(GET_ROUTES, {}):
                self._send_json({"ok": False, "error": "Unknown endpoint."},
                                HTTPStatus.NOT_FOUND)
            return
        if path in ("/", "/index.html"):
            self._send_index()
            return
        super().do_GET()

    def do_POST(self):  # noqa: N802
        if not self._host_allowed():
            self._reject(HTTPStatus.FORBIDDEN, "Host not allowed.")
            return
        if not self._origin_allowed():
            self._reject(HTTPStatus.FORBIDDEN, "Cross-origin request refused.")
            return
        if not self._json_content_type():
            self._reject(HTTPStatus.UNSUPPORTED_MEDIA_TYPE,
                         "Content-Type must be application/json.")
            return
        if not self._token_valid():
            self._reject(HTTPStatus.UNAUTHORIZED,
                         "Missing or invalid session token.")
            return
        body, error = self._read_body_strict()
        if error:
            self._send_json({"ok": False, "error": error[1]}, error[0])
            return
        parsed = urlparse(self.path)
        if parsed.path == "/api/shutdown":
            self._shutdown()
            return
        if parsed.path == "/api/log":
            client = self.client_address[0] if self.client_address else ""
            payload, status = api_log_client(client, body)
            self._send_json(payload, status)
            return
        if not self._dispatch(POST_ROUTES, body):
            self._send_json({"ok": False, "error": "Unknown endpoint."},
                            HTTPStatus.NOT_FOUND)

    def end_headers(self):
        # The editor reads JSON it has just written; a cached copy would show
        # the previous version straight after a save.
        if urlparse(self.path).path.startswith(("/data/", "/generated/")):
            self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Content-Security-Policy", "frame-ancestors 'none'")
        super().end_headers()

    def _is_hidden_path(self) -> bool:
        """True for any request touching a dot-prefixed path segment.

        .git, .edge-profile and .DS_Store are all inside the document root and
        none of them is part of the editor. Serving them is never intended.
        """
        path = unquote(urlparse(self.path).path)
        return any(part.startswith(".") for part in path.split("/") if part)

    def _is_log_path(self) -> bool:
        return unquote(urlparse(self.path).path).startswith("/logs/")

    def _static_allowed(self) -> bool:
        parts = [p for p in unquote(urlparse(self.path).path).split("/") if p]
        if not parts:
            return True
        if "__pycache__" in parts or parts[-1].endswith((".py", ".pyc")):
            return False
        head = parts[0]
        if len(parts) == 1:
            return head in STATIC_RESOURCE_FILES
        if head == "user_manual":
            return (parts[1] != "source" and
                    parts[-1].lower().endswith(MANUAL_STATIC_SUFFIXES))
        if head in STATIC_RESOURCE_DIRS:
            return True
        if head == "data":
            return len(parts) == 2 and parts[1] in STATIC_DATA_FILES
        if head == "generated":
            return len(parts) == 2 and parts[1].lower().endswith(".sas")
        if head == "templates":
            return len(parts) == 2 and parts[1] in SUPPORT_PROGRAMS
        return False

    def translate_path(self, path):  # noqa: D401 - inherited API
        """Map static requests into resource or work directories."""
        parsed_path = unquote(urlparse(path).path)
        parts = [part for part in PurePosixPath(parsed_path).parts
                 if part not in ("", "/")]
        if any(part in ("..", ".") for part in parts):
            return str(ROOT / "__invalid_path__")

        if parts and parts[0] in ("data", "generated", "logs"):
            base = ROOT
        elif parts and parts[0] == "templates":
            base = P.template_dir().parent
        else:
            base = RESOURCE_DIR
        target = base.joinpath(*parts) if parts else base
        try:
            target.resolve().relative_to(base.resolve())
        except ValueError:
            return str(ROOT / "__invalid_path__")
        return str(target)

    def send_head(self):
        if (not self._host_allowed() or self._is_hidden_path() or
                self._is_log_path() or not self._static_allowed()):
            self.send_error(HTTPStatus.NOT_FOUND, "Not found")
            return None
        return super().send_head()


def _chrome_executable() -> str | None:
    """Find Google Chrome without changing the user's default browser."""
    if sys.platform.startswith("win"):
        try:
            import winreg
            key_path = r"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe"
            for hive in (winreg.HKEY_CURRENT_USER, winreg.HKEY_LOCAL_MACHINE):
                try:
                    with winreg.OpenKey(hive, key_path) as key:
                        path = winreg.QueryValue(key, None)
                    if path and Path(path).is_file():
                        return path
                except OSError:
                    continue
        except ImportError:
            pass
        for root in (os.environ.get("PROGRAMFILES", r"C:\Program Files"),
                     os.environ.get("PROGRAMFILES(X86)", r"C:\Program Files (x86)"),
                     os.environ.get("LOCALAPPDATA", "")):
            if root:
                path = Path(root) / "Google" / "Chrome" / "Application" / "chrome.exe"
                if path.is_file():
                    return str(path)
    elif sys.platform == "darwin":
        for base in (Path("/Applications"), Path.home() / "Applications"):
            path = base / "Google Chrome.app" / "Contents" / "MacOS" / "Google Chrome"
            if path.is_file():
                return str(path)
    return shutil.which("google-chrome") or shutil.which("google-chrome-stable") or shutil.which("chrome")


def _launch_chrome(url: str) -> bool:
    """Open a normal Chrome window with the user's regular Chrome profile."""
    exe = _chrome_executable()
    if not exe:
        return False
    try:
        subprocess.Popen([exe, url], close_fds=True)
        return True
    except OSError:
        return False


def open_editor_window(url: str) -> None:
    """Open Chrome, or the default browser if Chrome is unavailable."""
    if _launch_chrome(url):
        return
    try:
        import webbrowser
        webbrowser.open(url)
    except Exception:
        pass


def make_server(host: str = DEFAULT_HOST, port: int = DEFAULT_PORT,
                allow_remote: bool = False) -> ThreadingHTTPServer:
    """Bind the editor server and record which Host headers it answers to."""
    httpd = ThreadingHTTPServer((host, port), Handler)
    bound = httpd.server_address[1]
    allowed = {f"127.0.0.1:{bound}", f"localhost:{bound}", f"[::1]:{bound}"}
    if allow_remote and host not in LOOPBACK_HOSTS:
        allowed.add(f"{host}:{bound}".lower())
    httpd.allowed_hosts = allowed
    return httpd



def _repair_startup_custom_blocks() -> list[str]:
    """Persist a stale work-folder repair once, before accepting requests."""
    document = _read_json_file(METADATA_FILE, {"reports": []})
    changed = A.repair_document_custom_blocks(document, P.template_dir())
    if not changed:
        return []
    saved, status = api_save({}, {"metadata": document,
        "description": "refresh-spec-custom-blocks (auto)", "force": True})
    if not saved.get("ok"):
        raise ValueError(saved.get("error") or f"Automatic metadata repair failed ({status})")
    with _WRITE_LOCK:
        path = DATA_DIR / "tlf_change_log.json"
        change_log = _read_json_file(path, {"entries": []})
        change_log.setdefault("entries", []).insert(0, {
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "actor": "tlf_server", "action": "refresh-spec-custom-blocks",
            "detail": "; ".join(changed),
        })
        with path.open("w", encoding="utf-8", newline="") as handle:
            json.dump(change_log, handle, indent=2, ensure_ascii=False)
            handle.write("\n")
    LOG.event("INFO", "auto-repaired split custom blocks: " + "; ".join(changed), "-", "NOTE")
    return changed


def serve(host: str = DEFAULT_HOST, port: int = DEFAULT_PORT,
          open_browser: bool = False, allow_remote: bool = False) -> int:
    """Run the server until interrupted."""
    if host not in LOOPBACK_HOSTS and not allow_remote:
        print(f"Refusing to listen on {host}. TLF Studio has no user "
              "authentication; use --allow-remote only on a trusted network.",
              file=sys.stderr)
        return 2
    if host not in LOOPBACK_HOSTS:
        print("WARNING: TLF Studio is reachable from other machines and has "
              "no authentication.", file=sys.stderr)
    log_path = LOG.configure(ROOT)
    _log_template_inventory()
    _repair_startup_custom_blocks()
    repo = _repo()
    httpd = make_server(host, port, allow_remote)
    url = f"http://{host}:{port}/"
    LOG.event("INFO",
              f"server start version={Handler.server_version} host={host} "
              f"port={port} resource={RESOURCE_DIR} work={ROOT} "
              f"frozen={bool(getattr(sys, 'frozen', False))} "
              f"seeded={SEEDED_WORK_DIR} versioning="
              f"{'git' if repo.available else 'files'}",
              "-", "NOTE")
    LOG.event("INFO",
              f"startup paths frozen={bool(getattr(sys, 'frozen', False))} "
              f"resourceDir={RESOURCE_DIR} workDir={ROOT} "
              f"seeded={SEEDED_WORK_DIR}",
              "-", "NOTE")

    _console("TLF Studio")
    _console(f"  editor      {url}")
    _console(f"  work dir    {ROOT}")
    _console(f"  data folder {ROOT}")
    _console(f"  resources   {RESOURCE_DIR}")
    _console(f"  file        {METADATA_FILE.relative_to(ROOT)}")
    _console(f"  log         {log_path}")
    if repo.available:
        author = repo.status()["author"]
        _console(f"  versions    Git repo at {repo.root}"
                 f"{' (created)' if repo.created else ''}")
        _console(f"  author      {author['name']} <{author['email']}>")
    else:
        store = _store()
        _console(f"  versions    dated copies in {store.dir}")
        _console("              Git is not usable here, so versions are kept as")
        _console("              files. Saving, history and restore all work.")
    _console("\nCtrl+C to stop.\n")

    if open_browser:
        open_editor_window(url)

    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        _console("\nStopped.")
    finally:
        LOG.event("INFO", f"server stopped host={host} port={port}",
                  "-", "NOTE")
        httpd.server_close()
    return 0


def main(argv=None) -> int:
    import argparse
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--open", action="store_true",
                        help="Open the editor in a browser once the server is up.")
    parser.add_argument("--allow-remote", action="store_true",
                        help="Allow non-loopback hosts on a trusted network.")
    args = parser.parse_args(argv)
    return serve(args.host, args.port, args.open, args.allow_remote)


if __name__ == "__main__":
    raise SystemExit(main())
