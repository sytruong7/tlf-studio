# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Fill the GitHub publishing placeholders in this copy of TLF Studio."""

import argparse
import re
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OWNER_TOKEN, EMAIL_TOKEN, USERNAME_TOKEN = (
    f"<{name}>" for name in ("owner", "CONDUCT-CONTACT-EMAIL", "github-username")
)
OWNER_FILES = (
    "README.md",
    "CONTRIBUTING.md",
    "CITATION.cff",
    ".github/ISSUE_TEMPLATE/config.yml",
    "schemas/cdisc/ars_ldm.json",
)
REMOTE_LINE = f"   git remote add origin https://github.com/{OWNER_TOKEN}/tlf-studio.git"
CODEOWNERS_COMMENTS = (
    f"# Default reviewers for every change. Replace {USERNAME_TOKEN} with the",
    "# maintainer's GitHub handle before enabling \"Require review from Code Owners\".",
)


def update_codeowners(contents, username):
    lines = []
    for line in contents.splitlines(keepends=True):
        body = line.rstrip("\r\n")
        if body in CODEOWNERS_COMMENTS:
            continue
        if body == f"# *       @{USERNAME_TOKEN}":
            line = f"*       @{username}" + line[len(body):]
        lines.append(line)
    return "".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--owner", required=True)
    parser.add_argument("--email", required=True)
    parser.add_argument("--username", required=True)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    for option in ("owner", "username"):
        if not re.fullmatch(r"[A-Za-z0-9-]{1,39}", getattr(args, option)):
            parser.error(f"--{option} must be 1–39 letters, digits or hyphens")
    if "@" not in args.email or "\r" in args.email or "\n" in args.email:
        parser.error("--email must be a single line containing @")

    replacements = {name: (OWNER_TOKEN, args.owner) for name in OWNER_FILES}
    replacements.update({
        "index.html": (OWNER_TOKEN, args.owner),
        "CODE_OF_CONDUCT.md": (EMAIL_TOKEN, args.email),
        "docs/github-setup.md": (REMOTE_LINE, REMOTE_LINE.replace(OWNER_TOKEN, args.owner)),
    })
    changed = []
    for name in (*replacements, ".github/CODEOWNERS"):
        path = ROOT / name
        contents = path.read_bytes().decode("utf-8")
        if name == ".github/CODEOWNERS":
            updated = update_codeowners(contents, args.username)
        else:
            updated = contents.replace(*replacements[name])
            if name == "index.html":
                updated = updated.replace(escape(OWNER_TOKEN), args.owner)
        if updated != contents:
            changed.append((path, updated))
    for path, contents in changed:
        if not args.dry_run:
            path.write_bytes(contents.encode("utf-8"))
        print(f"{'Would update' if args.dry_run else 'Updated'} {path.relative_to(ROOT).as_posix()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
