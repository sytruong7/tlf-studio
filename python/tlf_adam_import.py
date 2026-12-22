# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Read ADaM inventories and compare them without changing report files."""

from __future__ import annotations

import copy
import importlib
import math
import re
from datetime import datetime, timezone
from pathlib import Path


def list_datasets(folder):
    root = Path(folder)
    if not root.is_dir():
        raise ValueError("The dataset folder must be an existing directory.")
    result = []
    for path in sorted(root.iterdir(), key=lambda p: (p.name.casefold(), p.name)):
        if path.is_file() and path.suffix.lower() == ".sas7bdat":
            stat = path.stat()
            result.append({"file": path.name, "dataset": path.stem.upper(),
                           "size": stat.st_size,
                           "modified": datetime.fromtimestamp(stat.st_mtime, timezone.utc).isoformat()})
    return result


def reader_available():
    try:
        importlib.import_module("pyreadstat")
    except ImportError:
        return False
    return True


def read_metadata(path):
    try:
        reader = importlib.import_module("pyreadstat")
    except ImportError as exc:
        raise RuntimeError(
            "Reading SAS datasets needs pyreadstat: python -m pip install pyreadstat"
        ) from exc
    _, meta = reader.read_sas7bdat(str(path), metadataonly=True)
    variables = []
    for name in meta.column_names:
        fmt = str(meta.original_variable_types.get(name) or "").strip().upper()
        if fmt == "$":
            fmt = ""
        if fmt and not fmt.endswith("."):
            fmt += "."
        variables.append({
            "name": name.upper(), "label": meta.column_names_to_labels.get(name) or "",
            "type": "character" if meta.readstat_variable_types.get(name) == "string" else "numeric",
            "length": meta.variable_storage_width.get(name), "format": fmt,
        })
    return {"dataset": Path(path).stem.upper(), "label": meta.file_label or "",
            "observations": meta.number_rows, "variables": variables}


def _dataset(name):
    return str(name or "").split(".")[-1].upper()


def _filter_nodes(condition):
    if isinstance(condition, dict):
        yield condition
        for child in condition.get("conditions") or []:
            yield from _filter_nodes(child)


def _filters(spec):
    population = spec.get("population") or {}
    if population.get("filter"):
        yield "population", population
    for group in ("preprocessing", "denominators", "analyses"):
        for i, item in enumerate(spec.get(group) or []):
            if item.get("filter"):
                yield f"{group}[{i}]", item


def _references(spec):
    treatment = spec.get("treatment") or {}
    levels = treatment.get("levels") or []
    for field, attribute in (("source_numeric_variable", "value"), ("source_label_variable", "label")):
        variable = str(treatment.get(field) or "").strip().upper()
        if variable:
            yield variable, "treatment.levels", [v.get(attribute) for v in levels], ""
    for location, item in _filters(spec):
        for node in _filter_nodes(item["filter"]):
            variable = str(node.get("variable") or "").strip().upper()
            if variable and node.get("operator") in ("=", "IN", "NOT IN"):
                expected = node.get("values") if node.get("operator") != "=" else [node.get("value")]
                yield variable, location + ".filter", expected or [], _dataset(item.get("dataset"))


def referenced_variables(document) -> set[str]:
    """Variables whose observed values can be compared with report expressions."""
    return {variable for report in document.get("reports") or []
            for variable, _, _, _ in _references(report.get("analysis_spec") or {})}


def _clean_value(value):
    if value is None or isinstance(value, str) and not value.strip():
        return None
    if isinstance(value, float):
        if not math.isfinite(value):
            return None
        if value.is_integer():
            return int(value)
    return value


def _sorted_values(values):
    return sorted(set(v for value in values if (v := _clean_value(value)) is not None),
                  key=lambda v: (isinstance(v, str), v))


def read_values(path, variables, pairs=(), limit=200):
    """Read only requested columns; bound distinct lists before using them to rewrite."""
    try:
        reader = importlib.import_module("pyreadstat")
    except ImportError as exc:
        raise RuntimeError(
            "Reading SAS datasets needs pyreadstat: python -m pip install pyreadstat"
        ) from exc
    _, meta = reader.read_sas7bdat(str(path), metadataonly=True)
    names = {name.upper(): name for name in meta.column_names}
    pairs = [(str(num).upper(), str(label).upper()) for num, label in pairs]
    requested = {str(v).upper() for v in variables} | {v for pair in pairs for v in pair}
    columns = [name for name in meta.column_names if name.upper() in requested]
    if not columns:
        return {"values": {}, "pairs": {}}
    frame, _ = reader.read_sas7bdat(str(path), usecols=columns)
    data = {name.upper(): values for name, values in frame.to_dict("list").items()}
    result = {"values": {}, "pairs": {}}
    for variable, column in data.items():
        distinct = _sorted_values(column)
        result["values"][variable] = {"values": distinct[:limit], "truncated": len(distinct) > limit}
    for num, label in pairs:
        if num not in names or label not in names:
            continue
        distinct = {(_clean_value(n), _clean_value(label_value))
                    for n, label_value in zip(data[num], data[label])}
        distinct = {(n, label_value) for n, label_value in distinct
                    if n is not None and label_value is not None}
        allowed_num = result["values"][num]["values"]
        allowed_label = result["values"][label]["values"]
        result["pairs"][num + "|" + label] = [list(pair) for pair in sorted(
            distinct, key=lambda p: (isinstance(p[0], str), p[0], str(p[1])))
            if pair[0] in allowed_num and pair[1] in allowed_label]
    return result


def _value_source(spec, values, variable, preferred=()):
    candidates = list(preferred) + [_dataset(item.get("dataset")) for item in spec.get("inputs") or []]
    for ds in dict.fromkeys(candidates):
        if variable in values.get(ds, {}).get("values", {}):
            return ds, values[ds]["values"][variable]
    return next((ds for ds in candidates if ds), ""), None


def _sas_value(value):
    return "'" + value.replace("'", "''") + "'" if isinstance(value, str) else str(value)


def _rewrite_treatment_filter(condition, variable, observed):
    """Rewrite eligible leaves and their ancestors with identical text substitutions."""
    changed = False
    for child in condition.get("conditions") or []:
        changed = _rewrite_treatment_filter(child, variable, observed) or changed
    if (str(condition.get("variable") or "").upper() == variable
            and condition.get("operator") == "IN" and condition.get("values") != observed):
        condition["values"] = copy.deepcopy(observed)
        changed = True
    if changed and condition.get("original_sas"):
        pattern = r"\b" + re.escape(variable) + r"\s+in\s*\([^)]*\)"
        replacement = variable + " in (" + ", ".join(_sas_value(v) for v in observed) + ")"
        # Quoted SAS strings can contain text that looks like an IN expression.
        text = condition["original_sas"]
        literals = r"'(?:[^']|'')*'|\"(?:[^\"]|\"\")*\""
        masked = re.sub(literals, lambda m: " " * len(m.group()), text)
        matches = list(re.finditer(pattern, masked, re.I))
        for match in reversed(matches):
            text = text[:match.start()] + replacement + text[match.end():]
        condition["original_sas"] = text
    return changed


def _align_values(report, spec, values, record):
    from tlf_analysis_spec import filter_to_sas

    program, tlf = report.get("tab_program_name", ""), report.get("tab_number", "")
    treatment = spec.get("treatment") or {}
    variable = str(treatment.get("source_numeric_variable") or "").strip().upper()
    label_var = str(treatment.get("source_label_variable") or "").strip().upper()
    references = list(_references(spec))
    ds, captured = _value_source(spec, values, variable, ("ADSL",))
    rewritten = set()
    fields = {}
    if captured and not captured.get("truncated") and captured.get("values"):
        observed = captured["values"]
        old_levels = treatment.get("levels") or []
        if [v.get("value") for v in old_levels] != observed:
            labels = {}
            for num, label in values.get(ds, {}).get("pairs", {}).get(variable + "|" + label_var, []):
                labels.setdefault(num, set()).add(label)
            levels = [{"value": value,
                       "label": str(next(iter(labels[value]))) if len(labels.get(value, ())) == 1 else str(value),
                       "order": i, "source": "adam_data", "status": "verified"}
                      for i, value in enumerate(observed, 1)]
            treatment["levels"] = levels
            spec["review_findings"] = [f for f in spec.get("review_findings") or []
                                       if f.get("rule") not in ("treatment_labels_require_review", "treatment_levels_required")]
            record(tlf, program, ds, variable, "treatment", "levels", "values_updated", old_levels, levels)
            rewritten.add((variable, "treatment.levels"))
            rewritten.add((label_var, "treatment.levels"))
        replacements = {}
        for location, item in _filters(spec):
            old = filter_to_sas(item["filter"])
            if _rewrite_treatment_filter(item["filter"], variable, observed):
                new = filter_to_sas(item["filter"])
                replacements[old] = new
                record(tlf, program, ds, variable, location, "filter", "values_updated", old, new)
                rewritten.add((variable, location + ".filter"))
        population = list(report.get("tab_pop") or [])
        for i, old in enumerate(population):
            if old in replacements and old != replacements[old]:
                population[i] = replacements[old]
                record(tlf, program, ds, variable, f"tab_pop[{i}]", "filter", "values_updated", old, population[i])
        if population != (report.get("tab_pop") or []):
            fields["tab_pop"] = population

    checks = {}
    rank = {"match": 0, "updated": 1, "mismatch": 2, "not_in_data": 3, "truncated": 4}
    for name, location, expected, dataset in references:
        preferred = ("ADSL",) if name in (variable, label_var) else (dataset,)
        source, observed = _value_source(spec, values, name, preferred)
        data = observed.get("values", []) if observed else []
        if observed is None:
            status = "not_in_data"
        elif observed.get("truncated"):
            status = "truncated"
        elif (name, location) in rewritten:
            status = "updated"
        else:
            status = "match" if _sorted_values(expected) == _sorted_values(data) else "mismatch"
        if name not in checks:
            checks[name] = dict(tlf=tlf, program=program, dataset=source, variable=name,
                                location=location, status=status, spec_values=_sorted_values(expected),
                                data_values=copy.deepcopy(data))
        else:
            row = checks[name]
            if location not in row["location"].split("; "):
                row["location"] += "; " + location
            row["spec_values"] = _sorted_values(row["spec_values"] + expected)
            if rank[status] > rank[row["status"]]:
                row["status"] = status
    return fields, list(checks.values())


def apply_import(document, dictionary, metas, values=None):
    """Return changed specs, a replacement dictionary, and a complete change list."""
    reports = {}
    report_fields = {}
    value_checks = []
    values = {_dataset(ds): capture for ds, capture in (values or {}).items()}
    updated_dictionary = copy.deepcopy(dictionary)
    updates = []
    inventories = {_dataset(m["dataset"]): copy.deepcopy(m) for m in metas}
    for meta in inventories.values():
        for variable in meta["variables"]:
            variable["name"] = variable["name"].upper()
        meta["variables"].sort(key=lambda v: v["name"])

    def record(tlf, program, ds, variable, target, attribute, change, old, new):
        updates.append(dict(tlf=tlf, program=program, dataset=ds, variable=variable,
                            target=target, attribute=attribute, change=change,
                            old=copy.deepcopy(old), new=copy.deepcopy(new)))

    def differences(old, new, tlf, program, ds, target):
        before = {v["name"].upper(): v for v in old}
        after = {v["name"].upper(): v for v in new}
        for name in sorted(before.keys() | after.keys()):
            if name not in before or name not in after:
                record(tlf, program, ds, name, target, "variable",
                       "variable_added" if name in after else "variable_removed",
                       before.get(name), after.get(name))
                continue
            for attribute in sorted((before[name].keys() | after[name].keys()) - {"name"}):
                # Missing optional labels/formats and empty strings mean the same thing.
                default = "" if attribute in ("label", "format") else None
                old_value = before[name].get(attribute, default)
                new_value = after[name].get(attribute, default)
                if old_value != new_value:
                    record(tlf, program, ds, name, target, attribute,
                           "attribute_changed", old_value, new_value)

    for report in document.get("reports") or []:
        original = report.get("analysis_spec") or {}
        spec = copy.deepcopy(original)
        program = report.get("tab_program_name", "")
        tlf = report.get("tab_number", "")
        for item in spec.get("inputs") or []:
            ds = _dataset(item.get("dataset"))
            if ds not in inventories:
                continue
            variables = inventories[ds]["variables"]
            old = item.get("variable_metadata") or []
            target = "input" + (":" + str(item["alias"]) if item.get("alias") else "")
            if not old:
                record(tlf, program, ds, "", target, "variable_metadata", "inventory_added",
                       None, f"{len(variables)} variables")
            else:
                differences(old, variables, tlf, program, ds, target)
            item.update(variables=[v["name"] for v in variables],
                        variable_metadata=copy.deepcopy(variables), inventory_status="complete")
            sources = {v["name"]: v for v in variables}
            for derived in spec.get("derived_variables") or []:
                source = str(derived.get("source") or "").upper()
                if derived.get("operation") == "copy" and source in sources:
                    datatype = sources[source]["type"]
                    if derived.get("datatype") != datatype:
                        record(tlf, program, ds, derived.get("variable", ""), "derived_variable",
                               "datatype", "attribute_changed", derived.get("datatype"), datatype)
                        derived["datatype"] = datatype
        fields, checks = _align_values(report, spec, values, record)
        if fields:
            report_fields[program] = fields
        value_checks.extend(checks)
        if spec != original:
            reports[program] = spec

    datasets = updated_dictionary.setdefault("datasets", {})
    members = updated_dictionary.setdefault("library_members", [])
    for ds, meta in inventories.items():
        old = datasets.get(ds)
        entry = {"library": (old or {}).get("library", updated_dictionary.get("library", "ADAM")),
                 "dataset": ds, "label": meta.get("label", ""),
                 "observations": meta.get("observations"), "variable_count": len(meta["variables"]),
                 "inventory_status": "complete", "variables": copy.deepcopy(meta["variables"])}
        if ds in values:
            entry["distinct_values"] = {name: copy.deepcopy(item["values"])
                                        for name, item in values[ds].get("values", {}).items()}
        elif old and "distinct_values" in old:
            entry["distinct_values"] = copy.deepcopy(old["distinct_values"])
        if old is None:
            record("(study)", "data dictionary", ds, "", "dictionary", "dataset",
                   "dataset_added", None, entry)
        else:
            differences(old.get("variables") or [], meta["variables"],
                        "(study)", "data dictionary", ds, "dictionary")
            for attribute in ("label", "observations", "variable_count", "inventory_status"):
                default = "" if attribute == "label" else None
                if old.get(attribute, default) != entry[attribute]:
                    record("(study)", "data dictionary", ds, "", "dictionary", attribute,
                           "attribute_changed", old.get(attribute, default), entry[attribute])
        datasets[ds] = entry
        if ds not in members:
            members.append(ds)
    return {"reports": reports, "dictionary": updated_dictionary, "updates": updates,
            "report_fields": report_fields, "value_checks": value_checks}


def validate_request(body):
    folder = body.get("folder")
    if not isinstance(folder, str) or not folder or not Path(folder).is_dir():
        raise ValueError("The dataset folder must be an existing directory.")
    files = body.get("datasets")
    if not isinstance(files, list) or not files:
        raise ValueError("Select at least one SAS dataset.")
    for name in files:
        if (not isinstance(name, str) or not name.lower().endswith(".sas7bdat")
                or "/" in name or "\\" in name or ":" in name or "\x00" in name
                or Path(name).name != name):
            raise ValueError("Each dataset must be a plain .sas7bdat file name.")
        path = Path(folder) / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Dataset is not a regular file: {name}")
    metadata = body.get("metadata")
    if metadata is not None and (not isinstance(metadata, dict)
                                 or not isinstance(metadata.get("reports"), list)):
        raise ValueError("Metadata must be a document with a reports list.")
    return Path(folder), files


def run_import(body, data_dir, metadata_file, lock, read_json, write_text, progress=None):
    """Read outside the write lock, then compare the latest dictionary and persist."""
    import json

    folder, files = validate_request(body)
    document = body.get("metadata")
    if document is None:
        document = read_json(metadata_file, {"reports": []})
    requested = referenced_variables(document)
    pairs = set()
    for report in document.get("reports") or []:
        treatment = (report.get("analysis_spec") or {}).get("treatment") or {}
        num = str(treatment.get("source_numeric_variable") or "").strip().upper()
        label = str(treatment.get("source_label_variable") or "").strip().upper()
        if num and label:
            pairs.add((num, label))
    metas, values = [], {}
    for i, name in enumerate(files):
        meta = read_metadata(folder / name)
        metas.append(meta)
        if progress:
            progress(2 * i + 1, 2 * len(files), name + " metadata")
        available = {v["name"].upper() for v in meta["variables"]}
        selected = requested & available
        selected_pairs = sorted(pair for pair in pairs if set(pair) <= available)
        values[_dataset(meta["dataset"])] = (read_values(folder / name, selected, selected_pairs)
                                             if selected else {"values": {}, "pairs": {}})
        if progress:
            progress(2 * i + 2, 2 * len(files), name + " values")
    with lock:
        dictionary_file = data_dir / "tlf_data_dictionary.json"
        result = apply_import(document, read_json(dictionary_file, {}), metas, values)
        now = datetime.now(timezone.utc)
        log_file = data_dir / "adam_imports" / f"adam_import_{now:%Y%m%d_%H%M%S}.json"
        # Preserve every audit log even when imports finish in the same second.
        while log_file.exists():
            from datetime import timedelta
            now += timedelta(seconds=1)
            log_file = log_file.with_name(f"adam_import_{now:%Y%m%d_%H%M%S}.json")
        log = {"imported_at": datetime.now(timezone.utc).isoformat(), "folder": str(folder),
               "datasets": files, "updates": result["updates"], "value_checks": result["value_checks"]}
        write_text(dictionary_file, json.dumps(result["dictionary"], indent=2) + "\n")
        write_text(log_file, json.dumps(log, indent=2) + "\n")
    return {"ok": True, "reports": result["reports"], "updates": result["updates"],
            "report_fields": result["report_fields"], "value_checks": result["value_checks"],
            "counts": {"datasets": len(metas), "reports": len(result["reports"]),
                       "updates": len(result["updates"]), "value_checks": len(result["value_checks"])},
            "logFile": str(log_file)}
