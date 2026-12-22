#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- start here.

    python tlf_studio.py

That is the whole command. It starts the local editing server and opens the
editor in your browser. Your edits stay in the browser until you Save; Save
writes data/tlf_metadata.json in your work folder and records a version.

This file is a launcher, not a second implementation: everything below hands
off to python/tlf_cli.py. It exists so the common case is one obvious command
in the folder you are already in, rather than a path into a subdirectory plus
two flags nobody should have to remember.

Other things you can do, all passed straight through:

    python tlf_studio.py --port 9000     # serve on a different port
    python tlf_studio.py --no-open       # serve without opening a browser
    python tlf_studio.py --install-git   # install Git, then serve
    python tlf_studio.py --install-pyreadstat  # install the optional ADaM reader, then serve
    python tlf_studio.py --portable      # keep data next to this script
    python tlf_studio.py --version       # print the version and release date
    python tlf_studio.py --content path  # use a SAS content pack
    python tlf_studio.py import          # workbook -> TLF Studio file
    python tlf_studio.py list            # inventory and validation state
    python tlf_studio.py validate
    python tlf_studio.py generate --all
    python tlf_studio.py generate --report t_demog_001
    python tlf_studio.py normalize --report "Table 9.10.02.67"

Requires Python 3.9+. Git is recommended. `import` also needs openpyxl, and
Word shell export needs python-docx; the launcher checks python-docx before
serving and says how to install it when it is missing.
"""

from __future__ import annotations

import importlib
import json
import os
import socket
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
    ROOT = Path(sys._MEIPASS)
sys.path.insert(0, str(ROOT / "python"))

#: Subcommands tlf_cli understands. Anything that is not one of these and does
#: not start with a dash is passed through untouched, so a typo produces
#: argparse's own error rather than being silently swallowed into `serve`.
COMMANDS = {"toc", "toc-check", "migrate-dedupe-titles", "migrate-variables", "serve", "import", "list", "validate", "generate", "generate-r",
            "normalize", "analysis-spec", "refresh-spec", "migrate-descriptions",
            "migrate-baseline", "migrate-lost-characters", "migrate-shell-templates", "migrate-value-labels",
            "migrate-column-labels", "migrate-desc-layout", "logs", "set-study-status", "normalize-byvars"}

#: Flags this launcher consumes itself rather than passing to tlf_cli.
LAUNCHER_FLAGS = {"--no-open", "--install-git", "--install-pyreadstat", "--portable"}

MIN_PYTHON = (3, 9)
START_PORT = 8770
END_PORT = 8819


def global_value_options() -> set:
    """Read value-taking global options from the CLI parser."""
    import tlf_cli
    return {option for action in tlf_cli.build_parser()._actions
            if action.option_strings and action.nargs != 0
            for option in action.option_strings}


def first_word(args: list) -> str | None:
    options = global_value_options()
    index = 0
    while index < len(args):
        arg = args[index]
        if arg in options:
            if (index + 1 >= len(args) or args[index + 1].startswith("-")
                    or args[index + 1] in COMMANDS):
                raise ValueError(f"{arg} needs a value before the subcommand; use {arg}=VALUE for a directory named like a command.")
            index += 2
            continue
        if arg.split("=", 1)[0] in options and "=" in arg:
            index += 1
            continue
        if not arg.startswith("-"):
            return arg
        index += 1
    return None


def build_argv(argv: list) -> list:
    """Turn what the user typed into a tlf_cli argument list.

    Three cases:

      * nothing at all              -> serve, and open a browser
      * only options (--port 9000)  -> serve with those options, and open
      * a subcommand                -> passed through exactly as given

    ``--no-open`` is handled here rather than in tlf_cli because it only means
    anything against this launcher's default of opening the browser.

    ``--help`` is handled by the caller, not here: folding a bare ``--help``
    into ``serve`` would answer a question about the whole tool with the help
    for one command.
    """
    args = []
    skip_next = False
    for index, arg in enumerate(argv):
        if skip_next:
            skip_next = False
            continue
        if arg in LAUNCHER_FLAGS:
            continue
        if arg == "--content":
            skip_next = index + 1 < len(argv)
            continue
        if arg.startswith("--content="):
            continue
        args.append(arg)
    suppress_open = "--no-open" in argv

    word = first_word(args)
    if word in COMMANDS:
        return args

    if any(arg.split("=", 1)[0] in global_value_options() for arg in args):
        raise ValueError("--data-dir requires a CLI subcommand; serving uses TLF_STUDIO_HOME instead.")

    # No subcommand: this is the default run. Anything the user did pass is
    # taken as options for `serve`.
    command = ["serve"] + args
    if not suppress_open and "--open" not in command:
        command.append("--open")
    return command


def wants_overview(args: list) -> bool:
    """True for a bare ``-h``/``--help`` -- no subcommand in front of it.

    ``python tlf_studio.py --help`` is a question about the tool;
    ``python tlf_studio.py generate --help`` is a question about one command
    and belongs to that command's parser.
    """
    if not any(a in ("-h", "--help") for a in args):
        return False
    return first_word(args) not in COMMANDS


def preflight_git(args: list) -> bool:
    """Report -- and only on request, fix -- a missing Git before serving.

    Startup never installs anything on its own. It says what is missing and
    carries on, because not having version history is a smaller problem than
    an editor that refuses to open. `--install-git` is the explicit opt-in.

    Returns False only when an install was asked for and failed outright, so
    the user sees the reason instead of it scrolling past under a server log.
    """
    import tlf_git

    wants_install = "--install-git" in args
    if tlf_git.is_installed():
        if wants_install:
            print(f"Git is already installed ({tlf_git.version()}).\n")
        return True

    if wants_install:
        if getattr(sys, "frozen", False):
            hint = tlf_git.install_hint()
            print("Git is not installed. Install Git manually, then reopen "
                  "TLF Studio:")
            for step in hint.get("steps", []):
                print(f"    - {step}")
            if hint.get("url"):
                print(f"    {hint['url']}")
            print()
            return True
        hint = tlf_git.install_hint()
        print(f"Installing Git with {hint.get('method', 'the system installer')}"
              f": {hint.get('command', '')}")
        result = tlf_git.install_git()
        print("  " + str(result.get("message", "")))
        for step in result.get("manualSteps", []):
            print(f"    - {step}")
        print()
        if result.get("ok"):
            return True
        # A pending macOS install is not a failure: Apple's installer is open
        # and the editor will keep checking, so the server should still start.
        return bool(result.get("pending"))

    hint = tlf_git.install_hint()
    print("Git was not found. TLF Studio will open, but version history is off.")
    print("Use the Install Git button in the startup banner, or install Git")
    print("manually:")
    if hint.get("command"):
        print(f"    {hint['command']}")
    else:
        print(f"    see {hint.get('url', 'https://git-scm.com/downloads')}")
    print()
    return True


def python_docx_available() -> bool:
    """True when python-docx can provide the Document API."""
    try:
        module = importlib.import_module("docx")
        getattr(module, "Document")
        return True
    except (ImportError, AttributeError):
        return False


def check_python_docx() -> bool:
    """Report whether python-docx is available. Never installs anything."""
    if python_docx_available():
        return True

    if getattr(sys, "frozen", False):
        print("python-docx is not bundled with this TLF Studio build. "
              "Download TLF Shells is unavailable.\n")
        return False

    print("python-docx is not installed, so Download TLF Shells is unavailable.")
    print(f'Install the requirements with: "{sys.executable}" -m pip install '
          "-r requirements.txt\n")
    return False


ensure_python_docx = check_python_docx


def consume_launcher_environment(args: list) -> None:
    """Apply launcher-only flags that affect imports."""
    if "--portable" in args and not os.environ.get("TLF_STUDIO_HOME"):
        os.environ["TLF_STUDIO_HOME"] = str(Path(__file__).resolve().parent)
    for index, arg in enumerate(args):
        if arg == "--content" and index + 1 < len(args):
            os.environ["TLF_STUDIO_CONTENT"] = args[index + 1]
        elif arg.startswith("--content="):
            os.environ["TLF_STUDIO_CONTENT"] = arg.split("=", 1)[1]


def pyreadstat_available() -> bool:
    """True when the ADaM dataset reader is importable."""
    try:
        importlib.import_module("pyreadstat")
        return True
    except ImportError:
        return False


def ensure_pyreadstat(install: bool = False) -> bool:
    """Check the optional ADaM reader and install it only on request."""
    if pyreadstat_available():
        return True

    if getattr(sys, "frozen", False):
        print("pyreadstat is not bundled with this TLF Studio build. "
              "ADaM dataset import will be unavailable.")
        return False

    command = f'"{sys.executable}" -m pip install pyreadstat'
    if not install:
        print(f"ADaM dataset import is unavailable. To enable it, run {command}")
        return False

    print("pyreadstat was not found. Installing it...")
    try:
        result = subprocess.run(
            [sys.executable, "-m", "pip", "install", "pyreadstat"],
            check=False,
        )
    except OSError as exc:
        print(f"Could not run pip: {exc}")
        result = None

    importlib.invalidate_caches()
    available = pyreadstat_available()
    if result is not None and result.returncode == 0 and available:
        print("Installed pyreadstat successfully.\n")
        return True

    print("TLF Studio could not install pyreadstat.")
    print(f"Run {command}, then restart TLF Studio.")
    print("ADaM dataset import will be unavailable until pyreadstat is installed.")
    return False


def command_has_option(command: list, option: str) -> bool:
    return any(arg == option or arg.startswith(option + "=") for arg in command)


def command_option_value(command: list, option: str, default: str) -> str:
    for index, arg in enumerate(command):
        if arg == option and index + 1 < len(command):
            return str(command[index + 1])
        prefix = option + "="
        if arg.startswith(prefix):
            return arg[len(prefix):]
    return default


def port_available(host: str, port: int) -> bool:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
            probe.bind((host, port))
        return True
    except OSError:
        return False


def command_with_port(command: list, port: int) -> list:
    updated = []
    skip_next = False
    replaced = False
    for index, arg in enumerate(command):
        if skip_next:
            skip_next = False
            continue
        if arg == "--port":
            updated.extend(["--port", str(port)])
            skip_next = index + 1 < len(command)
            replaced = True
        elif arg.startswith("--port="):
            updated.append("--port=" + str(port))
            replaced = True
        else:
            updated.append(arg)
    if not replaced:
        updated.extend(["--port", str(port)])
    return updated


def select_startup_port(command: list) -> list | None:
    """Pick the first available default serve port.

    An explicitly supplied --port is left alone; this scan protects the normal
    startup path where TLF Studio owns the default 8770-8819 range.
    """
    if not command or command[0] != "serve" or command_has_option(command, "--port"):
        return command

    host = command_option_value(command, "--host", "127.0.0.1")
    for port in range(START_PORT, END_PORT + 1):
        if port_available(host, port):
            return command_with_port(command, port)
        print(f"Port {port} is in use. Checking the next available port.")

    print("ERROR: All ports 8770–8819 are in use. Contact the administrator "
          "to clean up unused ports.")
    return None


def run_folder_picker(argv: list) -> int:
    initial = argv[0] if argv else ""
    try:
        import tkinter as tk
        from tkinter import filedialog
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        return 2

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
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        return 1


def main(argv=None) -> int:
    if sys.version_info < MIN_PYTHON:
        print(f"TLF Studio needs Python {MIN_PYTHON[0]}.{MIN_PYTHON[1]} or "
              f"newer; this is {sys.version.split()[0]}.", file=sys.stderr)
        return 2

    args = sys.argv[1:] if argv is None else list(argv)

    if args and args[0] == "--pick-folder":
        return run_folder_picker(args[1:])

    if args == ["--version"]:
        import tlf_version
        print(f"TLF Studio {tlf_version.VERSION} (released {tlf_version.RELEASED})")
        return 0

    try:
        overview = wants_overview(args)
        command = None if overview else build_argv(args)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if overview:
        print(__doc__.strip())
        print("\nFor one command's options: "
              "python tlf_studio.py <command> --help")
        return 0

    consume_launcher_environment(args)

    try:
        import tlf_cli
    except ImportError as exc:
        print(f"Could not load TLF Studio from {ROOT / 'python'}: {exc}\n"
              f"Run this script from inside the TLF_Studio folder, and keep it "
              f"next to the python/ directory.", file=sys.stderr)
        return 2

    if not preflight_git(args):
        return 2

    if command and command[0] == "serve":
        check_python_docx()
        ensure_pyreadstat(install="--install-pyreadstat" in args)
        command = select_startup_port(command)
        if command is None:
            return 2

    return tlf_cli.main(command)


if __name__ == "__main__":
    raise SystemExit(main())
