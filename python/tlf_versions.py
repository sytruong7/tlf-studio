# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- filesystem version history, for when Git cannot be used.

Git is the primary way TLF Studio keeps history, and nothing here changes
that. This module is the fallback for the machines where Git is missing, or
is installed but unusable -- a folder on a mount that will not let Git clear
its own index lock, a repository somebody's IT policy has made read-only, a
laptop where the install has not happened yet.

The rule it exists to keep is simple: **a save must never be lost because
versioning was unavailable.** So when Git is out, every save also drops a
timestamped copy of the TLF Studio file into ``data/versions/``. Those copies
can be listed, viewed, compared and restored exactly like commits -- the
records this module returns have the same shape the Git path returns, so the
editor never has to know which one it is talking to.

Layout
------
``data/versions/tlf_metadata_YYYYMMDD_HHMMSS_<seq><hash>.json``
    One snapshot -- byte-for-byte the file that was saved. The timestamp is
    UTC, because a local timestamp sorts wrongly the moment a file crosses a
    machine or a daylight-saving boundary. The three digits after it order
    saves made within the same second, and the three hash characters tie the
    name to its contents. Sorting these names is sorting the history.
``data/versions/index.json``
    The descriptions, authors and line counts, which the filenames cannot
    carry. It is a convenience, not the source of truth: if it is deleted or
    corrupted the snapshots on disk are still the history, and this module
    rebuilds what it can from them.

Snapshot ids are always derived here, from the clock and the content. Nothing
that arrives from a browser is ever used to build a path -- an id coming back
in is matched against a strict pattern and then looked up, never joined.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import re
from datetime import datetime, timezone
from pathlib import Path

#: ``tlf_metadata_20260818_141530_0009f3.json`` -> id ``20260818_141530_0009f3``
FILE_PREFIX = "tlf_metadata_"
FILE_SUFFIX = ".json"
INDEX_NAME = "index.json"
VERSIONS_DIRNAME = "versions"

#: An id is a UTC stamp, a sequence and a short content hash, and nothing else
#: -- see ``_new_id``. Anchored, fixed width, digits and hex only, so no id can
#: contain a separator, a dot or a traversal segment even before it is used.
_ID = re.compile(r"^\d{8}_\d{6}_[0-9a-f]{6}$")

#: How much history to keep. Snapshots are small (a few hundred KB at most)
#: but unbounded growth in a folder the user also browses is its own problem.
MAX_SNAPSHOTS = 100
MAX_AGE_DAYS = 365

DEFAULT_AUTHOR_NAME = "TLF Studio User"
DEFAULT_AUTHOR_EMAIL = "tlfstudio@localhost"


def safe_id(value) -> str:
    """Return ``value`` if it is a well-formed snapshot id, else ``""``.

    This is the only door ids come through. It rejects rather than sanitises,
    because there is no such thing as a partially valid id here -- anything
    that does not match was not produced by this module.
    """
    text = str(value or "").strip()
    return text if _ID.match(text) else ""


def _now() -> datetime:
    return datetime.now(timezone.utc)


class VersionStore:
    """Timestamped copies of one file, in one folder.

    ``live`` is the file being versioned (``data/tlf_metadata.json``);
    snapshots go in ``versions/`` beside it. Every method returns the same
    dictionaries the Git path returns, so :mod:`tlf_server` can hand either
    one to the editor unchanged.
    """

    def __init__(self, live: Path, folder: str = ""):
        self.live = Path(live)
        self.dir = self.live.parent / VERSIONS_DIRNAME
        self.folder = str(folder or self.live.parent.parent)
        self.error = ""

    # -- paths -----------------------------------------------------------

    @property
    def index_path(self) -> Path:
        return self.dir / INDEX_NAME

    def path_for(self, version_id: str) -> Path:
        """The snapshot file for an id, or a path that will not exist.

        ``version_id`` is validated first, so the name is assembled from
        digits and hex characters -- never from caller text. An id that does
        not match returns a path that is inside the versions folder and does
        not exist, so callers fail the same way they would on a missing file.
        """
        clean = safe_id(version_id)
        if not clean:
            return self.dir / "__invalid__"
        return self.dir / f"{FILE_PREFIX}{clean}{FILE_SUFFIX}"

    def _ensure_dir(self) -> None:
        self.dir.mkdir(parents=True, exist_ok=True)

    # -- index -----------------------------------------------------------

    def _read_index(self) -> dict:
        try:
            data = json.loads(self.index_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}
        entries = data.get("versions") if isinstance(data, dict) else None
        if not isinstance(entries, list):
            return {}
        return {safe_id(e.get("id")): e for e in entries
                if isinstance(e, dict) and safe_id(e.get("id"))}

    def _write_index(self, records: list) -> None:
        payload = {"version": 1, "file": self.live.name, "versions": records}
        temp = self.index_path.with_suffix(".json.tmp")
        try:
            temp.write_text(json.dumps(payload, indent=2, ensure_ascii=False)
                            + "\n", encoding="utf-8")
            temp.replace(self.index_path)
        except OSError:
            # The snapshots are the history; losing their labels is a
            # cosmetic failure and must not fail a save.
            pass

    # -- listing ---------------------------------------------------------

    def _snapshot_ids(self) -> list:
        """Every snapshot on disk, oldest first.

        Read from the directory rather than the index so a snapshot copied in
        by hand, or left behind by a crashed index write, still shows up.
        """
        try:
            names = list(self.dir.iterdir())
        except OSError:
            return []
        ids = []
        for path in names:
            name = path.name
            if not name.startswith(FILE_PREFIX) or not name.endswith(FILE_SUFFIX):
                continue
            candidate = safe_id(name[len(FILE_PREFIX):-len(FILE_SUFFIX)])
            if candidate:
                ids.append(candidate)
        # The id starts with a fixed-width UTC stamp, so lexical order is
        # chronological order.
        return sorted(ids)

    def _record(self, version_id: str, entry: dict, version_number: int,
                is_current: bool) -> dict:
        """One history row, in the shape the Git path produces.

        ``sha``/``shortSha`` carry the snapshot id so the editor's existing
        version plumbing -- selection, compare, restore -- works untouched.
        """
        stamp = entry.get("timestamp") or _id_to_iso(version_id)
        return {
            "sha": version_id,
            "shortSha": version_id.rsplit("_", 1)[-1],
            "authorName": entry.get("authorName") or DEFAULT_AUTHOR_NAME,
            "authorEmail": entry.get("authorEmail") or DEFAULT_AUTHOR_EMAIL,
            "date": stamp,
            "message": entry.get("message") or "Saved TLF Studio file",
            "added": int(entry.get("added") or 0),
            "removed": int(entry.get("removed") or 0),
            "versionId": f"v{version_number}",
            "isCurrent": is_current,
            "storage": "files",
        }

    def history(self, limit: int = 100) -> dict:
        """Version list, newest first -- same contract as ``Repo.history``."""
        ids = self._snapshot_ids()
        index = self._read_index()
        total = len(ids)
        rows = []
        for position, version_id in enumerate(reversed(ids)):
            rows.append(self._record(version_id, index.get(version_id, {}),
                                     total - position, position == 0))
        cut = max(1, int(limit or 100))
        return {"ok": True, "hasRepo": bool(ids), "commits": rows[:cut],
                "error": "", "storage": "files"}

    def latest_id(self) -> str:
        ids = self._snapshot_ids()
        return ids[-1] if ids else ""

    # -- writing ---------------------------------------------------------

    def save(self, text: str, message: str = "", author=None) -> dict:
        """Write one snapshot of ``text``.

        Returns ``{"ok", "committed", "sha", "shortSha", "error"}`` -- the
        same keys ``Repo.commit`` returns, with ``committed`` meaning "a new
        version now exists". Like the Git path, saving content identical to
        the newest version does not create a duplicate.
        """
        try:
            self._ensure_dir()
        except OSError as exc:
            return {"ok": False, "committed": False, "sha": "", "shortSha": "",
                    "error": f"Could not create the versions folder: {exc}",
                    "storage": "files"}

        digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
        previous_id = self.latest_id()
        previous_text = self._read_snapshot(previous_id) if previous_id else ""
        if previous_text == text:
            return {"ok": True, "committed": False, "sha": previous_id,
                    "shortSha": previous_id.rsplit("_", 1)[-1],
                    "error": "", "storage": "files"}

        version_id = self._new_id(digest)
        target = self.path_for(version_id)
        temp = target.with_suffix(".json.tmp")
        try:
            temp.write_text(text, encoding="utf-8")
            temp.replace(target)
        except OSError as exc:
            return {"ok": False, "committed": False, "sha": "", "shortSha": "",
                    "error": f"Could not write the snapshot: {exc}",
                    "storage": "files"}

        added, removed = _count_changes(previous_text, text)
        name, email = _author(author)
        index = self._read_index()
        index[version_id] = {
            "id": version_id,
            "timestamp": _id_to_iso(version_id),
            "message": message or "Saved TLF Studio file",
            "authorName": name,
            "authorEmail": email,
            "size": len(text.encode("utf-8")),
            "sha256": digest,
            "added": added,
            "removed": removed,
        }
        self._prune(index)
        return {"ok": True, "committed": True, "sha": version_id,
                "shortSha": version_id.rsplit("_", 1)[-1], "error": "",
                "storage": "files"}

    def _new_id(self, digest: str) -> str:
        """A UTC stamp, a sequence within that second, and a content hash.

        The whole history is ordered by sorting these strings, so an id has to
        sort chronologically even when two saves land in the same second --
        which they do during a restore, and constantly in tests. A bare
        content hash would order those two arbitrarily and put the newer
        version underneath the older one. The three-digit sequence fixes the
        order; the three hash characters keep the name tied to its content.
        """
        stamp = _now().strftime("%Y%m%d_%H%M%S")
        prefix = f"{stamp}_"
        used = [i for i in self._snapshot_ids() if i.startswith(prefix)]
        start = 0
        if used:
            try:
                start = int(used[-1][len(prefix):len(prefix) + 3], 10) + 1
            except ValueError:
                start = len(used)
        for sequence in range(start, 1000):
            candidate = f"{prefix}{sequence:03d}{digest[:3]}"
            if not self.path_for(candidate).exists():
                return candidate
        return f"{prefix}999{digest[:3]}"

    def _prune(self, index: dict) -> None:
        """Drop snapshots past the retention limits, then rewrite the index.

        Age is taken from the id, not the file's mtime, because copying a
        folder rewrites mtimes and would silently expire real history.
        """
        ids = self._snapshot_ids()
        keep = set(ids[-MAX_SNAPSHOTS:]) if len(ids) > MAX_SNAPSHOTS else set(ids)
        cutoff = _now().timestamp() - MAX_AGE_DAYS * 86400
        newest = ids[-1] if ids else ""
        for version_id in list(keep):
            if version_id == newest:
                continue
            moment = _id_to_datetime(version_id)
            if moment and moment.timestamp() < cutoff:
                keep.discard(version_id)

        for version_id in ids:
            if version_id in keep:
                continue
            try:
                self.path_for(version_id).unlink()
            except OSError:
                # A snapshot that will not delete stays in the index so it is
                # still listed rather than becoming an orphan.
                keep.add(version_id)
                continue
            index.pop(version_id, None)

        ordered = [index[i] for i in sorted(keep) if i in index]
        self._write_index(ordered)

    # -- reading ---------------------------------------------------------

    def _read_snapshot(self, version_id: str) -> str:
        try:
            return self.path_for(version_id).read_text(encoding="utf-8")
        except (OSError, ValueError):
            return ""

    def show(self, version_id: str) -> dict:
        clean = safe_id(version_id)
        if not clean:
            return {"ok": False, "content": "", "error": "Invalid version id.",
                    "storage": "files"}
        path = self.path_for(clean)
        if not path.is_file():
            return {"ok": False, "content": "",
                    "error": "That version is no longer on disk.",
                    "storage": "files"}
        try:
            return {"ok": True, "content": path.read_text(encoding="utf-8"),
                    "sha": clean, "error": "", "storage": "files"}
        except OSError as exc:
            return {"ok": False, "content": "",
                    "error": f"Could not read that version: {exc}",
                    "storage": "files"}

    def diff(self, older: str, newer: str = "") -> dict:
        """Unified diff between two snapshots, or between one and the live file."""
        old_id = safe_id(older)
        if not old_id:
            return {"ok": False, "diff": "", "error": "Invalid version id.",
                    "storage": "files"}
        old = self.show(old_id)
        if not old["ok"]:
            return {"ok": False, "diff": "", "error": old["error"],
                    "storage": "files"}

        new_id = safe_id(newer)
        if new_id:
            new = self.show(new_id)
            if not new["ok"]:
                return {"ok": False, "diff": "", "error": new["error"],
                        "storage": "files"}
            new_text, new_label = new["content"], new_id
        else:
            try:
                new_text = self.live.read_text(encoding="utf-8")
            except OSError as exc:
                return {"ok": False, "diff": "",
                        "error": f"Could not read the current file: {exc}",
                        "storage": "files"}
            new_label = "current"

        lines = difflib.unified_diff(
            old["content"].splitlines(keepends=True),
            new_text.splitlines(keepends=True),
            fromfile=f"a/{self.live.name} @ {old_id}",
            tofile=f"b/{self.live.name} @ {new_label}",
            n=3,
        )
        return {"ok": True, "diff": "".join(lines), "older": old_id,
                "newer": new_label, "error": "", "storage": "files"}

    # -- restoring -------------------------------------------------------

    def restore(self, version_id: str, description: str = "",
                author=None) -> dict:
        """Bring a snapshot back, the same way the Git path does.

        Snapshot what is on disk now, copy the chosen version over the live
        file, then record that as a new version. History only ever moves
        forward -- restoring never removes the version it replaced.
        """
        clean = safe_id(version_id)
        if not clean:
            return {"ok": False, "error": "Invalid version id.",
                    "storage": "files"}
        chosen = self.show(clean)
        if not chosen["ok"]:
            return {"ok": False, "error": chosen["error"], "storage": "files"}

        try:
            current = self.live.read_text(encoding="utf-8")
        except OSError:
            current = ""
        snapshot = {"sha": ""}
        if current:
            snapshot = self.save(current, f"Snapshot before restoring "
                                          f"{clean}", author)

        temp = self.live.with_suffix(".json.tmp")
        try:
            temp.write_text(chosen["content"], encoding="utf-8")
            temp.replace(self.live)
        except OSError as exc:
            return {"ok": False,
                    "error": f"Could not write the TLF Studio file: {exc}",
                    "storage": "files"}

        message = description or f"Restored version {clean}"
        result = self.save(chosen["content"], message, author)
        if not result["ok"]:
            return {"ok": False, "error": result["error"], "storage": "files"}
        return {"ok": True, "sha": result["sha"] or clean,
                "shortSha": result["shortSha"],
                "snapshotSha": snapshot.get("sha", ""),
                "restoredFrom": clean, "error": "", "storage": "files"}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _id_to_datetime(version_id: str):
    clean = safe_id(version_id)
    if not clean:
        return None
    try:
        moment = datetime.strptime(clean[:15], "%Y%m%d_%H%M%S")
    except ValueError:
        return None
    return moment.replace(tzinfo=timezone.utc)


def _id_to_iso(version_id: str) -> str:
    moment = _id_to_datetime(version_id)
    return moment.isoformat() if moment else ""


def _count_changes(before: str, after: str) -> tuple:
    """Added and removed line counts, matching what ``--numstat`` reports."""
    diff = difflib.ndiff(before.splitlines(), after.splitlines())
    added = removed = 0
    for line in diff:
        if line.startswith("+ "):
            added += 1
        elif line.startswith("- "):
            removed += 1
    return added, removed


def _author(author) -> tuple:
    if isinstance(author, (tuple, list)) and len(author) >= 2:
        return (str(author[0] or DEFAULT_AUTHOR_NAME),
                str(author[1] or DEFAULT_AUTHOR_EMAIL))
    if isinstance(author, dict):
        return (str(author.get("name") or DEFAULT_AUTHOR_NAME),
                str(author.get("email") or DEFAULT_AUTHOR_EMAIL))
    return DEFAULT_AUTHOR_NAME, DEFAULT_AUTHOR_EMAIL
