# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Internal task logging for TLF Studio.

The log is for debugging local runs. It must never be able to make TLF Studio
fail, so every public function degrades quietly if the file cannot be written.
"""

from __future__ import annotations

import contextlib
import logging
import os
import re
import sys
import time
import traceback
import uuid
from datetime import datetime
from logging.handlers import RotatingFileHandler
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_paths as P  # noqa: E402

ROOT = P.work_dir()
LOG_DIR = ROOT / "logs"
LOG_FILE = LOG_DIR / "tlf_studio_server.log"
DISABLED = False

MAX_MESSAGE = 500
MAX_ITEM_PROBLEMS = 5
MAX_TASK_ITEMS = 25

_LOGGER = logging.getLogger("tlf_studio")
_LOGGER.propagate = False
_CONFIGURED_PATH: Path | None = None
_HANDLER: logging.Handler | None = None
_CONTROL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")


class _Formatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        created = datetime.fromtimestamp(record.created).astimezone()
        stamp = created.strftime("%Y-%m-%d %H:%M:%S")
        stamp += f".{int(record.msecs):03d} " + created.strftime("%z")
        level = "WARN" if record.levelname == "WARNING" else record.levelname
        task_id = getattr(record, "task_id", "-") or "-"
        event = getattr(record, "event", "NOTE") or "NOTE"
        return f"{stamp} {level:<5} {task_id} {event:<6} {record.getMessage()}"


class _SafeRotatingFileHandler(RotatingFileHandler):
    def emit(self, record: logging.LogRecord) -> None:
        global DISABLED
        try:
            super().emit(record)
        except Exception:
            DISABLED = True
            try:
                sys.stderr.write(_Formatter().format(record) + "\n")
            except Exception:
                pass


def _level(value: str | None) -> int:
    name = (value or os.environ.get("TLF_STUDIO_LOG_LEVEL") or "INFO").upper()
    return {
        "DEBUG": logging.DEBUG,
        "INFO": logging.INFO,
        "WARN": logging.WARNING,
        "WARNING": logging.WARNING,
        "ERROR": logging.ERROR,
    }.get(name, logging.INFO)


def configure(root: Path, level: str | None = None) -> Path:
    """Attach the rotating file handler once, return the log path."""
    global ROOT, LOG_DIR, LOG_FILE, DISABLED, _CONFIGURED_PATH, _HANDLER

    ROOT = Path(root)
    LOG_DIR = ROOT / "logs"
    LOG_FILE = LOG_DIR / "tlf_studio_server.log"
    wanted_level = _level(level)
    _LOGGER.setLevel(wanted_level)

    if _HANDLER is not None and _CONFIGURED_PATH == LOG_FILE:
        _HANDLER.setLevel(wanted_level)
        return LOG_FILE

    if _HANDLER is not None:
        _LOGGER.removeHandler(_HANDLER)
        try:
            _HANDLER.close()
        except Exception:
            pass
        _HANDLER = None

    try:
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a", encoding="utf-8"):
            pass
        handler: logging.Handler = _SafeRotatingFileHandler(
            LOG_FILE,
            maxBytes=5_000_000,
            backupCount=3,
            encoding="utf-8",
            delay=True,
        )
        DISABLED = False
    except Exception:
        handler = (logging.StreamHandler(sys.stderr)
                   if sys.stderr is not None else logging.NullHandler())
        DISABLED = True

    handler.setFormatter(_Formatter())
    handler.setLevel(wanted_level)
    _LOGGER.addHandler(handler)
    _HANDLER = handler
    _CONFIGURED_PATH = LOG_FILE
    return LOG_FILE


def close() -> None:
    """Detach and close the file handler, so its log folder can be deleted.

    Windows cannot remove a folder while the rotating handler holds the log
    open. ``configure`` attaches a new handler when it is called again.
    """
    global _HANDLER, _CONFIGURED_PATH
    if _HANDLER is None:
        return
    _LOGGER.removeHandler(_HANDLER)
    try:
        _HANDLER.close()
    except Exception:
        pass
    _HANDLER = None
    _CONFIGURED_PATH = None


def new_task_id(kind: str) -> str:
    safe = re.sub(r"[^a-z0-9_.-]+", "-", str(kind).strip().lower()).strip("-")
    return f"{safe or 'task'}-{uuid.uuid4().hex[:4]}"


def clean(value: object, *, allow_newline: bool = False) -> str:
    text = str(value if value is not None else "")
    original = len(text)
    if allow_newline:
        text = _CONTROL_RE.sub(" ", text)
    else:
        text = _CONTROL_RE.sub(" ", text.replace("\r", " ").replace("\n", " "))
    if len(text) > MAX_MESSAGE:
        text = text[:MAX_MESSAGE - 24].rstrip() + f"... ({original} chars)"
    return text


def _fields(fields: dict) -> str:
    kept = []
    for key, value in fields.items():
        if value is None or value == "":
            continue
        kept.append(f"{clean(key)}={clean(value)}")
    return ", ".join(kept)


def _elapsed(seconds: float) -> str:
    if seconds < 60:
        return f"{seconds:.1f}s"
    minutes = int(seconds // 60)
    return f"{minutes}:{int(seconds % 60):02d}"


def _done_message(kind: str, totals: dict, elapsed: float) -> str:
    if kind == "generate":
        return (f"{totals.get('generated', 0)} generated, "
                f"{totals.get('failed', 0)} failed, "
                f"{totals.get('warnings', 0)} with warnings in {_elapsed(elapsed)}")
    if kind == "generate-to-folder":
        return (f"{totals.get('created', 0)} created, "
                f"{totals.get('updated', 0)} updated, "
                f"{totals.get('unchanged', 0)} unchanged, "
                f"{totals.get('ambiguous', 0)} ambiguous, "
                f"{totals.get('failed', 0)} failed in {_elapsed(elapsed)}")
    if kind == "run-programs":
        return (f"{totals.get('ok', 0)} ok, {totals.get('error', 0)} error, "
                f"{totals.get('missing', 0)} missing, "
                f"{totals.get('ambiguous', 0)} ambiguous in {_elapsed(elapsed)}")
    if kind == "qc-template":
        return (f"{totals.get('programs', 0)} programs, "
                f"{totals.get('differences', 0)} differed in {_elapsed(elapsed)}")
    if kind == "download-programs":
        return (f"{totals.get('programs', 0)} programs, "
                f"{totals.get('missing', 0)} missing, "
                f"{totals.get('bytes', 0)} bytes in {_elapsed(elapsed)}")
    detail = _fields(totals)
    return f"{detail + ' in ' if detail else ''}{_elapsed(elapsed)}"


def event(level: str, message: str, task_id: str = "-", event_type: str = "NOTE") -> None:
    lvl = _level(level)
    try:
        _LOGGER.log(lvl, clean(message), extra={
            "task_id": clean(task_id) or "-",
            "event": clean(event_type) or "NOTE",
        })
    except Exception:
        pass


def exception(task_id: str, exc: BaseException, context: str) -> None:
    event("ERROR", f"{context} failed: {type(exc).__name__}: {exc}",
          task_id, "FAILED")
    for line in traceback.format_exception(type(exc), exc, exc.__traceback__):
        for part in line.rstrip().splitlines():
            event("ERROR", part, task_id, "NOTE")


class Task:
    def __init__(self, kind: str, summary: str, fields: dict):
        self.kind = kind
        self.summary = summary
        self.fields = fields
        self.id = new_task_id(kind)
        self.started = time.monotonic()
        self.totals: dict = {}
        self._items = 0
        self._suppressed = 0

    def start(self) -> None:
        detail = _fields(self.fields)
        event("INFO", f"{self.summary}{' (' + detail + ')' if detail else ''}",
              self.id, "START")

    def info(self, message: str) -> None:
        event("INFO", message, self.id, "ITEM")

    def detail(self, message: str) -> None:
        event("DEBUG", message, self.id, "ITEM")

    def problem(self, message: str) -> None:
        if self._items < MAX_TASK_ITEMS or _LOGGER.isEnabledFor(logging.DEBUG):
            event("WARN", message, self.id, "ITEM")
        else:
            self._suppressed += 1
        self._items += 1

    def failure(self, message: str) -> None:
        event("ERROR", message, self.id, "ITEM")

    def failed(self, message: str) -> None:
        elapsed = time.monotonic() - self.started
        event("ERROR", f"{message} after {_elapsed(elapsed)}", self.id, "FAILED")

    def count(self, **totals) -> None:
        self.totals.update(totals)

    def finish(self) -> None:
        if self._suppressed:
            event("WARN",
                  f"... and {self._suppressed} more "
                  "(set TLF_STUDIO_LOG_LEVEL=DEBUG for all)",
                  self.id, "ITEM")
        elapsed = time.monotonic() - self.started
        event("INFO", _done_message(self.kind, self.totals, elapsed),
              self.id, "DONE")

    def fail(self, exc: BaseException) -> None:
        elapsed = time.monotonic() - self.started
        event("ERROR", f"{type(exc).__name__}: {exc} after {_elapsed(elapsed)}",
              self.id, "FAILED")
        for line in traceback.format_exception(type(exc), exc, exc.__traceback__):
            for part in line.rstrip().splitlines():
                event("ERROR", part, self.id, "NOTE")


@contextlib.contextmanager
def task(kind: str, summary: str, **fields):
    """Log START, yield a Task, log DONE or FAILED with the elapsed time."""
    current = Task(kind, summary, fields)
    current.start()
    try:
        yield current
    except Exception as exc:
        current.fail(exc)
        raise
    else:
        current.finish()
