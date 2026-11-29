# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Path resolution for TLF Studio.

PyInstaller one-file builds extract read-only resources into a temporary
``_MEIPASS`` folder. Runtime state has to live somewhere durable instead.
"""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path


def _repo_dir() -> Path:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS).resolve()
    return Path(__file__).resolve().parent.parent


def _is_writable(folder: Path) -> bool:
    try:
        folder.mkdir(parents=True, exist_ok=True)
        probe = folder / ".tlf-studio-write-test"
        probe.write_text("", encoding="utf-8")
        probe.unlink()
        return True
    except OSError:
        return False


def resource_dir() -> Path:
    """Read-only application files (bundle when frozen, repo when not)."""
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS).resolve()
    return _repo_dir().resolve()


def resource_path(*parts: str) -> Path:
    """A read-only application file, wherever the app is running from."""
    return resource_dir().joinpath(*parts)


def template_dir() -> Path:
    return content_dir() / "templates"


def user_data_dir() -> Path:
    """Per-user writable folder used when TLF_STUDIO_HOME is not set."""
    if sys.platform == "darwin":
        return (Path.home() / "Library" / "Application Support" /
                "TLF Studio").resolve()
    if sys.platform.startswith("win"):
        base = os.environ.get("LOCALAPPDATA")
        root = Path(base) if base else Path.home() / "AppData" / "Local"
        return (root / "TLF Studio").resolve()
    base = os.environ.get("XDG_DATA_HOME")
    root = Path(base) if base else Path.home() / ".local" / "share"
    return (root / "tlf-studio").resolve()


def content_dir() -> Path:
    """Root of the SAS content pack: <content>/templates and <content>/macros."""
    override = os.environ.get("TLF_STUDIO_CONTENT", "").strip()
    if override:
        return Path(override).expanduser().resolve()
    return resource_dir()


def macro_dir() -> Path:
    return content_dir() / "macros"


def content_available() -> bool:
    """True when the content pack has SAS template programs."""
    folder = template_dir()
    return folder.is_dir() and any(folder.glob("*.sas"))


def template_file(name: str) -> Path:
    """A named template file, preferring the content pack when present."""
    for base in (template_dir(), resource_path("templates")):
        candidate = base / name
        if candidate.exists():
            return candidate
    return template_dir() / name


def work_dir() -> Path:
    """Writable state: data, generated programs, versions and logs."""
    override = os.environ.get("TLF_STUDIO_HOME")
    if override:
        return Path(override).expanduser().resolve()

    if getattr(sys, "frozen", False):
        exe_dir = Path(sys.executable).resolve().parent
        if _is_writable(exe_dir):
            return exe_dir
    return user_data_dir()


def _copy_file_if_absent(src: Path, dst: Path) -> bool:
    if not src.is_file() or dst.exists():
        return False
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    return True


def _copy_tree_files_if_absent(src: Path, dst: Path) -> bool:
    if not src.is_dir():
        return False
    changed = False
    for path in src.rglob("*"):
        if path.is_dir():
            continue
        rel = path.relative_to(src)
        if rel.parts and rel.parts[0] in {"versions"}:
            continue
        target = dst / rel
        if target.exists():
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
        changed = True
    return changed


LEGACY_STATE_FILES = (
    "data/tlf_metadata.json",
    "data/tlf_change_log.json",
    "data/current_selections.json",
    "data/program_folder.json",
    "data/git_usage.json",
    "data/tlf_generation_profile.json",
    "protocol.txt",
    "user-name.txt",
)
MIGRATION_MARKER = ".migrated-from"


def migrate_legacy_state(resource: Path, work: Path) -> list[str]:
    """Copy state an older, in-folder install left inside the checkout. Once."""
    resource, work = Path(resource).resolve(), Path(work).resolve()
    if resource == work or (work / MIGRATION_MARKER).exists():
        return []
    legacy = ((resource / "data" / "versions").is_dir() or
              (resource / "user-name.txt").is_file() or
              (resource / "data" / "tlf_change_log.json").is_file())
    if not legacy:
        return []

    copied = [rel for rel in LEGACY_STATE_FILES
              if _copy_file_if_absent(resource / rel, work / rel)]
    versions = resource / "data" / "versions"
    if versions.is_dir():
        for path in versions.rglob("*"):
            if path.is_file():
                rel = path.relative_to(resource)
                if _copy_file_if_absent(path, work / rel):
                    copied.append(str(rel).replace(os.sep, "/"))
    work.mkdir(parents=True, exist_ok=True)
    (work / MIGRATION_MARKER).write_text(str(resource) + "\n", encoding="utf-8")
    return copied


def ensure_seeded(resource: Path, work: Path) -> bool:
    """First run: copy bundled seed state into the writable work folder.

    Existing files are never overwritten. Returns True when anything was copied.
    """
    resource = Path(resource)
    work = Path(work)
    work.mkdir(parents=True, exist_ok=True)
    changed = False

    for name in (
        "tlf_metadata.json",
        "tlf_schema.json",
        "tlf_study_formats.json",
        "tlf_templates.json",
        "tlf_projects.json",
        "tlf_bootstrap.js",
        "tlf_change_log.json",
        "current_selections.json",
    ):
        changed = _copy_file_if_absent(resource / "data" / name,
                                       work / "data" / name) or changed
    changed = _copy_tree_files_if_absent(resource / "generated",
                                         work / "generated") or changed
    changed = _copy_file_if_absent(resource / "protocol.txt",
                                   work / "protocol.txt") or changed
    changed = _copy_file_if_absent(resource / "user-name.txt",
                                   work / "user-name.txt") or changed
    return changed
