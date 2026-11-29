# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Check generated SAS and generation settings after the legacy prefix rename."""

import argparse
import copy
import hashlib
import json
import re
import sys
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory

from test_legacy_prefix import test_macro_library
from test_macro_names import _failures, check, equal

import tlf_generate_sas as G
import tlf_generation_profile as P

ROOT = Path(__file__).resolve().parents[1]
HASH_FIXTURE = ROOT / "tests/fixtures/expected/generated_sas_sha256.json"
LEGACY = re.compile(r"(?<![A-Za-z0-9_%&])_*jm_|%jm_", re.I)
DATASET = r"(?:bign|aval_(?:count|sum|alldata|allreport))\d+"
OUTPUTS = {"m_bign": ("bign", "suffix"), "m_aval_count": ("aval_count", "block"),
           "m_aval_sum": ("aval_sum", "block")}


def check_programs():
    paths = sorted((ROOT / "macros").glob("m_*.sas")) + [ROOT / "templates/m_tlf_pre.sas"]
    signatures = {}
    for path in paths:
        source = path.read_text(encoding="latin-1")
        declaration = re.search(rf"%macro\s+{path.stem}\s*(?:\((.*?)\)\s*)?;", source, re.I | re.S)
        check(declaration is not None, f"{path.name}: missing macro declaration")
        if declaration:
            signatures[path.stem] = set(re.findall(r"(?:^|,)\s*([a-z_]\w*)\s*=",
                                                    (declaration[1] or "").lower()))
        if path.stem in OUTPUTS:
            prefix, parameter = OUTPUTS[path.stem]
            check(f"{prefix}&{parameter}" in source.lower(), f"{path.name}: missing dataset output")

    document = json.loads((ROOT / "data/tlf_metadata.json").read_text(encoding="utf-8"))
    generated = 0
    missing_datasets = []
    hashes = {}
    for report in document["reports"]:
        result = G.generate_report(report, today=date(2026, 9, 26), protocol_number="DEMO-999-123")
        filename = result["file_name"]
        check(filename not in hashes, f"{filename}: duplicate output filename")
        hashes[filename] = hashlib.sha256(result["sas"].encode("utf-8")).hexdigest()
        for value in (result["sas"], *result["warnings"], *result["errors"]):
            check(LEGACY.search(value) is None, f"{filename}: legacy name")
        generated += result["generated"]
        sas = G.strip_sas_comments_and_literals(result["sas"]).lower()
        created = set(re.findall(rf"\b(?:data\s+|create\s+table\s+)({DATASET})\b", sas))
        for name in sorted(set(re.findall(r"%((?:m_)\w+)\s*\(", sas))):
            check(name in signatures, f"{filename}: unknown macro %{name}")
            for _, _, arguments in G._call_arguments(sas, name):
                keywords = {key for key, _, _ in arguments}
                unknown = keywords - signatures.get(name, set())
                check(not unknown, f"{filename}: %{name} has unknown arguments {sorted(unknown)}")
                values = {key: sas[start:end].strip() for key, start, end in arguments}
                for key in ("outdsn", "aval_output"):
                    match = re.match(rf"({DATASET})\b", values.get(key, ""))
                    if match:
                        created.add(match[1])
                if name in OUTPUTS:
                    prefix, parameter = OUTPUTS[name]
                    value = values.get(parameter, "")
                    if value.isdigit():
                        created.add(prefix + value)
        read = set(re.findall(rf"\b(?:set|merge|from|join|data\s*=|bign\s*=|aval_input\s*=|inds\s*=)"
                              rf"\s+({DATASET})\b", sas))
        # Keyword assignments can have the value directly after the equals sign.
        read.update(re.findall(rf"\b(?:data|bign|aval_input|inds)\s*=\s*({DATASET})\b", sas))
        for statement in re.findall(r"\b(?:set|merge)\s+([^;]+);", sas):
            names = re.sub(r"\([^()]*(?:\([^()]*\)[^()]*)*\)", " ", statement)
            read.update(re.findall(rf"\b({DATASET})\b", names))
        missing_datasets.extend(f"{filename}: {name}" for name in sorted(read - created))
    equal(generated, 108, "generated program count")
    return missing_datasets, hashes


def check_profile():
    check("jm_" not in json.dumps(P.DEFAULT_PROFILE).lower(), "default profile contains legacy names")
    override = {"summary": {"trans_vars": "JM_NC JM_MEANSTDC JM_MEDIANC JM_RANGEC JM_Q1C_Q3C",
                            "relabel": {"JM_N:N": "custom n", "JM_MEANSTD:Mean SD": "custom SD"}},
                "output": {"keep": "jm_block jm_aval_label jm_aval_namec trt:"}}
    with TemporaryDirectory() as directory:
        data_dir = Path(directory)
        (data_dir / "tlf_generation_profile.json").write_text(json.dumps(override), encoding="utf-8")
        profile = P.load_profile(data_dir)
    equal(profile["summary"]["trans_vars"], "NC MEANSTDC MEDIANC RANGEC Q1C_Q3C", "transpose variables")
    equal(profile["summary"]["relabel"], {"N:N": "custom n", "MEANSTD:Mean SD": "custom SD"}, "relabels")
    equal(profile["output"]["keep"], "block aval_label aval_namec trt:", "output variables")
    equal(P.validate_profile(profile), [], "validate loaded legacy override")
    legacy_profile = copy.deepcopy(P.DEFAULT_PROFILE)
    for section, values in override.items():
        legacy_profile[section].update(values)
    equal(P.validate_profile(legacy_profile), [], "validate a complete profile with legacy names")


def check_hashes(expected, hashes):
    if expected is None:
        return False
    expected_files = expected["files"]
    differences = []
    for name in sorted(expected_files.keys() | hashes.keys()):
        if name not in expected_files:
            differences.append(f"added {name}")
        elif name not in hashes:
            differences.append(f"removed {name}")
        elif expected_files[name] != hashes[name]:
            differences.append(f"changed {name}")
    if differences:
        remaining = len(differences) - 10
        suffix = f" (and {remaining} more)" if remaining > 0 else ""
        check(False, "generated SAS differs: " + ", ".join(differences[:10]) + suffix)
        return False
    digest = hash_fixture(hashes)["digest"]
    equal(digest, expected["digest"], "generated SAS digest")
    return digest == expected["digest"]


def hash_fixture(hashes):
    lines = "".join(f"{name}\t{hashes[name]}\n" for name in sorted(hashes))
    return {"digest": hashlib.sha256(lines.encode("utf-8")).hexdigest(), "files": hashes}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bless", action="store_true", help="rewrite the generated SAS hash fixture")
    args = parser.parse_args()
    expected = None
    if not args.bless:
        try:
            expected = json.loads(HASH_FIXTURE.read_text(encoding="utf-8"))
            if (not isinstance(expected, dict) or not isinstance(expected.get("files"), dict)
                    or not isinstance(expected.get("digest"), str)):
                raise ValueError("expected a digest and a file hash map")
        except (OSError, ValueError) as error:
            expected = None
            check(False, f"cannot load {HASH_FIXTURE.name}: {error}")
        print(f"{'PASS' if expected is not None else 'FAIL'} 1. Hash fixture present")
    start = len(_failures)
    missing, hashes = check_programs()
    if args.bless:
        expected = hash_fixture(hashes)
        HASH_FIXTURE.write_text(json.dumps(expected, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print("PASS 1. Hash fixture present")
    print(f"{'PASS' if len(_failures) == start else 'FAIL'} 2. Generated SAS and macro signatures")
    start = len(_failures)
    try:
        test_macro_library()
    except AssertionError as error:
        check(False, f"macro library: {error}")
    for dataset in missing:
        check(False, f"dataset has no producer: {dataset}")
    print(f"{'PASS' if len(_failures) == start else 'FAIL'} 3. Macro library and dataset outputs")
    start = len(_failures)
    check_profile()
    print(f"{'PASS' if len(_failures) == start else 'FAIL'} 4. Generation profile")
    if args.bless:
        print(f"BLESSED {HASH_FIXTURE.name}")
    same = check_hashes(expected, hashes)
    print(f"{'PASS' if same else 'FAIL'} 5. Byte-identical generated SAS")
    return bool(_failures)


if __name__ == "__main__":
    sys.exit(main())
