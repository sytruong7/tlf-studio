# SPDX-License-Identifier: Apache-2.0
"""Repair lost characters in TLF_Spec_Template.xlsx without changing formatting."""
from __future__ import annotations

import json
import re
import shutil
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'python'))
import tlf_paths as P  # noqa: E402
import tlf_text as T  # noqa: E402

TEXT_NODE = re.compile(r'(<t(?:\s[^>]*)?>)(.*?)(</t>)', re.S)
FFFD_REFS = ('&#65533;', '&#xFFFD;', '&#xfffd;')


def _strings(node):
    if isinstance(node, str):
        yield node
    elif isinstance(node, dict):
        for value in node.values():
            yield from _strings(value)
    elif isinstance(node, list):
        for item in node:
            yield from _strings(item)


def repaired_pairs() -> dict[str, str]:
    document = json.loads((ROOT / 'data/tlf_metadata.json').read_text(encoding='utf-8'))
    pairs = {}
    for report in document.get('reports', []):
        name = report.get('tab_program_name') or ''
        path = P.template_dir() / name
        source = T.read_sas_source(path) if path.is_file() else ''
        for value in _strings(report):
            if not any(ord(ch) > 127 for ch in value):
                continue
            damaged = ''.join(T.LOST if ord(ch) > 127 else ch for ch in value)
            if source and T.repair_from_source(damaged, source) == value:
                pairs[damaged] = value
    return pairs


def repair_cell(value: str, pairs: dict[str, str]) -> str:
    if T.LOST not in value:
        return value
    value = '|'.join(T.repair_leading_indent(seg) for seg in value.split('|'))
    for old, new in sorted(pairs.items(), key=lambda pair: -len(pair[0])):
        value = value.replace(old, new)
    return value


def main() -> int:
    target = Path(sys.argv[1]) if len(sys.argv) > 1 else P.template_dir() / 'TLF_Spec_Template.xlsx'
    pairs = repaired_pairs()
    backup = target.with_suffix('.bak.xlsx')
    shutil.copy2(target, backup)
    temporary = target.with_suffix('.tmp.xlsx')
    changed = left = 0
    with zipfile.ZipFile(backup) as src, zipfile.ZipFile(temporary, 'w') as dst:
        for item in src.infolist():
            data = src.read(item.filename)
            if item.filename == 'xl/sharedStrings.xml' or item.filename.startswith('xl/worksheets/sheet'):
                xml = data.decode('utf-8')
                for ref in FFFD_REFS:
                    xml = xml.replace(ref, T.LOST)

                def fix(match):
                    nonlocal changed
                    updated = repair_cell(match.group(2), pairs)
                    changed += updated != match.group(2)
                    return match.group(1) + updated + match.group(3)

                xml = TEXT_NODE.sub(fix, xml)
                left += xml.count(T.LOST)
                data = xml.encode('utf-8')
            dst.writestr(item, data)
    temporary.replace(target)
    print(f'Repaired {changed} cell(s); {left} U+FFFD left. Backup: {backup.name}')
    return 0 if left == 0 else 1


if __name__ == '__main__':
    raise SystemExit(main())
