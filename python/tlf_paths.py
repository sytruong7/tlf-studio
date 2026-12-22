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


LEGACY_INSTALL_MARKER = ".tlf-legacy-install"
MIGRATE_ENV = "TLF_STUDIO_MIGRATE"


def _is_source_checkout(folder: Path) -> bool:
    return (folder / ".git").exists() or (folder / "tests").is_dir()


def legacy_migration_wanted(resource: Path) -> tuple[bool, str]:
    """Whether the app folder's own state may be copied, and why (or why not).

    Migration copies a person's name, history and settings, so it only runs
    when asked for: the folder is marked as the user's own pre-1.0 install, or
    ``TLF_STUDIO_MIGRATE=1`` is set. A source checkout never qualifies.
    """
    resource = Path(resource)
    if _is_source_checkout(resource):
        return False, "the app folder is a source checkout"
    if (resource / LEGACY_INSTALL_MARKER).is_file():
        return True, f"{LEGACY_INSTALL_MARKER} is present"
    if os.environ.get(MIGRATE_ENV, "").strip() == "1":
        return True, f"{MIGRATE_ENV}=1"
    return False, f"neither {LEGACY_INSTALL_MARKER} nor {MIGRATE_ENV}=1 is set"


def _legacy_candidates(resource: Path) -> list[str]:
    found = [rel for rel in LEGACY_STATE_FILES if (resource / rel).is_file()]
    versions = resource / "data" / "versions"
    if versions.is_dir():
        found += sorted(str(path.relative_to(resource)).replace(os.sep, "/")
                        for path in versions.rglob("*") if path.is_file())
    return found


def migrate_legacy_state(resource: Path, work: Path, log=None) -> list[str]:
    """Copy state an older, in-folder install left inside the app folder. Once.

    Runs only when :func:`legacy_migration_wanted` allows it. When it skips a
    folder that holds such state, ``log`` (if given) is called with a message
    naming what would have been copied.
    """
    resource, work = Path(resource).resolve(), Path(work).resolve()
    if resource == work or (work / MIGRATION_MARKER).exists():
        return []
    legacy = ((resource / "data" / "versions").is_dir() or
              (resource / "user-name.txt").is_file() or
              (resource / "data" / "tlf_change_log.json").is_file())
    if not legacy:
        return []
    wanted, reason = legacy_migration_wanted(resource)
    if not wanted:
        if log is not None:
            candidates = _legacy_candidates(resource)
            shown = ", ".join(candidates[:12])
            more = f" and {len(candidates) - 12} more" if len(candidates) > 12 else ""
            log(f"legacy state not migrated ({reason}); it would have copied "
                f"{len(candidates)} files: {shown}{more}")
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


# Shared, non-personal files a new work folder starts from. Never add user
# state here (user-name.txt, protocol.txt, current_selections.json,
# tlf_change_log.json, program_folder.json, studies.json, git_usage.json or
# generated/): they would hand one person's identity and history to everyone.
SEED_DATA_FILES = (
    "tlf_metadata.json",
    "tlf_schema.json",
    "tlf_templates.json",
    "tlf_projects.json",
    "tlf_study_formats.json",
    "tlf_data_dictionary.json",
    "tlf_bootstrap.js",
)


def ensure_seeded(resource: Path, work: Path) -> bool:
    """First run: copy the shared seed files into the writable work folder.

    Only the files in :data:`SEED_DATA_FILES` are copied. Existing files are
    never overwritten. Returns True when anything was copied.
    """
    resource = Path(resource)
    work = Path(work)
    work.mkdir(parents=True, exist_ok=True)
    changed = False
    for name in SEED_DATA_FILES:
        changed = _copy_file_if_absent(resource / "data" / name,
                                       work / "data" / name) or changed
    return changed
