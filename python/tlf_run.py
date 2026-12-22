# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Submit saved SAS programs sequentially or with a bounded worker pool."""

from __future__ import annotations

import math
import os
import re
import shlex
import shutil
import subprocess
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path, PureWindowsPath
from stat import S_ISREG


def _split(value) -> list[str]:
    if isinstance(value, (list, tuple)):
        return [str(part) for part in value]
    parts = shlex.split(str(value), posix=os.name != "nt")
    if os.name == "nt":
        parts = [part[1:-1] if len(part) > 1 and part[0] == part[-1] and part[0] in "\"'" else part for part in parts]
    return parts


def resolve_executable(sas_path) -> str | None:
    if isinstance(sas_path, str) and Path(sas_path).is_file():
        return str(Path(sas_path).resolve())
    try:
        parts = _split(sas_path or "sas")
    except ValueError:
        return None
    if not parts:
        return None
    if Path(parts[0]).is_file():
        return str(Path(parts[0]).resolve())
    found = shutil.which(parts[0])
    return str(Path(found).resolve()) if found else None


def build_command(sas_path, program, sas_options) -> list[str]:
    program = Path(program)
    if isinstance(sas_path, str) and Path(sas_path).is_file():
        executable = [sas_path]
    else:
        executable = _split(sas_path or "sas")
    if not executable:
        raise ValueError("SAS path is empty.")
    options = _split(sas_options or "")
    command = [*executable, "-sysin", str(program), "-log", str(program.with_suffix(".log")),
               "-print", str(program.with_suffix(".lst")), *options]
    if Path(executable[0]).name.lower().startswith("sas"):
        extras = ["-nosplash", "-icon"] if os.name == "nt" else ["-noterminal"]
        command.extend(flag for flag in extras if flag not in {option.lower() for option in options})
    return command


def write_run_script(folder, settings, programs, windows=(os.name == "nt")) -> Path:
    folder = Path(os.path.abspath(folder))
    programs = [Path(os.path.abspath(program)) for program in programs]
    script = folder / ("run_tlf_programs.bat" if windows else "run_tlf_programs.sh")
    # Reuse the command builder so executable arguments, options and SAS-only
    # batch flags match direct execution on the current platform.
    command = build_command(settings.get("sasPath", "sas"), folder / "_tlf.sas",
                            settings.get("sasOptions", ""))
    sysin = command.index("-sysin")
    prefix, suffix = command[:sysin], command[sysin + 6:]
    user_auto = any(t.lower() in ("-autoexec", "-noautoexec")
                    for t in _split(settings.get("sasOptions", "")))
    if windows != (os.name == "nt") and Path(prefix[0]).name.lower().startswith("sas"):
        options = _split(settings.get("sasOptions", ""))
        extras = ["-nosplash", "-icon"] if windows else ["-noterminal"]
        suffix = options + [flag for flag in extras if flag not in {v.lower() for v in options}]
    header = [f"Generated {time.strftime('%Y-%m-%d %H:%M:%S %z')}", f"Folder: {folder}",
              f"Mode: {settings.get('mode', 'sequential')}",
              f"Settings: {settings}"]
    if windows:
        def quote(values):
            return subprocess.list2cmdline([str(v) for v in values]).replace("%", "%%")

        lines = ["@echo off", "setlocal DisableDelayedExpansion"]
        lines.extend("rem " + line for field in header for line in field.splitlines())
        lines += ['if "%~1"=="" goto run_all', 'pushd "%~dp1" || goto cd_failed']
        if not user_auto:
            lines += ['if not exist "%~dp1autoexec.sas" goto run_plain',
                      quote(prefix) + ' -sysin "%~f1" -autoexec "%~dp1autoexec.sas" -log "%~dpn1.log" -print "%~dpn1.lst"'
                      + (" " + quote(suffix) if suffix else ""),
                      'set "_tlf_sas_rc=%errorlevel%"', "popd", "exit /b %_tlf_sas_rc%", ":run_plain"]
        lines += [quote(prefix) + ' -sysin "%~f1" -log "%~dpn1.log" -print "%~dpn1.lst"'
                  + (" " + quote(suffix) if suffix else ""),
                  'set "_tlf_sas_rc=%errorlevel%"', "popd", "exit /b %_tlf_sas_rc%",
                  ":cd_failed", 'echo ERROR: Could not change to program folder "%~dp1"',
                  "exit /b 10", ":run_all", 'set "_tlf_exit=0"']
        if programs:
            lines += ["for %%P in (" + " ".join('"' + str(p).replace('%', '%%') + '"' for p in programs)
                      + ') do call :run_selected "%%~P"']
        lines += ["exit /b %_tlf_exit%", ":run_selected", 'call "%~f0" "%~1"',
                  'set "_tlf_rc=%errorlevel%"', 'echo %~1 exit=%_tlf_rc%',
                  'if not "%_tlf_rc%"=="0" set "_tlf_exit=%_tlf_rc%"', 'exit /b 0']
        script.write_bytes(("\r\n".join(lines) + "\r\n").encode("utf-8"))
    else:
        lines = ["#!/bin/sh"]
        lines.extend("# " + line for field in header for line in field.splitlines())
        lines += ['if [ "$#" -gt 0 ]; then', '  cd "$(dirname "$1")" || exit 1']
        if not user_auto:
            lines += ['  if [ -f "$PWD/autoexec.sas" ]; then',
                      "    " + shlex.join(prefix) + ' -sysin "$1" -autoexec "$PWD/autoexec.sas" -log "${1%.*}.log" -print "${1%.*}.lst"'
                      + (" " + shlex.join(suffix) if suffix else ""),
                      '    exit "$?"', '  fi']
        lines += ["  " + shlex.join(prefix) + ' -sysin "$1" -log "${1%.*}.log" -print "${1%.*}.lst"'
                  + (" " + shlex.join(suffix) if suffix else ""),
                  '  exit "$?"', "fi", "result=0"]
        if programs:
            lines += ["for program in " + shlex.join([str(p) for p in programs]) + "; do",
                      '  /bin/sh "$0" "$program"', '  code=$?', '  printf "%s exit=%s\\n" "$program" "$code"',
                      '  if [ "$code" -ne 0 ]; then result=$code; fi', "done"]
        lines += ['exit "$result"']
        script.write_bytes(("\n".join(lines) + "\n").encode("utf-8"))
        script.chmod(0o755)
    return script


def script_command(script, program, windows=(os.name == "nt")):
    if windows:
        return 'cmd /d /s /c "' + subprocess.list2cmdline([str(script), str(program)]) + '"'
    return ["/bin/sh", str(script), str(program)]


def prior_run_seconds(log_path) -> float | None:
    """Read the last SAS real-time entry from the final 64 KiB of the log."""
    try:
        with Path(log_path).open("rb") as source:
            size = source.seek(0, os.SEEK_END)
            source.seek(max(0, size - 64 * 1024))
            tail = source.read(64 * 1024).decode("utf-8", errors="replace")
    except OSError:
        return None

    for line in reversed(tail.splitlines()):
        timing = re.fullmatch(r"\s*real time\s+(.+?)\s*", line, re.I)
        if not timing:
            continue
        value = timing[1]
        seconds = re.fullmatch(r"(\d+(?:\.\d+)?)\s+seconds?", value, re.I)
        if seconds:
            elapsed = float(seconds[1])
        elif re.fullmatch(r"\d+:(?:[0-5]\d:)?[0-5]\d(?:\.\d+)?", value):
            elapsed = 0.0
            for field in value.split(":"):
                elapsed = elapsed * 60 + float(field)
        else:
            return None
        return elapsed if math.isfinite(elapsed) and elapsed > 0 else None
    return None


def count_log_issues(path) -> dict[str, int] | None:
    counts = {"errors": 0, "warnings": 0}
    try:
        with Path(path).open(encoding="utf-8", errors="replace") as source:
            for _ in range(50000):
                line = source.readline()
                if not line:
                    break
                line = re.sub(r"^\d+\s*", "", line.lstrip()).lstrip()
                if (re.search(r"%put\s+error:", line, re.I)
                        or re.match(r"ERROR: Insufficient authorization to access", line, re.I)
                        or re.search(r"ERROR: Errors printed on pages", line, re.I)
                        or re.match(r"WARNING: Unable to copy SASUSER registry to WORK registry\.", line, re.I)):
                    continue
                if (re.match(r"ERROR:", line, re.I)
                        or re.match(r"ERROR\s+[0-9][0-9A-Za-z-]*(?=\s|:|$)", line, re.I)
                        or "_error_=1" in line.lower()):
                    counts["errors"] += 1
                if re.match(r"WARNING:", line, re.I):
                    counts["warnings"] += 1
    except OSError:
        return None
    return counts


def find_rtf_outputs(log_path) -> list[str]:
    log_path = Path(log_path)
    outputs = []
    pending, continuations = None, 0
    try:
        with log_path.open(encoding="utf-8", errors="replace") as source:
            for _ in range(50000):
                line = source.readline()
                if not line:
                    break
                match = re.match(r"^\s*NOTE: Writing RTF Body file:\s*(.+)$", line, re.I)
                if match:
                    pending, continuations = match.group(1).strip(), 0
                elif (pending is not None and continuations < 3 and line.strip()
                      and not re.match(r"^\s*(NOTE|WARNING|ERROR):", line, re.I)):
                    pending += line.strip()
                    continuations += 1
                else:
                    pending = None
                if pending is not None:
                    candidate = pending.strip('"\'')
                    if candidate.lower().endswith(".rtf"):
                        windows_path = PureWindowsPath(candidate)
                        if windows_path.is_absolute() and os.name != "nt":
                            resolved = str(windows_path)
                        else:
                            path = Path(candidate)
                            resolved = str((path if path.is_absolute() else log_path.parent / path).resolve())
                        if resolved not in outputs:
                            outputs.append(resolved)
                        pending = None
                    elif continuations >= 3:
                        pending = None
    except OSError:
        return []
    return outputs


def run_programs(paths, settings, progress=None, popen=subprocess.Popen, script=None) -> list[dict]:
    """PATHS accepts Paths or resolved entries, including missing/ambiguous rows."""
    entries = []
    for item in paths:
        if isinstance(item, dict):
            entries.append(dict(item))
        else:
            program = Path(os.path.abspath(item))
            entries.append({"path": program, "fileName": program.name, "relativePath": program.name})
    estimates = {
        entry["fileName"]: prior_run_seconds(Path(entry["path"]).with_suffix(".log"))
        for entry in entries if entry.get("path")
    }
    total, done, label = len(entries), 0, ""
    lock = threading.Lock()
    running = []

    def notify(name, finished=False):
        nonlocal done, label
        with lock:
            if finished:
                done += 1
                if name in running:
                    running.remove(name)
            else:
                label = name
                running.append(name)
            if progress:
                progress(done, total, label, list(running), dict(estimates))

    def run_one(entry):
        notify(entry["fileName"])
        elapsed_start = time.monotonic()
        result = {"fileName": entry["fileName"], "relativePath": entry.get("relativePath", ""),
                  "status": entry.get("status", "error"), "exitCode": None, "log": "",
                  "command": "", "output": "", "elapsed": 0.0}
        try:
            if entry.get("status") in ("missing", "ambiguous", "error"):
                if entry.get("error"):
                    result["error"] = entry["error"]
                if entry.get("matches"):
                    result["matches"] = entry["matches"]
                return result
            program = Path(entry["path"])
            if not program.is_file():
                result["status"] = "missing"
                return result
            log = program.with_suffix(".log")
            result["log"] = str(log)
            before = log.stat() if log.is_file() else None
            started = time.time()
            kwargs = {"cwd": str(program.parent), "stdout": subprocess.PIPE,
                      "stderr": subprocess.STDOUT, "stdin": subprocess.DEVNULL,
                      "text": True, "errors": "replace"}
            if os.name == "nt":
                kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP | 0x08000000
            else:
                kwargs["start_new_session"] = True
            command = (script_command(script, program) if script else
                       build_command(settings.get("sasPath", "sas"), program, settings.get("sasOptions", "")))
            result["command"] = (command if isinstance(command, str) else
                                 subprocess.list2cmdline(command) if os.name == "nt" else shlex.join(command))
            process = popen(command, **kwargs)
            output, _ = process.communicate()
            result["output"] = "\n".join((output or "").splitlines()[-20:])
            result["exitCode"] = process.returncode
            if log.is_file():
                result["issues"] = count_log_issues(log)
            after = log.stat() if log.is_file() else None
            updated = (after is not None and after.st_mtime >= started - 1 and
                       (before is None or (before.st_mtime_ns, before.st_size) != (after.st_mtime_ns, after.st_size)))
            if updated:
                outputs = find_rtf_outputs(log)
                if outputs:
                    try:
                        rtf_stat = Path(outputs[-1]).stat()
                    except OSError:
                        pass
                    else:
                        if S_ISREG(rtf_stat.st_mode) and rtf_stat.st_mtime >= started - 1:
                            result["rtf"] = outputs[-1]
            result["status"] = "ok" if result["exitCode"] in (0, 1) and updated else "error"
            if result["exitCode"] not in (0, 1):
                result["error"] = f"SAS exited with code {result['exitCode']}."
            elif not updated:
                result["error"] = "Log was not updated by this run."
            return result
        except (OSError, ValueError) as exc:
            result["status"] = "error"
            result["error"] = str(exc)
            return result
        finally:
            result["elapsed"] = round(time.monotonic() - elapsed_start, 1)
            notify(entry["fileName"], finished=True)

    if settings.get("mode") == "simultaneous":
        workers = settings.get("maxJobs", 2)
        if type(workers) is not int or not 1 <= workers <= 16:
            raise ValueError("maxJobs must be a whole number from 1 to 16")
        with ThreadPoolExecutor(max_workers=workers) as pool:
            return list(pool.map(run_one, entries))
    return [run_one(entry) for entry in entries]
