# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- Git-backed version control for the TLF Studio file.

Modelled on how DoLoup versions the files it manages (``_git_ensure_repo``,
``_git_ensure_initial_commit``, ``_git_history_for_pathspec``,
``_git_read_file_at_pathspec`` and the ``/api/git/rollback`` handler in
``DoLoup_server.py``). The same shapes are reproduced here so history looks and
behaves the same on both sides:

  * a repository is created on demand rather than being a prerequisite,
  * an empty initial commit gives every later commit a parent,
  * a dedicated ``.tlf-history`` Git directory keeps metadata history out of
    the source checkout,
  * history comes from ``git log --follow --numstat`` so a rename does not
    truncate it and every version carries its own added/removed line counts,
  * a restore takes a snapshot of the current state *first*, then checks the
    old version out and commits it, so a restore is itself an undoable version
    rather than a destructive rewrite.

One deliberate difference from DoLoup: an enclosing source repository is not
used by default. Set ``TLF_STUDIO_USE_ENCLOSING_REPO=1`` to opt into that old
behaviour. A legacy metadata-only repository at the work folder itself is still
used so existing TLF Studio histories keep working.

Everything here shells out to the ``git`` binary. Nothing is imported beyond
the standard library, and every function degrades to a clear "no repo" result
rather than raising when Git is absent.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import time
from pathlib import Path

DEFAULT_AUTHOR_NAME = "TLF Studio User"
DEFAULT_AUTHOR_EMAIL = "tlfstudio@localhost"
HISTORY_DIR_NAME = ".tlf-history"
_GIT_DIRS: dict[str, str] = {}

#: Written by the editor, read for commit authorship. Same convention as
#: DoLoup's user-name.txt: full name on the first line, e-mail on the second.
USER_NAME_FILE = "user-name.txt"

#: A sentinel that cannot appear in a commit subject, so `git log` output can be
#: split back into records without a fragile field count.
_COMMIT_MARK = "__TLF_COMMIT__"
_LOG_FORMAT = _COMMIT_MARK + "%H|%h|%an|%ae|%aI|%s"

#: How long to keep retrying when another Git process holds index.lock.
_LOCK_RETRY_SECONDS = 3.0
_LOCK_RETRY_SLEEP = 0.15


class GitError(RuntimeError):
    """Raised for a Git failure the caller is expected to surface."""


# ---------------------------------------------------------------------------
# Availability and repository discovery
# ---------------------------------------------------------------------------

def is_installed() -> bool:
    """True when a ``git`` binary can be found.

    Checks PATH, and if that misses, the handful of places an installer
    actually puts Git -- adding the directory to this process's PATH when it
    finds one. A fresh install typically only appears on PATH for *new* shells,
    which would otherwise mean "installed successfully, still unavailable"
    until the server was restarted.
    """
    if shutil.which("git") is not None:
        return True
    return _adopt_git_from_known_location()


def version() -> str:
    if not is_installed():
        return ""
    result = _run_raw(["git", "--version"], cwd=None)
    return (result.stdout or "").strip()


#: Where each platform's installers put Git. Checked only when PATH misses.
_KNOWN_GIT_DIRS = {
    "darwin": ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin",
               "/Library/Developer/CommandLineTools/usr/bin"],
    "windows": [r"C:\Program Files\Git\cmd",
                r"C:\Program Files (x86)\Git\cmd",
                r"C:\Program Files\Git\bin"],
    "linux": ["/usr/bin", "/usr/local/bin", "/bin", "/snap/bin"],
}


def _adopt_git_from_known_location() -> bool:
    """Find Git outside PATH and put its directory on PATH. """
    binary = "git.exe" if current_platform() == "windows" else "git"
    for directory in _KNOWN_GIT_DIRS.get(current_platform(), []):
        candidate = Path(directory) / binary
        try:
            if not candidate.is_file():
                continue
        except OSError:
            continue
        os.environ["PATH"] = directory + os.pathsep + os.environ.get("PATH", "")
        return True
    return False


def current_platform() -> str:
    """``darwin``, ``windows`` or ``linux``."""
    import sys as _sys
    if _sys.platform.startswith("darwin"):
        return "darwin"
    if _sys.platform.startswith("win"):
        return "windows"
    return "linux"


# ---------------------------------------------------------------------------
# Installing Git
#
# TLF Studio detects a missing Git at startup, but it never installs one on
# its own. Installing system software can want the network, an administrator,
# or an interactive package-manager prompt, and none of those belong in a
# side effect of opening an editor. Every function below runs only when the
# user has pressed the button or passed --install-git.
#
# Two rules the implementations follow:
#
#   * every subprocess has a timeout. These run inside an HTTP handler, and a
#     package manager waiting forever on a password prompt would wedge the
#     server rather than fail;
#   * `sudo -n` (non-interactive) only. If the machine wants a password we
#     cannot collect it through a web page, so we return the exact command for
#     the user to run in a terminal instead of hanging while pretending to.
# ---------------------------------------------------------------------------

#: Long enough for a package download on a slow link, short enough that a
#: wedged installer does not hold the request open indefinitely.
_INSTALL_TIMEOUT = 420
_PROBE_TIMEOUT = 20

GIT_DOWNLOAD_URL = "https://git-scm.com/downloads"
GIT_WINDOWS_URL = "https://git-scm.com/download/win"


def _have(command: str) -> bool:
    return shutil.which(command) is not None


def install_hint() -> dict:
    """OS-specific guidance for installing Git.

    Returned by ``/api/state`` so the editor can describe the fix without
    running anything. ``command`` is what the install action would run;
    ``steps`` is what to do by hand if it cannot.
    """
    system = current_platform()

    if system == "darwin":
        if _have("brew"):
            return {
                "platform": "macOS",
                "method": "Homebrew",
                "command": "brew install git",
                "automatic": True,
                "url": GIT_DOWNLOAD_URL,
                "steps": ["Open Terminal.", "Run: brew install git",
                          "Reopen TLF Studio."],
            }
        return {
            "platform": "macOS",
            "method": "Apple Command Line Tools",
            "command": "xcode-select --install",
            "automatic": True,
            "url": GIT_DOWNLOAD_URL,
            "note": ("This opens Apple's installer in a window of its own. "
                     "TLF Studio cannot see when you finish, so it keeps "
                     "checking."),
            "steps": ["Run: xcode-select --install",
                      "Complete Apple's installer when it appears.",
                      "Press Check again."],
        }

    if system == "windows":
        if _have("winget"):
            return {
                "platform": "Windows",
                "method": "winget",
                "command": "winget install --id Git.Git -e --source winget",
                "automatic": True,
                "url": GIT_WINDOWS_URL,
                "steps": ["Open PowerShell.",
                          "Run: winget install --id Git.Git -e --source winget",
                          "Open a new terminal and restart TLF Studio."],
            }
        return {
            "platform": "Windows",
            "method": "manual download",
            "command": "",
            "automatic": False,
            "url": GIT_WINDOWS_URL,
            "steps": [f"Download Git for Windows from {GIT_WINDOWS_URL}",
                      "Run the installer and accept the defaults.",
                      "Restart TLF Studio."],
        }

    manager = _linux_package_manager()
    if manager:
        return {
            "platform": "Linux",
            "method": manager["name"],
            "command": " ".join(manager["display"]),
            "automatic": True,
            "url": GIT_DOWNLOAD_URL,
            "steps": ["Open a terminal.",
                      "Run: " + " ".join(manager["display"]),
                      "Reopen TLF Studio."],
        }
    return {
        "platform": "Linux",
        "method": "manual",
        "command": "",
        "automatic": False,
        "url": GIT_DOWNLOAD_URL,
        "steps": ["Install Git with your distribution's package manager.",
                  f"See {GIT_DOWNLOAD_URL}", "Reopen TLF Studio."],
    }


def _linux_package_manager():
    """The first supported package manager on this machine, or None.

    ``command`` is what we would run (non-interactive sudo); ``display`` is
    what to tell the user to run themselves, which uses plain sudo because
    they *can* answer a password prompt.
    """
    candidates = [
        {"name": "apt", "probe": "apt-get",
         "command": ["sudo", "-n", "sh", "-c",
                     "apt-get update && apt-get install -y git"],
         "display": ["sudo", "apt-get", "install", "-y", "git"]},
        {"name": "dnf", "probe": "dnf",
         "command": ["sudo", "-n", "dnf", "install", "-y", "git"],
         "display": ["sudo", "dnf", "install", "-y", "git"]},
        {"name": "yum", "probe": "yum",
         "command": ["sudo", "-n", "yum", "install", "-y", "git"],
         "display": ["sudo", "yum", "install", "-y", "git"]},
        {"name": "apk", "probe": "apk",
         "command": ["sudo", "-n", "apk", "add", "git"],
         "display": ["sudo", "apk", "add", "git"]},
    ]
    for candidate in candidates:
        if _have(candidate["probe"]):
            # Running as root already: sudo is unnecessary and often absent.
            if hasattr(os, "geteuid") and os.geteuid() == 0:
                candidate = dict(candidate)
                candidate["command"] = [a for a in candidate["command"]
                                        if a not in ("sudo", "-n")]
            return candidate
    return None


def _installed_result(message: str = "Git is installed.") -> dict:
    return {"ok": True, "installed": True, "gitVersion": version(),
            "message": message, "manualSteps": []}


def _manual_result(message: str, hint: dict, detail: str = "") -> dict:
    return {"ok": False, "installed": False, "gitVersion": "",
            "message": message, "manualSteps": hint.get("steps", []),
            "url": hint.get("url", ""), "detail": detail[:800]}


def install_git() -> dict:
    """Attempt to install Git for this operating system.

    Only ever called from ``POST /api/git/install`` or ``--install-git``, both
    of which require the user to ask. Returns a JSON-safe dict; it never
    raises, because the caller is an HTTP handler and a traceback is not an
    answer anybody can act on.
    """
    if is_installed():
        return _installed_result("Git was already installed.")

    hint = install_hint()
    system = current_platform()

    try:
        if system == "darwin":
            outcome = _install_macos(hint)
        elif system == "windows":
            outcome = _install_windows(hint)
        else:
            outcome = _install_linux(hint)
    except subprocess.TimeoutExpired:
        return _manual_result(
            "The installer did not finish in time. It may still be running -- "
            "check for an installer window, then press Check again.", hint)
    except OSError as exc:
        return _manual_result(
            f"Could not start the installer: {exc}", hint, str(exc))

    # Whatever the installer said, the only question that matters is whether
    # Git is on the machine now.
    if is_installed():
        return _installed_result()
    return outcome


def _install_macos(hint: dict) -> dict:
    if _have("brew"):
        result = _run_raw(["brew", "install", "git"], cwd=None,
                          timeout=_INSTALL_TIMEOUT)
        if is_installed():
            return _installed_result()
        return _manual_result(
            "Homebrew could not install Git.", hint,
            (result.stderr or result.stdout or "").strip())

    # xcode-select --install hands off to Apple's own installer and returns
    # immediately, so a zero exit code means "the window opened", not "Git is
    # installed". The editor keeps checking.
    result = _run_raw(["xcode-select", "--install"], cwd=None,
                      timeout=_PROBE_TIMEOUT)
    combined = ((result.stdout or "") + (result.stderr or "")).lower()

    if "already installed" in combined:
        return _manual_result(
            "The Command Line Tools are installed but Git was not found. "
            "Install Git directly, or run: brew install git", hint, combined)

    return {
        "ok": False, "installed": False, "gitVersion": "",
        "pending": True,
        "message": ("Apple's Command Line Tools installer has been opened. "
                    "Finish it in that window -- TLF Studio will keep "
                    "checking, or press Check again."),
        "manualSteps": hint.get("steps", []),
        "url": hint.get("url", ""),
        "detail": combined[:800],
    }


def _install_windows(hint: dict) -> dict:
    if not _have("winget"):
        return _manual_result(
            "winget is not available on this machine, so Git has to be "
            "installed by hand.", hint)

    result = _run_raw(["winget", "install", "--id", "Git.Git", "-e",
                       "--source", "winget", "--accept-package-agreements",
                       "--accept-source-agreements"],
                      cwd=None, timeout=_INSTALL_TIMEOUT)
    if is_installed():
        return _installed_result()
    return _manual_result(
        "winget ran but Git is still not on PATH. It may need a new terminal, "
        "or the install may not have completed.", hint,
        (result.stderr or result.stdout or "").strip())


def _install_linux(hint: dict) -> dict:
    manager = _linux_package_manager()
    if not manager:
        return _manual_result(
            "No supported package manager was found, so Git has to be "
            "installed by hand.", hint)

    result = _run_raw(manager["command"], cwd=None, timeout=_INSTALL_TIMEOUT)
    if is_installed():
        return _installed_result()

    combined = ((result.stderr or "") + (result.stdout or "")).lower()
    if "password" in combined or "sudo" in combined or result.returncode == 1:
        return _manual_result(
            "Installing Git here needs administrator rights, which TLF Studio "
            "cannot ask for. Run this in a terminal: " +
            " ".join(manager["display"]), hint, combined)
    return _manual_result(
        f"{manager['name']} could not install Git.", hint, combined)


def _run_raw(command: list, cwd, env=None,
             timeout=None) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(command, cwd=cwd, env=env, timeout=timeout,
                              capture_output=True, text=True, check=False)
    except OSError as exc:
        return subprocess.CompletedProcess(command, 127, stdout="",
                                           stderr=f"{command[0]}: {exc}")


def _normalize(folder) -> str:
    """Absolute, symlink-resolved path, or '' when the input is unusable."""
    text = str(folder or "").strip()
    if not text:
        return ""
    try:
        return str(Path(text).expanduser().resolve())
    except OSError:
        return os.path.abspath(text)


def _env_for(root, env=None):
    git_dir = _GIT_DIRS.get(_normalize(root)) if root else None
    if not git_dir:
        return env
    merged = dict(os.environ if env is None else env)
    merged["GIT_DIR"] = git_dir
    merged["GIT_WORK_TREE"] = _normalize(root)
    return merged


def _use_enclosing_repo() -> bool:
    return os.environ.get("TLF_STUDIO_USE_ENCLOSING_REPO", "").strip().lower() in (
        "1", "true", "yes")


def _is_metadata_only_repo(root: str) -> bool:
    """A legacy TLF Studio history repo tracks nothing outside data/."""
    result = _run_raw(["git", "ls-files"], cwd=root)
    if result.returncode != 0:
        return False
    files = [line for line in (result.stdout or "").splitlines() if line.strip()]
    return all(name.startswith("data/") for name in files)


def init_dedicated_repo(folder: str) -> dict:
    """Create (or attach) <folder>/.tlf-history as a separate GIT_DIR."""
    folder = _normalize(folder)
    git_dir = os.path.join(folder, HISTORY_DIR_NAME)
    _GIT_DIRS[folder] = git_dir
    if os.path.isdir(git_dir):
        return {"ok": True, "root": folder, "created": False, "error": ""}
    result = _run_raw(["git", "init"], cwd=folder, env=_env_for(folder))
    if result.returncode != 0:
        _GIT_DIRS.pop(folder, None)
        return {"ok": False, "root": "", "created": False,
                "error": f"git init failed: {(result.stderr or '').strip()}"}
    return {"ok": True, "root": folder, "created": True, "error": ""}


def _with_safe_directory(command: list, root: str) -> list:
    return [command[0], "-c", f"safe.directory={root}"] + command[1:]


def find_repo_root(folder: str) -> str:
    """The root of the repository containing ``folder``, or '' if there is none."""
    resolved = _normalize(folder)
    if not resolved or not is_installed() or not os.path.isdir(resolved):
        return ""
    result = _run_raw(["git", "rev-parse", "--show-toplevel"], cwd=resolved)
    if result.returncode != 0:
        return ""
    return _normalize((result.stdout or "").strip())


def ensure_repo(folder: str) -> dict:
    """Make sure ``folder`` has a TLF Studio history repository."""
    resolved = _normalize(folder)
    if not resolved or not os.path.isdir(resolved):
        return {"ok": False, "root": "", "created": False,
                "error": f"Folder not found: {folder}"}
    if not is_installed():
        return {"ok": False, "root": "", "created": False,
                "error": "Git is not installed, so versions cannot be saved."}

    existing = find_repo_root(resolved)
    if existing:
        if (_use_enclosing_repo() or
                (existing == resolved and _is_metadata_only_repo(existing))):
            return {"ok": True, "root": existing, "created": False, "error": ""}

    return init_dedicated_repo(resolved)


# ---------------------------------------------------------------------------
# Locking and low-level running
# ---------------------------------------------------------------------------

def _index_lock(root: str) -> Path:
    git_dir = _GIT_DIRS.get(_normalize(root))
    return Path(git_dir) / "index.lock" if git_dir else Path(root) / ".git" / "index.lock"


def _clear_stale_lock(root: str) -> bool:
    """Clear an index.lock left behind by a Git process that died.

    Only touched when it is older than twice the retry window -- a lock
    younger than that probably belongs to a live process, and clearing it
    would corrupt whatever that process is doing.

    If the delete itself is refused, there is nothing useful to fall back to:
    a filesystem that will not let us remove index.lock will not let Git
    remove its own either, so Git cannot commit there at all. Say so through
    the caller's error rather than working around it.
    """
    lock = _index_lock(root)
    try:
        if not lock.exists():
            return False
        if time.time() - lock.stat().st_mtime < _LOCK_RETRY_SECONDS * 2:
            return False
        lock.unlink()
        return True
    except OSError:
        return False


def run(root: str, command: list, env=None) -> subprocess.CompletedProcess:
    """Run a Git command, retrying briefly while the index is locked.

    Surviving the whole retry window is the evidence that the lock is
    abandoned rather than held by something making progress, so that is when
    it gets cleared and the command is tried once more.
    """
    deadline = time.time() + _LOCK_RETRY_SECONDS
    while True:
        result = _run_raw(command, cwd=root, env=_env_for(root, env))
        stderr = (result.stderr or "").lower()
        if result.returncode != 0 and "dubious ownership" in stderr:
            retried = _run_raw(_with_safe_directory(command, _normalize(root)),
                               cwd=root, env=_env_for(root, env))
            if retried.returncode != 0 and "dubious ownership" in (
                    retried.stderr or "").lower():
                retried.stderr = (
                    (retried.stderr or "").strip() +
                    f'\nRun this yourself if you trust the folder: git config '
                    f'--global --add safe.directory "{_normalize(root)}"'
                )
            return retried
        locked = result.returncode != 0 and "index.lock" in stderr
        if not locked:
            return result
        if time.time() >= deadline:
            if _clear_stale_lock(root):
                return _run_raw(command, cwd=root, env=_env_for(root, env))
            return _explain_lock(result, root)
        time.sleep(_LOCK_RETRY_SLEEP)


def _explain_lock(result: subprocess.CompletedProcess, root: str):
    """Replace Git's lock message when the cause is a filesystem that cannot
    delete, which is the difference between "wait and retry" and "this will
    never work here"."""
    lock = _index_lock(root)
    if not lock.exists():
        return result
    try:
        probe = lock.with_name("tlf-write-probe")
        probe.write_text("", encoding="utf-8")
        probe.unlink()
    except OSError:
        result.stderr = (
            f"This folder does not allow files to be deleted, so Git cannot "
            f"clear its own lock at {lock}. Versioning needs a normal local "
            f"filesystem -- a network share or a sandboxed mount will not "
            f"work. Editing and saving are unaffected."
        )
    return result


# ---------------------------------------------------------------------------
# Authorship
# ---------------------------------------------------------------------------

_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
_AUTHOR_EMAIL = re.compile(
    r"[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@"
    r"[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?"
    r"(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*"
)


def valid_author_email(value: str) -> bool:
    return _AUTHOR_EMAIL.fullmatch(value) is not None


def read_author(folder: str) -> tuple:
    """Commit author, from ``user-name.txt`` then Git config then defaults.

    The file format is DoLoup's: full name on one line, e-mail on another,
    either bare or as ``Name: value`` pairs.
    """
    name = ""
    email = ""

    path = Path(folder) / USER_NAME_FILE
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
                elif _EMAIL.match(value) or valid_author_email(value):
                    email = email or value
                else:
                    name = name or value
    except OSError:
        pass

    if (not name or not email) and is_installed():
        for key, target in (("user.name", "name"), ("user.email", "email")):
            result = _run_raw(["git", "config", "--get", key], cwd=folder)
            value = (result.stdout or "").strip()
            if value:
                if target == "name" and not name:
                    name = value
                if target == "email" and not email:
                    email = value

    return (name or DEFAULT_AUTHOR_NAME, email or DEFAULT_AUTHOR_EMAIL)


def _author_env(folder: str) -> dict:
    name, email = read_author(folder)
    return {
        **os.environ,
        "GIT_AUTHOR_NAME": name,
        "GIT_AUTHOR_EMAIL": email,
        "GIT_COMMITTER_NAME": name,
        "GIT_COMMITTER_EMAIL": email,
    }


def ensure_initial_commit(root: str, folder: str) -> dict:
    """Guarantee the repository has at least one commit.

    A repository with no HEAD cannot be logged, diffed or checked out, and
    every one of those paths would need its own special case. One empty commit
    removes all of them.
    """
    head = run(root, ["git", "rev-parse", "--verify", "HEAD"])
    if head.returncode == 0:
        return {"ok": True, "created": False, "error": ""}

    env = _author_env(folder)
    commit = run(root, ["git", "commit", "--allow-empty", "-m",
                        "Initial commit"], env=env)
    if commit.returncode != 0:
        return {"ok": False, "created": False,
                "error": f"git commit failed: {(commit.stderr or '').strip()}"}
    return {"ok": True, "created": True, "error": ""}


# ---------------------------------------------------------------------------
# Repository handle
# ---------------------------------------------------------------------------

class Repo:
    """A repository plus one tracked file, which is all TLF Studio needs.

    ``folder`` is the directory being versioned (the work folder); ``target``
    is the file within it (``data/tlf_metadata.json``). ``pathspec`` is the
    target expressed relative to the repository work tree.
    """

    def __init__(self, folder: str, target: str):
        self.folder = _normalize(folder)
        self.target = _normalize(target)
        self.root = ""
        self.pathspec = ""
        self.available = False
        self.error = ""
        self.created = False

    # -- lifecycle -------------------------------------------------------

    def open(self, create: bool = True) -> "Repo":
        """Resolve (and optionally create) the repository. Never raises."""
        if not is_installed():
            self.error = "Git is not installed, so versions cannot be saved."
            return self

        root = ""
        dedicated = os.path.join(self.folder, HISTORY_DIR_NAME)
        if os.path.isdir(dedicated):
            root = init_dedicated_repo(self.folder)["root"]
        else:
            found = find_repo_root(self.folder)
            if found and (_use_enclosing_repo() or
                          (found == self.folder and _is_metadata_only_repo(found))):
                root = found
            elif create:
                result = init_dedicated_repo(self.folder)
                if not result["ok"]:
                    self.error = result["error"]
                    return self
                root = result["root"]
                self.created = result["created"]
        if not root:
            self.error = "No Git repository."
            return self

        self.root = root
        try:
            self.pathspec = os.path.relpath(self.target, root).replace(os.sep, "/")
        except ValueError:
            self.error = "The TLF Studio file is outside the repository."
            return self
        if self.pathspec.startswith(".."):
            self.error = "The TLF Studio file is outside the repository."
            return self

        initial = ensure_initial_commit(self.root, self.folder)
        if not initial["ok"]:
            self.error = initial["error"]
            return self

        self.available = True
        return self

    def status(self) -> dict:
        """A small summary for the editor's status strip."""
        name, email = read_author(self.folder)
        payload = {
            "available": self.available,
            "installed": is_installed(),
            "gitVersion": version(),
            "root": self.root,
            "pathspec": self.pathspec,
            "createdRepo": self.created,
            "error": self.error,
            "author": {"name": name, "email": email},
            "dirty": False,
            "branch": "",
        }
        if not self.available:
            return payload

        porcelain = run(self.root, ["git", "status", "--porcelain", "--",
                                    self.pathspec])
        payload["dirty"] = bool((porcelain.stdout or "").strip())
        branch = run(self.root, ["git", "rev-parse", "--abbrev-ref", "HEAD"])
        if branch.returncode == 0:
            payload["branch"] = (branch.stdout or "").strip()
        return payload

    # -- writing ---------------------------------------------------------

    def commit(self, message: str, allow_empty: bool = False) -> dict:
        """Stage the target file and commit it.

        Returns ``{"ok", "committed", "sha", "shortSha", "error"}``.
        ``committed`` is False with ``ok`` True when there was nothing to
        commit -- saving an unchanged file is not an error.
        """
        if not self.available:
            return {"ok": False, "committed": False, "sha": "", "shortSha": "",
                    "error": self.error or "No Git repository."}

        add = run(self.root, ["git", "add", "--", self.pathspec])
        if add.returncode != 0:
            return {"ok": False, "committed": False, "sha": "", "shortSha": "",
                    "error": f"git add failed: {(add.stderr or '').strip()}"}

        staged = run(self.root, ["git", "diff", "--cached", "--quiet", "--",
                                 self.pathspec])
        if staged.returncode == 0 and not allow_empty:
            head = run(self.root, ["git", "rev-parse", "HEAD"])
            short = run(self.root, ["git", "rev-parse", "--short", "HEAD"])
            return {"ok": True, "committed": False,
                    "sha": (head.stdout or "").strip(),
                    "shortSha": (short.stdout or "").strip(),
                    "error": ""}

        command = ["git", "commit", "-m", message or "Update TLF Studio file",
                   "--", self.pathspec]
        if allow_empty:
            # --allow-empty and an explicit pathspec do not combine, so an
            # empty commit has to be made without one.
            command = ["git", "commit", "--allow-empty", "-m",
                       message or "Update TLF Studio file"]

        result = run(self.root, command, env=_author_env(self.folder))
        if result.returncode != 0:
            return {"ok": False, "committed": False, "sha": "", "shortSha": "",
                    "error": f"git commit failed: {(result.stderr or '').strip()}"}

        head = run(self.root, ["git", "rev-parse", "HEAD"])
        short = run(self.root, ["git", "rev-parse", "--short", "HEAD"])
        return {"ok": True, "committed": True,
                "sha": (head.stdout or "").strip(),
                "shortSha": (short.stdout or "").strip(),
                "error": ""}

    # -- reading ---------------------------------------------------------

    def history(self, limit: int = 100) -> dict:
        """Version list, newest first.

        ``--follow`` keeps history across a rename of the TLF Studio file;
        ``--numstat`` gives the per-version added/removed line counts the
        editor shows beside each entry.
        """
        if not self.available:
            return {"ok": False, "hasRepo": False, "commits": [],
                    "error": self.error or "No Git repository."}

        result = run(self.root, [
            "git", "log", "--follow", f"--max-count={max(1, int(limit))}",
            f"--format={_LOG_FORMAT}", "--numstat", "--", self.pathspec,
        ])
        if result.returncode != 0:
            stderr = (result.stderr or "").strip()
            if "does not have any commits yet" in stderr.lower():
                return {"ok": True, "hasRepo": True, "commits": [], "error": ""}
            return {"ok": False, "hasRepo": True, "commits": [],
                    "error": stderr or "git log failed"}

        commits = _parse_log(result.stdout or "")
        total = len(commits)
        for index, commit in enumerate(commits):
            # Newest is the highest version number, so v1 stays v1 forever
            # rather than being renumbered by every new save.
            commit["versionId"] = f"v{total - index}"
            commit["isCurrent"] = index == 0
        return {"ok": True, "hasRepo": True, "commits": commits, "error": "",
                "pathspec": self.pathspec}

    def show(self, sha: str) -> dict:
        """The target file's contents at ``sha``."""
        if not self.available:
            return {"ok": False, "content": "",
                    "error": self.error or "No Git repository."}
        clean = _safe_sha(sha)
        if not clean:
            return {"ok": False, "content": "", "error": "Invalid revision."}
        result = run(self.root, ["git", "show", f"{clean}:{self.pathspec}"])
        if result.returncode != 0:
            return {"ok": False, "content": "",
                    "error": (result.stderr or "git show failed").strip()}
        return {"ok": True, "content": result.stdout, "sha": clean, "error": ""}

    def diff(self, older: str, newer: str = "") -> dict:
        """Unified diff of the target file between two revisions."""
        if not self.available:
            return {"ok": False, "diff": "",
                    "error": self.error or "No Git repository."}
        old = _safe_sha(older)
        new = _safe_sha(newer) if newer else ""
        if not old:
            return {"ok": False, "diff": "", "error": "Invalid revision."}
        command = ["git", "diff", "--unified=3", old]
        if new:
            command.append(new)
        command += ["--", self.pathspec]
        result = run(self.root, command)
        if result.returncode not in (0, 1):
            return {"ok": False, "diff": "",
                    "error": (result.stderr or "git diff failed").strip()}
        return {"ok": True, "diff": result.stdout, "older": old,
                "newer": new or "HEAD", "error": ""}

    # -- restoring -------------------------------------------------------

    def restore(self, sha: str, description: str = "") -> dict:
        """Bring the target file back to its state at ``sha``.

        Three steps, in this order, following DoLoup's rollback handler:

          1. commit whatever is currently on disk, so the state being replaced
             is recoverable even if it was never saved;
          2. check the old version out;
          3. commit that as a new version, described as a restore.

        A restore therefore moves history forward. Nothing is rewritten and
        nothing is lost, which is the only version-control behaviour that is
        safe to expose to a one-click button.
        """
        if not self.available:
            return {"ok": False, "error": self.error or "No Git repository."}
        clean = _safe_sha(sha)
        if not clean:
            return {"ok": False, "error": "Invalid revision."}

        target_path = Path(self.target)
        had_file = target_path.is_file()
        previous = target_path.read_text(encoding="utf-8") if had_file else ""

        snapshot = self.commit("Snapshot before restoring " + clean[:7])

        checkout = run(self.root, ["git", "checkout", clean, "--", self.pathspec])
        if checkout.returncode != 0:
            return {"ok": False,
                    "error": (checkout.stderr or "git checkout failed").strip()}

        message = description or f"Restored version {clean[:7]}"
        result = self.commit(message, allow_empty=True)
        if not result["ok"]:
            # Put the file back the way it was rather than leaving the working
            # tree holding a version that was never committed.
            try:
                if had_file:
                    target_path.write_text(previous, encoding="utf-8")
                elif target_path.exists():
                    target_path.unlink()
            except OSError:
                pass
            return {"ok": False, "error": result["error"]}

        return {"ok": True, "sha": result["sha"], "shortSha": result["shortSha"],
                "snapshotSha": snapshot.get("sha", ""),
                "restoredFrom": clean, "error": ""}


#: Where the TLF Studio file lives inside the folder being versioned. Used
#: only to answer "could Git version *this* file", never to write anything.
DEFAULT_TARGET = os.path.join("data", "tlf_metadata.json")


def git_usable(folder: str, target: str = "", repo=None) -> bool:
    """True when Git can actually version the TLF Studio file in ``folder``.

    Installed is not the same as usable: Git may be present while the folder
    sits on a filesystem where a repository cannot be created, or inside a
    repository whose index is locked, or on a mount that refuses the unlink
    Git needs to clear its own lock. Every one of those looks identical to the
    person saving -- the save works and the version does not appear -- so the
    check is the whole opening sequence, not just the binary.

    Never raises and never installs. When this returns False the caller is
    expected to fall back to filesystem snapshots, not to stop.

    ``repo`` lets a caller that has already opened the repository pass it in;
    opening one costs several Git processes and there is no reason to pay for
    it twice on every save.
    """
    if not is_installed():
        return False
    if repo is not None:
        return bool(getattr(repo, "available", False))
    file_target = target or os.path.join(_normalize(folder), DEFAULT_TARGET)
    try:
        return bool(Repo(folder, file_target).open(create=True).available)
    except Exception:
        return False


# ---------------------------------------------------------------------------
# Parsing helpers
# ---------------------------------------------------------------------------

_SHA = re.compile(r"^[0-9a-fA-F]{4,40}$")


def _safe_sha(value) -> str:
    """Accept only something that looks like a revision.

    The value reaches Git as an argv element rather than through a shell, so
    this is belt and braces -- but a pathspec-shaped revision could still make
    ``git show`` read a file the caller never asked for.
    """
    text = str(value or "").strip()
    if text.upper() == "HEAD":
        return "HEAD"
    return text if _SHA.match(text) else ""


def _parse_log(output: str) -> list:
    """Turn ``git log --numstat`` output into version records."""
    commits = []
    current = None
    for raw in output.splitlines():
        line = raw.rstrip()
        if not line:
            continue
        if line.startswith(_COMMIT_MARK):
            if current:
                commits.append(current)
            parts = line[len(_COMMIT_MARK):].split("|", 5)
            if len(parts) < 6:
                current = None
                continue
            sha, short, author, email, date, message = parts
            current = {
                "sha": sha, "shortSha": short,
                "authorName": author, "authorEmail": email,
                "date": date, "message": message,
                "added": 0, "removed": 0,
            }
            continue
        if current is None:
            continue
        fields = line.split("\t")
        if len(fields) >= 3:
            # A binary file reports "-" rather than a count.
            added, removed = fields[0], fields[1]
            current["added"] += int(added) if added.isdigit() else 0
            current["removed"] += int(removed) if removed.isdigit() else 0
    if current:
        commits.append(current)
    return commits


def describe_changes(before: dict, after: dict) -> str:
    """A one-line summary of what changed, to pre-fill the save dialog.

    The point is that a version's message should say something without the
    user having to type it. Comparing report counts, row counts and which
    reports differ covers almost every real edit.
    """
    before_reports = {_key(r): r for r in (before or {}).get("reports") or []}
    after_reports = {_key(r): r for r in (after or {}).get("reports") or []}

    added = [k for k in after_reports if k not in before_reports]
    removed = [k for k in before_reports if k not in after_reports]
    changed = [k for k in after_reports
               if k in before_reports and after_reports[k] != before_reports[k]]

    parts = []
    if added:
        parts.append(f"added {_listing(added)}")
    if removed:
        parts.append(f"removed {_listing(removed)}")
    if changed:
        detail = []
        for key in changed[:2]:
            rows_before = len((before_reports[key].get("rows") or []))
            rows_after = len((after_reports[key].get("rows") or []))
            if rows_before != rows_after:
                delta = rows_after - rows_before
                detail.append(f"{key} ({delta:+d} row{'' if abs(delta) == 1 else 's'})")
            else:
                detail.append(key)
        more = len(changed) - len(detail)
        parts.append("edited " + ", ".join(detail) +
                     (f" and {more} more" if more > 0 else ""))

    if not parts:
        return "No changes"
    return "; ".join(parts)[:200]


def _key(report: dict) -> str:
    return str((report or {}).get("tab_number") or
               (report or {}).get("tab_program_name") or "").strip()


def _listing(keys: list, limit: int = 2) -> str:
    shown = [k for k in keys[:limit] if k]
    text = ", ".join(shown) or "a report"
    extra = len(keys) - len(shown)
    return text + (f" and {extra} more" if extra > 0 else "")
