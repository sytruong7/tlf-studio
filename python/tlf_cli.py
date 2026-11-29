# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- command line entry point.

Usually reached through ../tlf_studio.py, which is the same commands with a
shorter path and `serve --open` as the default:

    python tlf_studio.py                       # start the editor (serve --open)
    python tlf_studio.py import                # workbook -> TLF Studio file
    python tlf_studio.py validate              # check every report
    python tlf_studio.py validate --report "Table 9.1.1.1"
    python tlf_studio.py generate --all        # write generated/*.sas
    python tlf_studio.py generate --report t-teae-soc-saf
    python tlf_studio.py generate --report t-pop --stdout
    python tlf_studio.py list                  # report inventory

Exit codes: 0 success, 1 validation errors found, 2 usage or I/O failure.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S  # noqa: E402
import tlf_validate as V  # noqa: E402
import tlf_generate_sas as G  # noqa: E402
import tlf_analysis_spec as A  # noqa: E402
import tlf_generate_r as R  # noqa: E402
import tlf_generation_manifest as M  # noqa: E402
import tlf_import_excel as I  # noqa: E402
import tlf_log as LOG  # noqa: E402
import tlf_paths as P  # noqa: E402

ROOT = P.work_dir()
DEFAULT_DATA = ROOT / "data"
DEFAULT_OUT = ROOT / "generated"

# Terminal colour, only when stdout is a TTY.
_TTY = bool(sys.stdout and sys.stdout.isatty())


def _c(text: str, code: str) -> str:
    return f"\033[{code}m{text}\033[0m" if _TTY else text


def red(t):
    return _c(t, "31")


def amber(t):
    return _c(t, "33")


def green(t):
    return _c(t, "32")


def dim(t):
    return _c(t, "2")


def load_metadata(data_dir: Path) -> dict:
    path = data_dir / "tlf_metadata.json"
    if not path.exists():
        raise SystemExit(
            f"error: {path} not found. Run `python tlf_studio.py import` "
            f"first.")
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except ValueError as exc:
        raise SystemExit(f"error: TLF Studio could not read {path}: {exc}")


def resolve_protocol_number(document: dict, data_dir: Path) -> str:
    protocol_file = data_dir.parent / "protocol.txt"
    value = ""
    if protocol_file.exists():
        try:
            value = protocol_file.read_text(encoding="utf-8").strip()
        except OSError:
            value = ""
    if not value:
        value = S.as_text(document.get("project_id", "")).strip()
    return M.normalize_protocol_number(value)


def select_reports(document: dict, selector: str | None) -> list:
    if not selector:
        return document.get("reports") or []
    report = G.find_report(document, selector)
    if report is None:
        available = ", ".join(
            S.as_text(r.get("tab_program_name")) or S.as_text(r.get("tab_number"))
            for r in (document.get("reports") or [])[:8])
        raise SystemExit(
            f"error: no report matches {selector!r}. Try one of: {available} ...")
    return [report]


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

def cmd_import(args) -> int:
    return I.main([
        "--workbook", str(args.workbook),
        "--data-dir", str(args.data_dir),
    ] + ([] if args.log else ["--no-log"]))


def cmd_list(args) -> int:
    document = load_metadata(args.data_dir)
    reports = document.get("reports") or []
    numbers = [S.as_text(r.get("tab_number")) for r in reports]
    programs = [r.get("tab_program_name", "") for r in reports]
    print(f"{len(reports)} reports in {args.data_dir / 'tlf_metadata.json'}\n")
    header = f"{'TLF number':<20} {'Program':<26} {'Shell':<18} {'Rows':>5}  Status"
    print(header)
    print("-" * len(header))
    for report in reports:
        issues = V.validate_report(report, numbers, programs)
        summary = V.summarize(issues)
        status = {"ok": green("ok"), "warning": amber(f"{summary['warnings']} warn"),
                  "error": red(f"{summary['errors']} err")}[summary["status"]]
        if S.study_status(report)[0] == "not_applicable":
            status = dim("n/a")
        print(f"{S.as_text(report.get('tab_number')):<20} "
              f"{S.as_text(report.get('tab_program_name')):<26} "
              f"{S.as_text(report.get('tab_shell_template')) or '-':<18} "
              f"{len(report.get('rows') or []):>5}  {status}")
    return 0


def cmd_validate(args) -> int:
    document = load_metadata(args.data_dir)
    all_numbers = [S.as_text(r.get("tab_number"))
                   for r in document.get("reports") or []]
    reports = select_reports(document, args.report)

    total_errors = total_warnings = 0
    for report in reports:
        issues = V.validate_report(report, all_numbers, [r.get("tab_program_name", "") for r in document.get("reports") or []])
        summary = V.summarize(issues)
        not_applicable = S.study_status(report)[0] == "not_applicable"
        total_errors += 0 if not_applicable else summary["errors"]
        total_warnings += summary["warnings"]
        if not issues and not args.verbose and not not_applicable:
            continue
        title = (S.as_text(report.get("tab_number")) or "(no number)")
        program = S.as_text(report.get("tab_program_name"))
        print(f"\n{title}  {dim(program)}" + ("  n/a" if not_applicable else ""))
        if not issues:
            print(f"  {green('ok')}")
        for issue in issues:
            mark = red("error") if issue.severity == V.ERROR else amber("warn ")
            where = f" row {issue.row_order}" if issue.row_order is not None else ""
            field = f" [{issue.field}]" if issue.field else ""
            print(f"  {mark}{where}{field} {issue.message}")
            if args.verbose:
                print(f"        {dim(issue.rule)}")

    print(f"\n{len(reports)} report(s): "
          f"{red(str(total_errors) + ' error(s)') if total_errors else '0 errors'}, "
          f"{amber(str(total_warnings) + ' warning(s)') if total_warnings else '0 warnings'}")
    if args.json:
        payload = {
            key: [i.to_dict() for i in issues]
            for key, issues in V.validate_document(document).items()
        }
        print(json.dumps(payload, indent=2))
    return 1 if total_errors else 0


def cmd_generate(args) -> int:
    document = load_metadata(args.data_dir)
    V.require_unique_program_names(document)
    for name in A.repair_document_custom_blocks(document, P.template_dir()):
        print(f"NOTE: repaired split custom blocks for {name} in memory; "
              f"run refresh-spec --custom-blocks --report {name} to persist the repair.",
              file=sys.stderr)
    if not args.report and not args.all:
        raise SystemExit("error: pass --report <selector> or --all")
    reports = select_reports(document, args.report)
    protocol = resolve_protocol_number(document, args.data_dir)

    if args.stdout:
        for report in reports:
            result = G.generate_report(
                report, include_timestamp=args.timestamp,
                protocol_number=protocol)
            sys.stdout.write(result["sas"])
        return 0

    args.out_dir.mkdir(parents=True, exist_ok=True)
    failures = 0
    warnings = 0
    generated = 0
    skipped = 0
    written_names = set()
    scope = f"report {args.report}" if args.report else "all reports"
    with LOG.task("generate", f"generate {scope}",
                  reports=len(reports), protocol=protocol, source="cli") as task:
        for report in reports:
            result = G.generate_report(
                report, include_timestamp=args.timestamp,
                protocol_number=protocol)
            if result["skipped"]:
                skipped += 1
                M.remove(args.out_dir, result["file_name"])
                (args.out_dir / result["file_name"]).unlink(missing_ok=True)
                print(f"skipped (not applicable)  {result['file_name']}  {result['tab_number']}")
                print(f"    {S.study_status(report)[1] or '(no reason given)'}")
                continue
            target = args.out_dir / result["file_name"]
            with target.open("w", encoding="utf-8", newline="") as handle:
                handle.write(result["sas"])
            written_names.add(result["file_name"])
            M.update(args.out_dir, report, result["file_name"], result["sas"],
                     protocol, generated=result["generated"])
            if result["generated"]:
                generated += 1
                note = green("generated")
                if result["warnings"]:
                    warnings += 1
                else:
                    task.detail(f"{result['file_name']} generated")
            else:
                note = red("stub (metadata errors)")
                failures += 1
                task.problem(f"{result['file_name']} not generated "
                             f"({len(result['errors'])} errors)")
                for message in result["errors"][:LOG.MAX_ITEM_PROBLEMS]:
                    task.problem(f"  {message}")
            print(f"{note}  {os.path.relpath(target, ROOT)}"
                  f"  {dim(result['tab_number'])}")
            for message in result["errors"]:
                print(f"    {red('error')} {message}")
            if args.verbose:
                for message in result["warnings"]:
                    print(f"    {amber('warn ')} {message}")
        if args.all and not failures:
            for path in sorted(args.out_dir.glob("*.sas")):
                if path.name not in written_names:
                    path.unlink()
                    print(f"{dim('removed orphan')}  {os.path.relpath(path, ROOT)}")
        task.count(generated=generated, skipped=skipped, failed=failures, warnings=warnings)
    print(f"{generated} generated, {skipped} skipped, {failures} failed")
    if failures and not args.verbose:
        print(dim("\nRun with --verbose to see warnings as well as errors."))
    return 1 if failures else 0


def cmd_generate_r(args) -> int:
    document = load_metadata(args.data_dir)
    if not args.report and not args.all:
        raise SystemExit("error: pass --report <selector> or --all")
    reports = select_reports(document, args.report)

    if args.stdout:
        for report in reports:
            result = R.generate_report(report)
            sys.stdout.write(result["r"])
        return 0

    args.out_dir.mkdir(parents=True, exist_ok=True)
    failures = 0
    for report in reports:
        result = R.generate_report(report)
        target = args.out_dir / result["file_name"]
        with target.open("w", encoding="utf-8", newline="") as handle:
            handle.write(result["r"])
        if result["generated"]:
            note = green("generated")
        else:
            note = red("stub (analysis spec incomplete)")
            failures += 1
        print(f"{note}  {os.path.relpath(target, ROOT)}"
              f"  {dim(result['tab_number'])}")
        for message in result["errors"]:
            print(f"    {red('error')} {message}")
        if args.verbose:
            for message in result["warnings"]:
                print(f"    {amber('review')} {message}")
    return 1 if failures else 0


def cmd_serve(args) -> int:
    """Run the local editing server -- the primary way to use TLF Studio."""
    import tlf_server
    return tlf_server.serve(args.host, args.port, args.open, args.allow_remote)


def cmd_logs(args) -> int:
    folder = P.work_dir() / "logs"
    if not args.clear:
        print(folder)
        return 0
    cleared = 0
    for path in sorted(folder.glob("tlf_studio_server.log*")):
        try:
            if path.name == "tlf_studio_server.log":
                path.write_text("", encoding="utf-8")
            else:
                path.unlink()
            cleared += 1
        except OSError as exc:
            print(f"Could not clear {path.name}: {exc}")
    print(f"Cleared {cleared} log file(s) in {folder}")
    return 0


def cmd_normalize(args) -> int:
    """Print the normalised view of a report -- what the generator sees."""
    document = load_metadata(args.data_dir)
    reports = select_reports(document, args.report)
    payload = [V.normalize_report(r) for r in reports]
    print(json.dumps(payload if len(payload) > 1 else payload[0],
                     indent=2, ensure_ascii=False))
    return 0


def cmd_analysis_spec(args) -> int:
    document = load_metadata(args.data_dir)
    reports = select_reports(document, args.report)
    payload = [A.normalize_report(r)["analysis_spec"] for r in reports]
    print(json.dumps(payload if len(payload) > 1 else payload[0],
                     indent=2, ensure_ascii=False))
    return 0


def _save_migration(document: dict, data_dir: Path, action: str,
                    report_names: list[str]) -> None:
    if data_dir.resolve() != DEFAULT_DATA.resolve():
        raise ValueError("Migrations currently require the active data/ folder.")
    import tlf_server
    payload, status = tlf_server.api_save({}, {
        "metadata": document,
        "description": action,
        "force": True,
        "versionStorage": "files",
    })
    if not payload.get("ok"):
        raise ValueError(payload.get("error") or f"Save failed ({status})")
    change_log_path = data_dir / "tlf_change_log.json"
    change_log = json.loads(change_log_path.read_text(encoding="utf-8"))
    change_log.setdefault("entries", []).insert(0, {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "actor": "tlf_cli", "action": action,
        "detail": "; ".join(report_names),
    })
    with change_log_path.open("w", encoding="utf-8", newline="") as handle:
        json.dump(change_log, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def cmd_set_study_status(args) -> int:
    document = load_metadata(args.data_dir)
    dictionary = G._load_data_dictionary()
    missing_by_name = {}
    if args.missing_library_datasets:
        if dictionary.get("library_members_status") != "complete":
            raise ValueError("--missing-library-datasets requires a complete library member inventory.")
        members = {S.as_text(d).strip().upper() for d in dictionary.get("library_members", [])}
        reports = []
        for report in document.get("reports") or []:
            datasets = report.get("tab_datasets") or []
            if isinstance(datasets, str):
                datasets = datasets.split("|")
            missing = sorted({S.as_text(d).strip().upper() for d in datasets} - members)
            if missing:
                reports.append(report)
                missing_by_name[report["tab_program_name"]] = missing
        fixture = P.resource_path("tests", "fixtures", "expected", "template_unavailable_programs.json")
        try:
            expected = json.loads(fixture.read_text(encoding="utf-8"))
        except FileNotFoundError as exc:
            raise ValueError(
                "--missing-library-datasets needs tests/fixtures/expected/"
                "template_unavailable_programs.json from a source checkout."
            ) from exc
        selected = sorted(G.file_name(r["tab_program_name"]) for r in reports)
        if selected != expected:
            raise ValueError(f"Missing-library selection differs from the reviewed 28: added={sorted(set(selected)-set(expected))}, missing={sorted(set(expected)-set(selected))}")
    else:
        reports = []
        for selector in args.report:
            for report in select_reports(document, selector):
                if report not in reports:
                    reports.append(report)
    changes = []
    for report in reports:
        reason = args.reason.strip()
        name = report["tab_program_name"]
        if name in missing_by_name:
            provenance = dictionary.get("library_members_provenance") or "complete member inventory"
            reason = f"Study ADaM library ({provenance}) has no {', '.join(missing_by_name[name])}; {reason}"
        print(f"{name}: {args.status}: {reason}")
        if (report.get("tab_study_status"), report.get("tab_study_status_reason")) != (args.status, reason):
            report["tab_study_status"] = args.status
            report["tab_study_status_reason"] = reason
            changes.append(name)
    print(f"Selected {len(reports)} report(s); changed {len(changes)}.")
    if changes and not args.dry_run:
        _save_migration(document, args.data_dir, "set-study-status", changes)
    return 0


def cmd_refresh_custom_blocks(args) -> int:
    document = load_metadata(args.data_dir)
    if args.report:
        reports = []
        selectors = args.report if isinstance(args.report, list) else [args.report]
        for selector in selectors:
            for report in select_reports(document, selector):
                if report not in reports:
                    reports.append(report)
    else:
        reports = document.get('reports') or []
    changes = []
    for report in reports:
        if A.repair_split_custom_blocks(report, P.template_dir()):
            changes.append(report.get('tab_program_name', ''))
    for name in changes:
        print(f'{name}: preserve complete custom blocks and remove conditional standalone derivations')
    if not changes:
        print('No changes.')
    if changes and not args.dry_run:
        _save_migration(document, args.data_dir, 'refresh-spec-custom-blocks', changes)
    return 0


def cmd_normalize_byvars(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        subgroup = S.as_text(report.get('tab_subgrp_var')).strip().lower()
        changed = False
        for record, key in [(report, 'tab_by_var')] + [(row, 'row_byvar') for row in report.get('rows') or []]:
            original = S.as_text(record.get(key))
            if not original:
                continue
            seen, variables = set(), []
            for variable in original.split():
                lower = variable.lower()
                if lower != subgroup and lower not in seen:
                    seen.add(lower)
                    variables.append(variable)
            normalized = ' '.join(variables)
            if normalized != original:
                record[key] = normalized
                changed = True
        if changed:
            changes.append(report['tab_program_name'])
    for name in changes:
        print(f'{name}: normalize row and report BY variables; subgroup comes from Tab_Subgrp_Var')
    if not changes:
        print('No changes.')
    if changes and not args.dry_run:
        _save_migration(document, args.data_dir, 'normalize-byvars', changes)
    return 0


def cmd_refresh_spec(args) -> int:
    """Harvest record expansions as an explicit, reviewable migration."""
    if args.custom_blocks:
        return cmd_refresh_custom_blocks(args)
    if not (args.record_expansions or args.target_logic):
        raise ValueError("Select --record-expansions or --target-logic.")
    document = load_metadata(args.data_dir)
    reports = []
    for selector in args.report or [None]:
        for report in select_reports(document, selector):
            if report not in reports:
                reports.append(report)
    changes = []
    for report in reports:
        harvest = (A.template_target_logic if args.target_logic
                   else A.template_record_expansions)
        expansions = harvest(
            report.get("tab_program_name", ""), P.template_dir(),
            set(report.get("tab_datasets") or []))
        if not expansions:
            continue
        spec = report.get("analysis_spec")
        if not isinstance(spec, dict):
            raise ValueError(f"{report.get('tab_program_name')}: analysis_spec missing")
        existing = spec.get("preprocessing") or []
        new_items = [item for item in expansions if item not in existing]
        if not new_items:
            continue
        removed = []
        kept = []
        for derivation in spec.get("derived_variables") or []:
            provenance = derivation.get("provenance") or {}
            line = provenance.get("source_line")
            covered = any(
                provenance.get("source_program") == item["provenance"]["source_program"]
                and isinstance(line, int)
                and item["provenance"]["source_lines"][0] <= line <=
                    item["provenance"]["source_lines"][1]
                for item in new_items)
            (removed if covered else kept).append(derivation)
        spec["derived_variables"] = kept
        spec["preprocessing"] = existing + new_items
        changes.append((report.get("tab_program_name", ""), len(new_items),
                        [item.get("variable") for item in removed]))
    for name, count, removed in changes:
        print(f"{name}: add {count} TARGET step(s); remove derivations "
              f"{', '.join(removed) or '(none)'}")
    if not changes:
        print("No changes.")
        return 0
    if args.dry_run:
        return 0
    _save_migration(document, args.data_dir, "refresh-spec",
                    [name for name, _, _ in changes])
    return 0


def cmd_toc(args) -> int:
    """Build a whole-study TOC or refresh the titles/footnotes of a master."""
    import tlf_toc as TOC
    document = load_metadata(args.data_dir)
    if args.refresh and args.report:
        raise ValueError("--report cannot be combined with --refresh; refresh preserves every master row.")
    try:
        if args.refresh:
            result = TOC.refresh_toc(Path(args.refresh), document, Path(args.out))
            print(f"Refreshed {result['changedRows']} row(s); wrote {result['path']}")
        else:
            built = TOC.generate({**document, "reports": select_reports(document, args.report)})
            Path(args.out).write_bytes(built["content"])
            print(f"Wrote {args.out} with {built['count']} TLF(s)")
        findings = TOC.audit_toc(Path(args.out), document)
    except TOC.TocError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    for finding in findings:
        if finding["rule"] != "toc_row_missing":
            print(f"{finding['rule']}: {finding['program']} (row {finding['row']}): {finding['detail']}")
    return int(any(f["rule"] != "toc_row_missing" for f in findings))


def cmd_toc_check(args) -> int:
    """Audit the TOC workbook that SAS uses against TLF Studio's metadata."""
    import tlf_toc as TOC
    try:
        findings = TOC.audit_toc(Path(args.path), load_metadata(args.data_dir))
    except TOC.TocError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    for finding in findings:
        where = f"row {finding['row']}" if finding["row"] else "-"
        print(f"{finding['rule']}: {finding['program']} ({where}): {finding['detail']}")
    problems = [f for f in findings if f["rule"] != "toc_row_missing"]
    print(f"{len(problems)} problem(s), {len(findings) - len(problems)} report(s) not in this TOC.")
    return int(bool(problems))


def cmd_migrate_dedupe_titles(args) -> int:
    """Remove repeated title and footnote lines, keeping the first of each."""
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        name = report.get("tab_program_name", "")
        changed = False
        for key, text_key in (("titles", "title_text"), ("footnotes", "footnote_text")):
            items = sorted(report.get(key) or [],
                           key=lambda x: S.as_int(x.get("order")) or 10**6)
            seen, kept = set(), []
            for item in items:
                line = S.line_key(item.get(text_key))
                if line and line in seen:
                    print(f"{name}: drop {key[:-1]} {item.get('order')}: "
                          f"{item.get(text_key)!r}")
                    continue
                seen.add(line)
                kept.append(item)
            if len(kept) != len(items):
                for index, item in enumerate(kept, start=1):
                    item["order"] = index
                report[key] = kept
                changed = True
        if changed:
            changes.append(name)
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-dedupe-titles", changes)
    return 0


def retarget_variables(report: dict, mapping: dict[str, str]) -> list[str]:
    """Rename source variables everywhere a report refers to them.

    ``mapping`` is old name -> new name (whole words, any case). Returns the
    fields that changed. Used to move a report that was specified against
    demo data (TRT01AN/TRT01A) onto the study's own variables.
    """
    pattern = re.compile(
        r"(?<![A-Za-z0-9_])(" + "|".join(
            re.escape(name) for name in sorted(mapping, key=len, reverse=True))
        + r")(?![A-Za-z0-9_])", re.I)
    lookup = {old.upper(): new for old, new in mapping.items()}

    def swap(text):
        if not isinstance(text, str) or not text:
            return text
        return pattern.sub(lambda m: lookup[m.group(1).upper()], text)

    changed = []
    for field in ("tab_trtn", "tab_trt", "tab_by_var", "tab_sort_trt",
                  "tab_club_trt_values"):
        new = swap(report.get(field))
        if new != report.get(field):
            report[field] = new
            changed.append(field)
    pops = report.get("tab_pop")
    if isinstance(pops, list):
        new = [swap(pop) for pop in pops]
        if new != pops:
            report["tab_pop"] = new
            changed.append("tab_pop")
    for row in report.get("rows") or []:
        for field in ("row_where", "row_bign_where", "row_byvar", "row_var"):
            new = swap(row.get(field))
            if new != row.get(field):
                row[field] = new
                changed.append(f"rows[{row.get('order')}].{field}")
    return changed


def cmd_migrate_variables(args) -> int:
    """Rename source variables in report metadata (for example TRT01AN -> BLMEDGRN)."""
    mapping = {}
    for pair in args.rename:
        old, sep, new = pair.partition("=")
        if not sep or not old.strip() or not new.strip():
            raise ValueError(f"--rename expects OLD=NEW, got {pair!r}")
        mapping[old.strip()] = new.strip()
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        fields = retarget_variables(report, mapping)
        if not fields:
            continue
        name = report.get("tab_program_name", "")
        # The stored analysis_spec repeats the filters and the treatment
        # source variables, so rebuild it from the corrected fields.
        report["analysis_spec"] = A.build_analysis_spec(
            V.normalize_report(report), P.template_dir(), harvest_templates=True)
        changes.append(name)
        print(f"{name}: {', '.join(fields)}")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-variables", changes)
    return 0


def cmd_migrate_descriptions(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        if not report.get("rows") or S.as_text(report.get("tab_description")).strip():
            continue
        description = G.read_template_header(
            report.get("tab_program_name", "")).get("description", "")
        if not description:
            continue
        report["tab_description"] = description
        changes.append(report.get("tab_program_name", ""))
        print(f"{changes[-1]}: Tab_Description = {description}")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-descriptions", changes)
    return 0


def cmd_migrate_baseline(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        if G.SasGenerator(report).generator_kind != "desc_param_visit":
            continue
        if S.as_text(report.get("tab_baseline_visitn")).strip():
            continue
        report["tab_baseline_visitn"] = "99"
        changes.append(report.get("tab_program_name", ""))
        print(f"{changes[-1]}: Tab_Baseline_VisitN = 99")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-baseline", changes)
    return 0


def cmd_migrate_lost_characters(args) -> int:
    """Restore characters lost by an earlier lossy workbook import."""
    import tlf_text as T
    document = load_metadata(args.data_dir)
    changes = []
    unresolved = []
    for report in select_reports(document, args.report):
        name = report.get("tab_program_name", "")
        path = P.template_dir() / G.file_name(name or "")
        source = T.read_sas_source(path) if path.is_file() else ""
        fixed = T.repair_report_text(report, source)
        for field, old, new in fixed:
            print(f"{name}: {field}: {old!r} -> {new!r}")
        if fixed:
            changes.append(name)
        unresolved.extend(f"{name}: {field}"
                          for field in T.lost_character_paths(report))
    for line in unresolved:
        print(f"UNRESOLVED {line} (correct it in TLF Studio)")
    if not changes:
        print("No changes.")
        return 1 if unresolved else 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-lost-characters", changes)
    return 1 if unresolved else 0


def cmd_migrate_shell_templates(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        if S.as_text(report.get("tab_shell_template")).strip():
            continue
        template, reason = V.inferred_template(V.normalize_report(report))
        if not template:
            continue
        report["tab_shell_template"] = template
        name = report.get("tab_program_name", "")
        changes.append(name)
        print(f"{name}: Tab_Shell_Template = {template} ({reason})")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-shell-templates", changes)
    return 0


def cmd_migrate_value_labels(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        if not report.get("rows"):
            continue
        generator = G.SasGenerator(report)
        changed_rows = []
        for row in report["rows"]:
            if S.as_text(row.get("row_value_label")).strip():
                continue
            normalized = next((item for item in generator.count_rows
                               if item["order"] == row.get("order")), None)
            if normalized and generator._value_label(normalized)[0] == "VALUE":
                row["row_value_label"] = "VALUE"
                changed_rows.append(str(row.get("order")))
        if changed_rows:
            name = report.get("tab_program_name", "")
            changes.append(name)
            print(f"{name}: Row_Value_Label=VALUE on rows {', '.join(changed_rows)}")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-value-labels", changes)
    return 0


def cmd_migrate_column_labels(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        generator = G.SasGenerator(report)
        if not generator.desc_columns:
            continue
        labels = []
        for row in report.get("rows") or []:
            if S.as_text(row.get("row_col_label")).strip():
                continue
            normalized = next((item for item in generator.summ_rows
                               if item["order"] == row.get("order")), None)
            if normalized:
                label = generator._desc_column_label(normalized, len(labels) + 1)
                row["row_col_label"] = label
                labels.append(label)
        if labels:
            name = report.get("tab_program_name", "")
            changes.append(name)
            print(f"{name}: Row_Col_Label = {', '.join(labels)}")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-column-labels", changes)
    return 0


def cmd_migrate_desc_layout(args) -> int:
    document = load_metadata(args.data_dir)
    changes = []
    for report in select_reports(document, args.report):
        if G.SasGenerator(report).generator_kind != "desc_param_visit":
            continue
        fields = []
        if not S.as_text(report.get("tab_page_by_var")).strip():
            report["tab_page_by_var"] = "paramn paramcd param"
            fields.append("Tab_Page_By_Var=paramn paramcd param")
        if not S.as_text(report.get("tab_by_label")).strip():
            report["tab_by_label"] = "Parameter"
            fields.append("Tab_By_Label=Parameter")
        if fields:
            name = report.get("tab_program_name", "")
            changes.append(name)
            print(f"{name}: {', '.join(fields)}")
    if not changes:
        print("No changes.")
        return 0
    if not args.dry_run:
        _save_migration(document, args.data_dir, "migrate-desc-layout", changes)
    return 0


# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(
        # Named after whatever was actually run, so usage and error messages
        # quote a command the reader can retype. Reached either as
        # `python tlf_studio.py` from the folder root or as
        # `python python/tlf_cli.py`.
        prog=Path(sys.argv[0]).name or "tlf_cli.py",
        description="TLF Studio metadata tools.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__)
    ap.add_argument("--data-dir", type=Path, default=DEFAULT_DATA,
                    help="Directory holding the TLF Studio file "
                         "(default: data/).")
    sub = ap.add_subparsers(dest="command", required=True)

    p = sub.add_parser(
        "import", help="Import the Excel workbook into the TLF Studio file.")
    p.add_argument("--workbook", type=Path,
                   default=P.template_file(S.SOURCE_WORKBOOK))
    p.add_argument("--no-log", dest="log", action="store_false", default=True)
    p.set_defaults(func=cmd_import)

    p = sub.add_parser("list", help="List reports and their validation state.")
    p.set_defaults(func=cmd_list)

    p = sub.add_parser("validate", help="Validate metadata.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--json", action="store_true",
                   help="Also emit the findings as machine-readable JSON.")
    p.add_argument("-v", "--verbose", action="store_true")
    p.set_defaults(func=cmd_validate)

    p = sub.add_parser("generate", help="Generate SAS programs.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--all", action="store_true", help="Generate every report.")
    p.add_argument("--out-dir", type=Path, default=DEFAULT_OUT)
    p.add_argument("--stdout", action="store_true",
                   help="Write to stdout instead of a file.")
    p.add_argument("--timestamp", action="store_true",
                   help="Include a generation timestamp (breaks byte-for-byte "
                        "reproducibility).")
    p.add_argument("-v", "--verbose", action="store_true")
    p.set_defaults(func=cmd_generate)

    p = sub.add_parser("generate-r",
                       help="Generate R programs from analysis_spec schema 2.0.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--all", action="store_true", help="Generate every report.")
    p.add_argument("--out-dir", type=Path, default=DEFAULT_OUT)
    p.add_argument("--stdout", action="store_true",
                   help="Write to stdout instead of a file.")
    p.add_argument("-v", "--verbose", action="store_true")
    p.set_defaults(func=cmd_generate_r)

    p = sub.add_parser(
        "serve",
        help="Serve the editor and save changes to disk with Git versioning.")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8770)
    p.add_argument("--open", action="store_true",
                   help="Open the editor in a browser once the server is up.")
    p.add_argument("--allow-remote", action="store_true",
                   help="Allow non-loopback hosts on a trusted network.")
    p.set_defaults(func=cmd_serve)

    p = sub.add_parser("logs", help="Show the log folder, or clear the logs.")
    p.add_argument("--clear", action="store_true",
                   help="Delete TLF Studio's log files.")
    p.set_defaults(func=cmd_logs)

    p = sub.add_parser("normalize",
                       help="Print the normalised metadata the generator uses.")
    p.add_argument("--report", help="TLF number or program name.")
    p.set_defaults(func=cmd_normalize)

    p = sub.add_parser("analysis-spec",
                       help="Print schema 2.0 analysis_spec metadata.")
    p.add_argument("--report", help="TLF number or program name.")
    p.set_defaults(func=cmd_analysis_spec)

    p = sub.add_parser("refresh-spec", help="Refresh harvested analysis metadata.")
    p.add_argument("--record-expansions", action="store_true")
    p.add_argument("--target-logic", action="store_true",
                   help="Also harvest conditional TARGET derivations.")
    p.add_argument("--custom-blocks", action="store_true", help="Preserve complete conditional preprocessing blocks.")
    p.add_argument("--all", action="store_true", help="Preview or refresh all reports.")
    p.add_argument("--report", action="append", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_refresh_spec)

    p = sub.add_parser("toc", help="Build a TOC for all reports, or refresh a master TOC.")
    p.add_argument("--out", required=True, help="Workbook to write.")
    p.add_argument("--report", help="Only this TLF number or program name.")
    p.add_argument("--refresh", metavar="EXISTING_TOC", help="Refresh an existing master's titles and footnotes.")
    p.set_defaults(func=cmd_toc)

    p = sub.add_parser("toc-check", help="Audit a TOC for repeated or stale titles and footnotes.")
    p.add_argument("path", help="The TOC workbook used by SAS.")
    p.set_defaults(func=cmd_toc_check)

    p = sub.add_parser("migrate-dedupe-titles",
                       help="Remove repeated title and footnote lines.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_dedupe_titles)

    p = sub.add_parser("migrate-variables",
                       help="Rename source variables in report metadata.")
    p.add_argument("--rename", action="append", required=True, metavar="OLD=NEW",
                   help="Whole-word rename; repeat for several variables.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_variables)

    p = sub.add_parser("migrate-descriptions", help="Copy program header descriptions into metadata.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_descriptions)

    p = sub.add_parser("migrate-baseline", help="Set the reviewed DESC baseline visit number.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_baseline)

    p = sub.add_parser("migrate-lost-characters",
                       help="Restore characters an import replaced with U+FFFD.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_lost_characters)

    p = sub.add_parser("migrate-shell-templates", help="Store inferred shell templates.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_shell_templates)

    p = sub.add_parser("migrate-value-labels", help="Store inferred first-column value labels.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_value_labels)

    p = sub.add_parser("migrate-column-labels", help="Store inferred descriptive column headers.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_column_labels)

    p = sub.add_parser("migrate-desc-layout", help="Store descriptive page grouping and title settings.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_migrate_desc_layout)

    p = sub.add_parser("set-study-status", help="Set persistent study applicability.")
    p.add_argument("--status", choices=["active", "not_applicable"], required=True)
    p.add_argument("--reason", required=True)
    selectors = p.add_mutually_exclusive_group(required=True)
    selectors.add_argument("--report", action="append")
    selectors.add_argument("--missing-library-datasets", action="store_true")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_set_study_status)
    p = sub.add_parser("normalize-byvars", help="Deduplicate BY variables and use the report subgroup as their source.")
    p.add_argument("--report", help="TLF number or program name.")
    p.add_argument("--dry-run", action="store_true")
    p.set_defaults(func=cmd_normalize_byvars)
    return ap


def main(argv=None) -> int:
    LOG.configure(ROOT)
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except SystemExit:
        raise
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
