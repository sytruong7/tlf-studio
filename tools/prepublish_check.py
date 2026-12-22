# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Check the files that would be included in a fresh public TLF Studio export."""

import html
import os
import re
import subprocess
from pathlib import Path
from zipfile import BadZipFile, ZipFile

ROOT = Path(__file__).resolve().parent.parent
MAX_BYTES = 5_000_000
GENERIC_TERMS = (r"/[U]sers/", r"C:\\Users\\", r"@gmail\.com", r"[c]onfidential")
PRIVATE_TERMS_ENV = "TLF_PRIVATE_TERMS"
PRIVATE_TERMS_FILE = ROOT / "tools/prepublish_terms.txt"
PLACEHOLDERS = re.compile(r"<(?:owner|CONDUCT-CONTACT-EMAIL|github-username)>")
PRIVATE_DIRS = ("macros/archive/", "data/versions/", "generated/", "logs/", "test-results/")
OFFICE_FORMATS = {".docx", ".docm", ".xlsx", ".xlsm"}


def private_terms_file():
    """The private term list: $TLF_PRIVATE_TERMS, else tools/prepublish_terms.txt.

    Keep the real list outside the repository and point the variable at it.
    """
    override = os.environ.get(PRIVATE_TERMS_ENV, "").strip()
    return Path(override) if override else PRIVATE_TERMS_FILE


def identifier_patterns():
    terms = list(GENERIC_TERMS)
    try:
        private_terms = private_terms_file().read_text(encoding="utf-8").splitlines()
    except FileNotFoundError:
        print("WARN Private term list not found; client-identifier scan limited to generic terms"
              f" (set {PRIVATE_TERMS_ENV} to its path)")
    else:
        terms.extend(line for raw in private_terms if (line := raw.strip()) and not line.startswith("#"))
    return [re.compile(term, re.IGNORECASE) for term in terms]


def git_paths(root, *args):
    output = subprocess.check_output(["git", "ls-files", "-z", *args], cwd=root)
    return {path.decode("utf-8", "surrogateescape") for path in output.split(b"\0") if path}


def export_paths(root):
    """Return existing tracked and non-ignored untracked files, in path order."""
    paths = git_paths(root, "--cached", "--others", "--exclude-standard")
    return sorted(name for name in paths if (root / name).exists() or (root / name).is_symlink())


def forbidden_path(name):
    path = Path(name)
    # t_death_003.orig.sas is a deliberate demo report with its own template.
    return (name.lower().startswith(PRIVATE_DIRS) or path.name.lower() == ".ds_store"
            or path.suffix.lower() in {".orig", ".zip", ".tgz"})


def sources(path, contents):
    if path.suffix.lower() in OFFICE_FORMATS:
        with ZipFile(path) as archive:
            for member in archive.infolist():
                if member.filename.endswith((".xml", ".rels")):
                    if member.file_size > MAX_BYTES:
                        raise ValueError(f"Office member exceeds size limit: {member.filename}")
                    yield member.filename, archive.read(member).decode("utf-8", "replace")
    elif b"\0" not in contents:
        yield "", contents.decode("utf-8", "replace")


def private_dir_hits(root, patterns):
    """Identifier hits in the private folders that are never exported (warn only)."""
    hits = []
    for folder in PRIVATE_DIRS:
        base = root / folder
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*")):
            if not path.is_file() or path.stat().st_size > MAX_BYTES:
                continue
            name = path.relative_to(root).as_posix()
            try:
                for member, source in sources(path, path.read_bytes()):
                    location = f"{name}!{member}" if member else name
                    for number, line in enumerate(source.splitlines(), 1):
                        if any(pattern.search(line) for pattern in patterns):
                            hits.append(f"{location}:{number}")
            except (OSError, BadZipFile, ValueError):
                continue
    return hits


def report(label, findings):
    print(f"{'FAIL' if findings else 'PASS'} {label}")
    for finding in findings:
        print(f"  {finding}")


def main():
    try:
        patterns = identifier_patterns()
        paths = export_paths(ROOT)
        untracked = git_paths(ROOT, "--others", "--exclude-standard")
        ignored_tracked = git_paths(ROOT, "--cached", "--ignored", "--exclude-standard")
    except (OSError, UnicodeError, re.error, subprocess.CalledProcessError) as error:
        print(f"FAIL Pre-publish setup: {error}")
        return 1

    identifiers, files, headers, placeholders = [], [], [], []
    for name in paths:
        path = ROOT / name
        if name in ignored_tracked or forbidden_path(name) or path.is_symlink() or not path.is_file():
            files.append(f"{name} (ignored or private path, or unsupported file type)")
            continue
        if path.stat().st_size > MAX_BYTES:
            files.append(f"{name} (over {MAX_BYTES:,} bytes)")
            continue
        contents = path.read_bytes()
        # REUSE-IgnoreStart
        if (path.suffix.lower() in {".py", ".js"} and not name.startswith("js/vendor/")
                and not any(b"SPDX-License-Identifier:" in line for line in contents.splitlines()[:5])):
            headers.append(name)
        # REUSE-IgnoreEnd

        try:
            for member, source in sources(path, contents):
                location = f"{name}!{member}" if member else name
                for number, line in enumerate(source.splitlines(), 1):
                    if any(pattern.search(line) for pattern in patterns):
                        identifiers.append(f"{location}:{number}")
                    for match in PLACEHOLDERS.finditer(html.unescape(line)):
                        placeholders.append(f"{location}:{number} {match[0]}")
        except (OSError, BadZipFile, ValueError) as error:
            files.append(f"{name} (could not inspect: {error})")

    report("Client and personal identifiers", identifiers)
    report("Private paths, archive types and file sizes", files)
    report("SPDX headers", headers)
    for item in placeholders:
        print(f"WARN Placeholder {item}")
    for item in private_dir_hits(ROOT, patterns):
        print(f"WARN Identifier in a private folder (not exported) {item}")
    for name in sorted(untracked):
        if name.startswith(("tests/", "macros/", "python/", "js/")):
            print(f"WARN Untracked source or test {name}")
    return int(bool(identifiers or files or headers))


if __name__ == "__main__":
    raise SystemExit(main())
