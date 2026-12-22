# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- engine-neutral analysis specification.

Schema 1.x metadata remains the editable compatibility layer.  This module
normalises that metadata into a schema 2.0 ``analysis_spec`` object whose job
is to define what an analysis means without making SAS macro arguments the
authoritative source of truth.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_schema as S  # noqa: E402
import tlf_validate as V  # noqa: E402
import tlf_paths as P  # noqa: E402
import tlf_text as T  # noqa: E402

ANALYSIS_SPEC_VERSION = "2.0"

FILTER_OPERATORS = [
    "=", "!=", ">", ">=", "<", "<=", "IN", "NOT IN", "MISSING",
    "NOT_MISSING", "BETWEEN", "CONTAINS", "STARTS_WITH", "ALWAYS_TRUE",
]

PREPROCESSING_OPERATIONS = [
    "filter", "derive", "row_number", "constant", "copy", "rename",
    "recode", "categorize", "join", "aggregate", "sort", "deduplicate",
    "first_record", "last_record", "custom",
]

ORDERING_METHODS = [
    "ascending", "descending", "formatted", "frequency_descending",
    "explicit", "analysis_defined",
]

SAS_KEYWORDS = {
    "_n_", "_error_", "and", "or", "not", "in", "ne", "eq", "gt", "ge",
    "lt", "le", "then", "else", "if", "do", "end", "missing", "between",
    "is", "null", "true", "false",
}

SAS_NAME_RE = re.compile(r"\b[A-Za-z_][A-Za-z0-9_]*\b")
DATA_STEP_RE = re.compile(r"^\s*data\s+([A-Za-z_][A-Za-z0-9_.]*)\s*;", re.I)
ASSIGN_RE = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+?)\s*;\s*$", re.S)
# ``if <condition> then var=value;`` and ``else var=value;`` in one statement.
COND_ASSIGN_RE = re.compile(
    r"^\s*(?:if\b.+?\bthen|else)\s+([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)\s*(.+?)\s*;\s*$",
    re.I | re.S)
TREATMENT_VARIABLES = {"trtn", "trt"}


def _strip_sas_literals(text: str) -> str:
    text = re.sub(r"'(?:''|[^'])*'", " ", text)
    text = re.sub(r'"(?:""|[^"])*"', " ", text)
    text = re.sub(r"&[A-Za-z_][A-Za-z0-9_]*\.?", " ", text)
    text = re.sub(r"%[A-Za-z_][A-Za-z0-9_]*", " ", text)
    return text


def sas_variables(text) -> set[str]:
    """Best-effort SAS variable references in an expression or variable list."""
    if isinstance(text, list):
        text = " ".join(str(part) for part in text)
    else:
        text = "" if text is None else str(text)
    found = set()
    for token in SAS_NAME_RE.findall(_strip_sas_literals(text)):
        low = token.lower()
        if low not in SAS_KEYWORDS:
            found.add(low)
    return found


def _normalize_statement(statement: str) -> str:
    return re.sub(r"\s+", " ", statement.strip())


def _template_code_mask(text: str, literals: bool = True) -> str:
    """Preserve positions while masking SAS comments and optionally literals."""
    pattern = r"/\*.*?\*/|(?m:^\s*%?\*[^;]*;)"
    if literals:
        pattern += r"|'(?:''|[^'])*'|\"(?:\"\"|[^\"])*\""
    return re.sub(pattern, lambda m: ''.join('\n' if c == '\n' else ' ' for c in m.group()),
                  text, flags=re.S)


def _template_data_statements(program_name: str, template_dir: Path | None = None):
    base = template_dir or P.template_dir()
    stem = re.sub(r"\.sas$", "", str(program_name).strip(), flags=re.I).lower()
    path = base / (re.sub(r"[^a-z0-9_.\-]", "_", stem) + '.sas')
    if not path.is_file():
        return
    text = T.read_sas_source(path)
    clean = _template_code_mask(text, literals=False)
    masked = _template_code_mask(text)
    start = 0
    dataset = ''
    for boundary in re.finditer(';', masked):
        end = boundary.end()
        fragment = clean[start:end]
        first = re.search(r'\S', fragment)
        line = text.count('\n', 0, start + first.start()) + 1 if first else 0
        last = text.count('\n', 0, boundary.start()) + 1
        statement = _normalize_statement(fragment)
        start = end
        match = DATA_STEP_RE.match(statement)
        if match:
            dataset = match.group(1).split('.')[-1].upper()
        elif statement.lower() in ('run;', 'quit;'):
            dataset = ''
        elif dataset and first:
            yield dataset, statement, line, last


def _block_depth_change(statement: str) -> int:
    clean = _template_code_mask(statement)
    return len(re.findall(r'\b(?:do|select)\b(?=\s|[;(])', clean, re.I)) - len(
        re.findall(r'\bend\s*;', clean, re.I))


def template_derivations(program_name: str, template_dir: Path | None = None) -> dict[str, list[dict]]:
    """Capture unconditional assignments only; custom blocks own their bodies."""
    result: dict[str, list[dict]] = {}
    depth = 0
    current = ''
    before_output = True
    conditional = False
    for dataset, statement, first, last in _template_data_statements(program_name, template_dir):
        if dataset != current:
            current, depth, before_output, conditional = dataset, 0, True, False
        delta = _block_depth_change(statement)
        if depth > 0 or delta > 0:
            depth = max(0, depth + delta)
            conditional = False
            continue
        if re.match(r'^(?:if\b.*\bthen|else)\s*;?$', statement, re.I):
            conditional = True
            continue
        if conditional:
            conditional = False
            continue
        if statement.lower().startswith('output'):
            before_output = False
            continue
        match = ASSIGN_RE.match(statement)
        if not match or match.group(1).lower() in SAS_KEYWORDS:
            continue
        variable, expression = match.group(1).lower(), match.group(2).strip()
        result.setdefault(dataset.lower(), []).append({
            'dataset': dataset.lower(), 'variable': variable, 'expression': expression,
            'statement': f'{variable}={expression};', 'line': last,
            'before_output': before_output,
        })
    return result


def _is_treatment_assignment(statement: str) -> bool:
    match = ASSIGN_RE.match(statement)
    return bool(match) and match.group(1).lower() in TREATMENT_VARIABLES


def _without_total_column_idiom(statements: list[str]) -> list[str]:
    """Drop ``output; trtn=..; trt=..; output;`` and other TRTN/TRT assignments.

    The generated working-dataset step already assigns TRTN/TRT from
    Tab_TrtN/Tab_Trt and adds the total column, and the template spells them
    with its own macro parameters.
    """
    is_output = [bool(re.fullmatch(r"output\s*;", stmt.strip(), re.I))
                 for stmt in statements]
    drop = [False] * len(statements)
    index = 0
    while index < len(statements):
        if is_output[index]:
            cursor = index + 1
            while cursor < len(statements) and _is_treatment_assignment(statements[cursor]):
                cursor += 1
            if (cursor > index + 1 and cursor < len(statements)
                    and is_output[cursor]):
                for position in range(index, cursor + 1):
                    drop[position] = True
                index = cursor + 1
                continue
        index += 1
    return [stmt for stmt, dropped in zip(statements, drop)
            if not dropped and not _is_treatment_assignment(stmt)]


def template_target_logic(program_name: str, template_dir: Path | None = None,
                          datasets: set[str] | None = None) -> list[dict]:
    """Harvest DATA TARGET logic that simple derivations cannot represent.

    Two shapes are returned, both with ``provenance.source_lines``:
    ``record_expansion`` when the step writes more than one record per input
    record, and ``custom`` when it only has conditional assignments.

    This is an explicit migration helper. Normal program generation consumes
    the persisted ``analysis_spec`` and does not call this function.
    """
    if not program_name:
        return []
    base = template_dir or P.template_dir()
    stem = re.sub(r"\.sas$", "", str(program_name).strip(), flags=re.I).lower()
    stem = re.sub(r"[^a-z0-9_.\-]", "_", stem) or "tlf_report"
    path = base / f"{stem}.sas"
    if not path.is_file():
        return []
    lines = T.read_sas_source(path).splitlines()
    results = []
    index = 0
    while index < len(lines):
        match = DATA_STEP_RE.match(lines[index])
        if not match:
            index += 1
            continue
        dataset = match.group(1).split(".")[-1].upper()
        start = index + 1
        body = []
        index += 1
        while index < len(lines) and not re.match(r"^\s*run\s*;", lines[index], re.I):
            body.append(lines[index].strip())
            index += 1
        end = index + 1
        index += 1
        if dataset != "TARGET":
            continue
        statements = [piece.strip() + ";" for piece in
                      ";".join(body).split(";") if piece.strip()]
        statements = [stmt for stmt in statements
                      if not re.match(r"^(set|merge|by|where)\b", stmt, re.I)]
        statements = _without_total_column_idiom(statements)
        outputs = [stmt for stmt in statements if re.search(r"\boutput\s*;", stmt, re.I)]
        assignments = [ASSIGN_RE.match(stmt) for stmt in statements]
        conditional_assignments = [COND_ASSIGN_RE.match(stmt) for stmt in statements]
        creates = sorted({m.group(1).lower()
                          for m in assignments + conditional_assignments
                          if m and m.group(1).lower() not in SAS_KEYWORDS})
        do_blocks = any(re.search(r"\bif\b.+\bthen\s+do\s*;", stmt, re.I)
                        for stmt in statements)
        conditional = do_blocks or any(conditional_assignments)
        if not creates:
            continue
        provenance = {"source_program": program_name, "source_lines": [start, end]}
        # A statement that still uses a template macro parameter cannot run
        # in the generated program, which has no such parameter.
        if any("&" in re.sub(r'\'(?:\'\'|[^\'])*\'|"(?:""|[^"])*"', " ", stmt)
               for stmt in statements):
            continue
        if outputs:
            if len(outputs) < 2 and not conditional:
                continue
            if not conditional and len(creates) < 2:
                continue
            results.append({
                "operation": "record_expansion", "dataset": dataset,
                "sequence": start, "sas_code": statements, "creates": creates,
                "provenance": provenance,
            })
        elif conditional:
            results.append({
                "operation": "custom", "dataset": dataset,
                "sequence": start,
                "semantic_description": (
                    "Conditional TARGET derivation preserved from the template."),
                "sas_code": "\n".join(statements), "r_code": None,
                "creates": creates, "provenance": provenance,
            })
    return results


def template_record_expansions(program_name: str, template_dir: Path | None = None,
                               datasets: set[str] | None = None) -> list[dict]:
    """Harvest DATA TARGET steps that emit more than one analytical record."""
    return [item for item in template_target_logic(program_name, template_dir, datasets)
            if item["operation"] == "record_expansion"]


def template_custom_preprocessing(program_name: str,
                                  template_dir: Path | None = None,
                                  datasets: set[str] | None = None) -> list[dict]:
    """Preserve conditional blocks, including assignments, as one custom item."""
    allowed = {d.upper() for d in (datasets or set())}
    result = []
    block, depth, current, start = [], 0, '', 0

    def emit(dataset, statements, first, last):
        code = '\n'.join(statements)
        provenance = {'source_program': program_name}
        if len(statements) > 1:
            provenance['source_lines'] = [first, last]
        else:
            provenance['source_line'] = last
        item = {
            'operation': 'custom', 'dataset': dataset, 'sequence': first,
            'semantic_description': 'Original template preprocessing could not be '
                                    'represented as a simple structured operation.',
            'sas_code': code, 'r_code': None, 'provenance': provenance,
        }
        creates = sorted({m.group(1).upper() for s in statements
                          if (m := ASSIGN_RE.match(s) or COND_ASSIGN_RE.match(s))})
        parameters = sorted(set(re.findall(r'&([A-Za-z_][A-Za-z0-9_]*)\.?',
                                          _template_code_mask(code), re.I)))
        if len(statements) > 1:
            item['creates'] = creates
        if parameters:
            item['template_parameters'] = sorted({p.lower() for p in parameters})
        result.append(item)

    for dataset, statement, first, last in _template_data_statements(program_name, template_dir):
        if dataset != current:
            block, depth, current = [], 0, dataset
        if allowed and dataset not in allowed:
            continue
        delta = _block_depth_change(statement)
        if depth:
            block.append(statement)
            depth += delta
            if depth == 0:
                emit(dataset, block, start, last)
                block = []
            continue
        if delta > 0:
            block, depth, start = [statement], delta, first
            continue
        low = statement.lower()
        if (low.startswith(('set ', 'where ', 'output')) or ASSIGN_RE.match(statement)):
            continue
        if re.search(r'\b(if|then|else|select|when|retain|by|delete|do|end|first\.|last\.)\b', low):
            emit(dataset, [statement], last, last)
    if block:
        # Keep malformed template code reviewable; the generator refuses it.
        emit(current, block, start, last)
    return result


def repair_split_custom_blocks(report: dict, template_dir: Path | None = None) -> bool:
    """Repair covered split blocks without importing brand-new template logic."""
    name = report.get('tab_program_name', '')
    spec = report.get('analysis_spec')
    if not isinstance(spec, dict):
        raise ValueError(f'{name}: analysis_spec missing')
    existing = spec.get('preprocessing') or []
    derivations = spec.get('derived_variables') or []

    def covered(item, block):
        provenance = item.get('provenance') or {}
        line = provenance.get('source_line')
        if line is None and provenance.get('source_lines'):
            line = provenance['source_lines'][0]
        bounds = block['provenance']['source_lines']
        return (provenance.get('source_program') == block['provenance']['source_program']
                and isinstance(line, int) and bounds[0] <= line <= bounds[1])

    candidates = [item for item in template_custom_preprocessing(
        name, template_dir, set(report.get('tab_datasets') or []))
        if (item.get('provenance') or {}).get('source_lines')]
    repair_signals = [item for item in existing if item.get('operation') == 'custom'] + derivations
    blocks = [block for block in candidates if any(covered(item, block) for item in repair_signals)]
    if not blocks:
        return False
    preprocessing = [item for item in existing if item.get('operation') != 'custom'
                     or not any(covered(item, block) for block in blocks)] + blocks
    derived = [item for item in derivations if not any(covered(item, block) for block in blocks)]
    if preprocessing == existing and derived == derivations:
        return False
    spec['preprocessing'], spec['derived_variables'] = preprocessing, derived
    return True



def repair_document_custom_blocks(document: dict, template_dir: Path | None = None) -> list[str]:
    """Repair only reports containing split custom DO/SELECT block fragments."""
    changed = []
    for report in document.get("reports") or []:
        spec = report.get("analysis_spec")
        if not isinstance(spec, dict):
            continue
        if not any(step.get("operation") == "custom"
                   and _block_depth_change(S.as_text(step.get("sas_code"))) != 0
                   for step in spec.get("preprocessing") or []):
            continue
        if repair_split_custom_blocks(report, template_dir):
            changed.append(report.get("tab_program_name", ""))
    return changed


def _finding(rule: str, message: str, field: str = "analysis_spec",
             severity: str = "review", row_order: int | None = None) -> dict:
    out = {"severity": severity, "rule": rule, "message": message, "field": field}
    if row_order is not None:
        out["row"] = row_order
    return out


def _value(raw: str):
    text = str(raw).strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in ("'", '"'):
        return text[1:-1].replace(text[0] * 2, text[0])
    try:
        if "." in text:
            return float(text)
        return int(text)
    except ValueError:
        return text


def _split_values(raw: str) -> list:
    values, current, quote = [], "", ""
    for char in raw:
        if quote:
            current += char
            if char == quote:
                quote = ""
            continue
        if char in ("'", '"'):
            quote = char
            current += char
        elif char == "," or char.isspace():
            if current.strip():
                values.append(_value(current))
            current = ""
        else:
            current += char
    if current.strip():
        values.append(_value(current))
    return values


def parse_filter(where: str) -> tuple[dict | None, list[dict]]:
    """Parse common SAS WHERE clauses into an engine-neutral condition tree."""
    text = _strip_outer_parens(S.as_text(where))
    if not text:
        return None, []

    findings: list[dict] = []
    or_parts = _split_logical(text, "or")
    if len(or_parts) > 1:
        children = []
        for part in or_parts:
            child, issues = parse_filter(part)
            findings.extend(issues)
            if child:
                children.append(child)
        result = {"logic": "OR", "conditions": children, "original_sas": text}
        return result, findings

    parts = _split_logical(text, "and")
    if not parts:
        return None, []

    conditions = []
    for part in parts:
        condition = _parse_condition(part)
        if condition is None:
            findings.append(_finding(
                "filter_requires_review",
                f"WHERE condition {part!r} could not be represented semantically.",
                severity="error",
            ))
            condition = {
                "operation": "custom",
                "sas_expression": part,
                "semantic_status": "requires_review",
            }
        conditions.append(condition)

    if len(conditions) == 1:
        result = conditions[0]
    else:
        result = {"logic": "AND", "conditions": conditions}
    result["original_sas"] = text
    return result, findings


def _split_conjunctions(text: str) -> list[str]:
    return _split_logical(text, "and")


def _strip_outer_parens(text: str) -> str:
    out = str(text or "").strip()
    changed = True
    while changed and len(out) >= 2 and out[0] == "(" and out[-1] == ")":
        changed = False
        depth = 0
        quote = ""
        balanced = True
        for index, char in enumerate(out):
            if quote:
                if char == quote:
                    quote = ""
                continue
            if char in ("'", '"'):
                quote = char
            elif char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
                if depth == 0 and index != len(out) - 1:
                    balanced = False
                    break
        if balanced and depth == 0:
            out = out[1:-1].strip()
            changed = True
    return out


def _split_logical(text: str, operator: str) -> list[str]:
    parts: list[str] = []
    start = 0
    index = 0
    depth = 0
    quote = ""
    between_pending = False
    op = operator.lower()
    lower = text.lower()
    while index < len(text):
        char = text[index]
        if quote:
            if char == quote:
                if index + 1 < len(text) and text[index + 1] == quote:
                    index += 2
                    continue
                quote = ""
            index += 1
            continue
        if char in ("'", '"'):
            quote = char
            index += 1
            continue
        if char == "(":
            depth += 1
            index += 1
            continue
        if char == ")":
            depth = max(0, depth - 1)
            index += 1
            continue
        if depth == 0:
            between = re.match(r"\bbetween\b", lower[index:])
            if between:
                between_pending = True
                index += between.end()
                continue
            match = re.match(rf"\b{op}\b", lower[index:])
            if match:
                if op == "and" and between_pending:
                    between_pending = False
                    index += match.end()
                    continue
                part = text[start:index].strip()
                if part:
                    parts.append(part)
                start = index + match.end()
                index = start
                between_pending = False
                continue
        index += 1
    tail = text[start:].strip()
    if tail:
        parts.append(tail)
    return parts


def _var_expr_pattern() -> str:
    name = r"([A-Za-z_][A-Za-z0-9_]*)"
    return (
        r"(?:strip\s*\(\s*)?"
        r"(?:(?:upcase|lowcase)\s*\(\s*)?"
        + name +
        r"\s*\)?\s*\)?"
    )


def _parse_condition(part: str) -> dict | None:
    expr = _strip_outer_parens(part)
    var_expr = _var_expr_pattern()
    if re.match(r"^1\s*=\s*1$", expr):
        return {"operator": "ALWAYS_TRUE"}
    match = re.match(r"^not\s+missing\s*\(\s*" + var_expr + r"\s*\)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "NOT_MISSING"}
    match = re.match(r"^missing\s*\(\s*" + var_expr + r"\s*\)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "MISSING"}
    match = re.match(r"^" + var_expr + r"\s+not\s+in\s*\((.+)\)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "NOT IN",
                "values": _split_values(match.group(2))}
    match = re.match(r"^" + var_expr + r"\s+in\s*\((.+)\)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "IN",
                "values": _split_values(match.group(2))}
    match = re.match(
        r"^" + var_expr + r"\s+between\s+(.+?)\s+and\s+(.+)$",
        expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "BETWEEN",
                "lower": _value(match.group(2)), "upper": _value(match.group(3))}
    match = re.match(r"^" + var_expr + r"\s+contains\s+(.+)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "CONTAINS",
                "value": _value(match.group(2))}
    match = re.match(r"^" + var_expr + r"\s*=:\s*(.+)$", expr, re.I)
    if match:
        return {"variable": match.group(1).upper(), "operator": "STARTS_WITH",
                "value": _value(match.group(2))}
    match = re.match(
        r"^" + var_expr + r"\s*(=|==|\^=|~=|!=|ne|eq|gt|ge|lt|le|>=|>|<=|<)\s*(.+)$",
        expr, re.I)
    if not match:
        return None
    var, op, raw = match.groups()
    op = {
        "==": "=", "eq": "=", "ne": "!=", "^=": "!=", "~=": "!=",
        "gt": ">", "ge": ">=", "lt": "<", "le": "<=",
    }.get(op.lower(), op)
    value = _value(raw)
    if value == "" and op == "=":
        return {"variable": var.upper(), "operator": "MISSING"}
    if value == "" and op == "!=":
        return {"variable": var.upper(), "operator": "NOT_MISSING"}
    return {"variable": var.upper(), "operator": op, "value": value}


def filter_to_sas(condition: dict | None, fallback: str = "") -> str:
    """Translate a structured filter back to SAS syntax."""
    if not condition:
        return fallback
    if condition.get("original_sas"):
        return condition["original_sas"]
    if condition.get("logic") == "AND":
        return " and ".join(filter_to_sas(c) for c in condition.get("conditions") or [])
    if condition.get("logic") == "OR":
        return " or ".join(f"({filter_to_sas(c)})" for c in condition.get("conditions") or [])
    if condition.get("operation") == "custom":
        return condition.get("sas_expression") or fallback
    variable = condition.get("variable", "")
    op = condition.get("operator", "")
    if op == "ALWAYS_TRUE":
        return "1=1"
    if op == "MISSING":
        return f"{variable} = ''"
    if op == "NOT_MISSING":
        return f"{variable} ne ''"
    if op in ("IN", "NOT IN"):
        values = ", ".join(_sas_literal(v) for v in condition.get("values") or [])
        return f"{variable} {op.lower()} ({values})"
    if op == "BETWEEN":
        return f"{variable} between {_sas_literal(condition.get('lower'))} and {_sas_literal(condition.get('upper'))}"
    return f"{variable} {op} {_sas_literal(condition.get('value'))}"


def _sas_literal(value) -> str:
    if isinstance(value, str):
        return "'" + value.replace("'", "''") + "'"
    if value is None:
        return "."
    return str(value)


def structured_filter_variables(condition: dict | None) -> set[str]:
    if not condition:
        return set()
    if condition.get("logic"):
        found = set()
        for child in condition.get("conditions") or []:
            found.update(structured_filter_variables(child))
        return found
    if condition.get("variable"):
        return {condition["variable"].lower()}
    return sas_variables(condition.get("sas_expression") or condition.get("original_sas") or "")


def _dataset_records(report: dict) -> list[dict]:
    records = []
    source_inventories = {
        S.as_text(item.get("dataset")).upper(): item["source_inventory"]
        for item in (report.get("analysis_spec") or {}).get("inputs", [])
        if isinstance(item.get("source_inventory"), dict)
    }
    # The study variable map is owner-entered, like the source inventory.
    variable_maps = {
        S.as_text(item.get("dataset")).upper(): item["variable_map"]
        for item in (report.get("analysis_spec") or {}).get("inputs", [])
        if isinstance(item.get("variable_map"), list) and item["variable_map"]
    }
    for index, dataset in enumerate(report.get("tab_datasets") or [], start=1):
        name = S.as_text(dataset).upper()
        if name:
            item = {"id": name, "dataset": name, "alias": name, "sequence": index}
            if name in source_inventories:
                item["source_inventory"] = source_inventories[name]
            if name in variable_maps:
                item["variable_map"] = variable_maps[name]
            records.append(item)
    return records


def _source_expression_operation(expression: str) -> tuple[str, dict]:
    expr = S.as_text(expression)
    low = expr.lower()
    if low == "_n_":
        return "row_number", {}
    if re.match(r"^-?\d+(?:\.\d+)?$", expr):
        return "constant", {"value": _value(expr)}
    if len(expr) >= 2 and expr[0] == expr[-1] and expr[0] in ("'", '"'):
        return "constant", {"value": _value(expr)}
    if re.match(r"^&?[A-Za-z_][A-Za-z0-9_]*\.?[A-Za-z0-9_]*$", expr):
        return "copy", {"source": expr}
    return "derive", {"expression": expr}


def _template_derived_variables(report: dict, template_dir: Path | None) -> list[dict]:
    derived = []
    seen: set[tuple[str, str]] = set()
    analysis_datasets = {
        S.as_text(dataset).upper()
        for dataset in report.get("tab_datasets") or []
        if S.as_text(dataset)
    }
    analysis_datasets.add("TARGET")
    grouped: dict[tuple[str, str], list[dict]] = {}
    for entries in template_derivations(report.get("tab_program_name", ""), template_dir).values():
        for item in entries:
            key = (item["dataset"].upper(), item["variable"].upper())
            if key[0] not in analysis_datasets:
                continue
            if key[1] in {"TRTN", "TRT"}:
                continue
            grouped.setdefault(key, []).append(item)
    for key, items in grouped.items():
        if key in seen:
            continue
        if len(items) > 1:
            first = items[0]
            derived.append({
                "dataset": first["dataset"].upper(),
                "variable": first["variable"].upper(),
                "datatype": "unknown",
                "operation": "custom",
                "multi_assignment": True,
                "status": "needs_review",
                "sequence": first.get("line") or 0,
                "sas_code": "",
                "semantic_description": (
                    "Template assigns this variable more than once; the "
                    "conditional DATA-step logic must be preserved before "
                    "this derivation can be generated."
                ),
                "source_lines": [item.get("line") for item in items],
                "provenance": {
                    "source_program": report.get("tab_program_name", ""),
                    "source_line": first.get("line"),
                },
            })
            seen.add(key)
            continue
        for item in items:
            if key in seen:
                continue
            seen.add(key)
            operation, extras = _source_expression_operation(item["expression"])
            derived.append({
                "dataset": item["dataset"].upper(),
                "variable": item["variable"].upper(),
                "datatype": "numeric" if operation == "row_number" else "unknown",
                "operation": operation,
                "sequence": item.get("line") or 0,
                "original_expression": item["expression"],
                "sas_statement": item["statement"],
                "provenance": {
                    "source_program": report.get("tab_program_name", ""),
                    "source_line": item.get("line"),
                },
                **extras,
            })
    return derived


def _generated_treatment_derivations(report: dict) -> list[dict]:
    derived = []
    datasets = [S.as_text(d).upper() for d in report.get("tab_datasets") or []]
    if not datasets:
        datasets = ["TARGET"]
    for offset, dataset in enumerate(datasets):
        if report.get("tab_trtn"):
            derived.append({
                "dataset": dataset,
                "variable": "TRTN",
                "datatype": "numeric",
                "operation": "copy",
                "source": S.as_text(report.get("tab_trtn")),
                "sequence": 900 + offset * 20,
                "sas_statement": f"trtn={S.as_text(report.get('tab_trtn'))};",
            })
        if report.get("tab_trt"):
            derived.append({
                "dataset": dataset,
                "variable": "TRT",
                "datatype": "character",
                "operation": "copy",
                "source": S.as_text(report.get("tab_trt")),
                "sequence": 910 + offset * 20,
                "sas_statement": f"trt={S.as_text(report.get('tab_trt'))};",
            })
    return derived


def _denominator_id(entry: dict) -> str:
    return f"DEN_{int(entry.get('nbign_ord') or 1):03d}"


def _row_decimal_places(row: dict) -> int:
    value = row.get("row_decimal")
    return value if value is not None else (0 if row.get("row_summary") == "summ" else 1)


def _percent_decimals(rows: list[dict]) -> int | str:
    values = {_row_decimal_places(row) for row in rows if row.get("row_summary") == "count"}
    return "per row" if len(values) > 1 else next(iter(values), 1)


def _refresh_display_decimals(spec: dict, rows: list[dict]) -> dict:
    """Refresh row-derived precision without modifying the saved specification."""
    by_order = {str(row["order"]): row for row in rows}
    refreshed = dict(spec)
    display_rules = spec.get("display_rules")
    refreshed["display_rules"] = {
        **(display_rules if isinstance(display_rules, dict) else {}),
        "count_decimals": 0,
        "percent_decimals": _percent_decimals(rows),
    }
    if isinstance(spec.get("analyses"), list):
        analyses = []
        for analysis in spec["analyses"]:
            provenance = analysis.get("provenance") if isinstance(analysis, dict) else None
            row = by_order.get(str(provenance.get("row_order"))) if isinstance(provenance, dict) else None
            if row is not None:
                display = analysis.get("display")
                analysis = {**analysis, "display": {
                    **(display if isinstance(display, dict) else {}),
                    "decimals": _row_decimal_places(row),
                }}
            analyses.append(analysis)
        refreshed["analyses"] = analyses
    return refreshed


def normalize_report(report: dict, template_dir: Path | None = None,
                     harvest_templates: bool = False) -> dict:
    """Return the compatibility-normalised report plus schema 2.0 analysis_spec."""
    out = V.normalize_report(report)
    if isinstance(report.get("analysis_spec"), dict):
        out["analysis_spec"] = _refresh_display_decimals(report["analysis_spec"], out["rows"])
        return out
    out["analysis_spec"] = build_analysis_spec(
        out, template_dir if harvest_templates else None,
        harvest_templates=harvest_templates)
    if not harvest_templates:
        out["analysis_spec"].setdefault("review_findings", []).append(_finding(
            "analysis_spec_not_harvested",
            "Analysis specification was built from report and row fields only; "
            "refresh it explicitly to include template preprocessing.",
        ))
    return out


def migrate_report(report: dict, template_dir: Path | None = None) -> dict:
    """Persist an initial schema 2.0 analysis_spec when a report lacks one."""
    out = dict(report)
    if not isinstance(out.get("analysis_spec"), dict):
        out["analysis_spec"] = build_analysis_spec(V.normalize_report(out),
                                                   template_dir)
    return out


def migrate_document(document: dict, template_dir: Path | None = None) -> dict:
    """Return a document with report-level analysis_spec objects persisted."""
    out = dict(document)
    out["version"] = S.SCHEMA_VERSION
    out["analysis_spec_version"] = ANALYSIS_SPEC_VERSION
    out["reports"] = [
        migrate_report(report, template_dir)
        for report in document.get("reports") or []
    ]
    repair_document_custom_blocks(out, template_dir)
    return out


def build_analysis_spec(report: dict, template_dir: Path | None = None,
                        harvest_templates: bool | None = None) -> dict:
    if harvest_templates is None:
        harvest_templates = template_dir is not None
    findings: list[dict] = []
    inputs = _dataset_records(report)
    pops = []
    for dataset, where in zip(report.get("tab_datasets") or [], report.get("tab_pop_effective") or []):
        parsed, issues = parse_filter(where)
        findings.extend(issues)
        if parsed:
            pops.append({
                "operation": "filter",
                "dataset": S.as_text(dataset).upper(),
                "filter": parsed,
                "sequence": len(pops) + 1,
            })
    analysis_dataset_names = {
        S.as_text(dataset).upper()
        for dataset in report.get("tab_datasets") or []
        if S.as_text(dataset)
    }
    if harvest_templates:
        pops.extend(template_custom_preprocessing(
            report.get("tab_program_name", ""),
            template_dir,
            analysis_dataset_names,
        ))

    denominators = []
    denom_lookup = {}
    for entry in report.get("denominators") or []:
        parsed, issues = parse_filter(entry.get("where", ""))
        findings.extend(issues)
        did = _denominator_id(entry)
        denom_lookup[entry.get("nbign_ord")] = did
        denominators.append({
            "id": did,
            "dataset": "TARGET",
            "count_variable": "USUBJID",
            "distinct": True,
            "filter": parsed,
            "group_by": ["TRTN"],
        })
    if not denominators:
        denominators.append({
            "id": "DEN_001",
            "dataset": "TARGET",
            "count_variable": "USUBJID",
            "distinct": True,
            "filter": None,
            "group_by": ["TRTN"],
        })

    analyses = []
    for row in report.get("rows") or []:
        if row.get("row_summary") not in ("count", "summ") or not row.get("row_var"):
            continue
        parsed, issues = parse_filter(row.get("row_where", ""))
        for issue in issues:
            issue["row"] = row.get("order")
        findings.extend(issues)
        analysis_id = f"AN_{int(row.get('jm_block') or (100 + row.get('block_num', 0))):03d}"
        count_var = (row.get("row_count_var") or "usubjid").upper()
        by_vars = [v.upper() for v in sas_variables(row.get("row_byvar", ""))]
        stats = [{"id": "N", "operation": "count"}]
        if row.get("row_summary") == "count" and (row.get("row_pct") or "Y") != "N":
            stats.append({
                "id": "PCT",
                "operation": "percent",
                "numerator": "N",
                "denominator_id": denom_lookup.get(row.get("nbign_ord"), "DEN_001"),
                "multiplier": 100,
            })
        if row.get("row_summary") == "summ":
            stats = [
                {"id": "N", "operation": "N"},
                {"id": "MEAN", "operation": "MEAN"},
                {"id": "SD", "operation": "SD"},
                {"id": "MEDIAN", "operation": "MEDIAN"},
                {"id": "Q1", "operation": "Q1"},
                {"id": "Q3", "operation": "Q3"},
                {"id": "MIN", "operation": "MIN"},
                {"id": "MAX", "operation": "MAX"},
            ]
        analyses.append({
            "id": analysis_id,
            "type": "count" if row.get("row_summary") == "count" else "summary",
            "dataset": "TARGET",
            "group_variable": row.get("row_var", "").upper(),
            "group_by": by_vars + ["TRTN"],
            "filter": parsed,
            "denominator_id": denom_lookup.get(row.get("nbign_ord"), "DEN_001"),
            "count": {
                "unit": "subject" if count_var == "USUBJID" else "event",
                "variable": count_var,
                "distinct": count_var == "USUBJID",
            },
            "statistics": stats,
            "display": {
                "row_text": row.get("row_text", ""),
                "decimals": _row_decimal_places(row),
                "format": "n (pct%)" if row.get("row_summary") == "count" else "summary",
            },
            "provenance": {
                "source_program": report.get("tab_program_name", ""),
                "row_order": row.get("order"),
                "row_block": row.get("row_block"),
                "source_macro": "M_AVAL_COUNT" if row.get("row_summary") == "count" else "M_AVAL_SUM",
                "original_fields": {
                    "row_var": row.get("row_var", ""),
                    "row_count_var": row.get("row_count_var", ""),
                    "row_where": row.get("row_where", ""),
                    "row_byvar": row.get("row_byvar", ""),
                    "row_bign_where": row.get("row_bign_where", ""),
                },
            },
        })

    order_method = "frequency_descending" if report.get("tab_sort_ord") == "FREQ" else "ascending"
    spec = {
        "schema_version": ANALYSIS_SPEC_VERSION,
        "status": "draft",
        "inputs": inputs,
        "population": {
            "dataset": inputs[0]["id"] if inputs else "",
            "filter": pops[0]["filter"] if pops else None,
            "subject_identifier": "USUBJID",
        },
        "preprocessing": pops,
        "derived_variables": (_template_derived_variables(report, template_dir)
                              if harvest_templates else [])
        + _generated_treatment_derivations(report),
        "joins": _joins(report),
        "treatment": _treatment(report, findings),
        "denominators": denominators,
        "analyses": analyses,
        "grouping": _grouping(report),
        "ordering": [{"variable": "analysis row", "method": order_method}],
        "missing_rules": {
            "include": False,
            "label": "Missing",
            "sort_position": "last",
            "include_in_denominator": False,
            "zero_numerator_display": "0",
            "zero_denominator_display": "0",
            "missing_stat_display": "-",
        },
        "display_rules": {
            "count_decimals": 0,
            "percent_decimals": _percent_decimals(report.get("rows") or []),
            "zero_display": "0",
            "zero_percent_display": "0.0%",
            "missing_stat_display": "-",
        },
        "hierarchy": _hierarchy(report),
        "output_mapping": _output_mapping(analyses),
        "statistical_methods": _statistical_methods(analyses, findings),
        "provenance": {"source_program": report.get("tab_program_name", "")},
        "engine_overrides": [],
    }
    required = sorted(v.upper() for v in required_variables(spec))
    for item in spec["inputs"]:
        item.setdefault("variables", [])
        item["required_variables"] = required
        item["inventory_status"] = (
            "complete" if item.get("variables") else
            "requires_data_dictionary"
        )
    spec["review_findings"] = findings + completeness_findings(spec)
    spec["language_independent_status"] = (
        "complete" if not [f for f in spec["review_findings"]
                           if f.get("severity") in ("error", "review")] else
        "incomplete"
    )
    spec["status"] = spec["language_independent_status"]
    return spec


def _joins(report: dict) -> list[dict]:
    datasets = [S.as_text(d).upper() for d in report.get("tab_datasets") or [] if S.as_text(d)]
    if len(datasets) < 2:
        return []
    joins = []
    left = datasets[0]
    for right in datasets[1:]:
        joins.append({
            "left": left,
            "right": right,
            "output": "TARGET",
            "type": "left",
            "keys": ["STUDYID", "USUBJID", "TRTN", "TRT"],
            "retain": "left",
        })
        left = "TARGET"
    return joins


def _treatment(report: dict, findings: list[dict]) -> dict:
    levels = report.get("treatment_levels") or _infer_treatment_levels(report)
    treatment = {
        "numeric_variable": "TRTN",
        "label_variable": "TRT",
        "source_numeric_variable": S.as_text(report.get("tab_trtn")),
        "source_label_variable": S.as_text(report.get("tab_trt")),
        "levels": levels,
        "total": {
            "include": report.get("tab_total_trt") == "Y",
            "value": 99,
            "label": report.get("tab_total_trtlab") or "Total",
            "order": 99,
        },
    }
    if not treatment["levels"]:
        findings.append(_finding(
            "treatment_levels_required",
            "Treatment levels and display order are not fully defined in schema 2.0 metadata.",
            "analysis_spec.treatment",
            severity="review",
        ))
    elif any(level.get("status") == "requires_label_review"
             for level in treatment["levels"]):
        findings.append(_finding(
            "treatment_labels_require_review",
            "Treatment order was inferred from filters, but treatment labels require confirmation.",
            "analysis_spec.treatment.levels",
            severity="review",
        ))
    return treatment


def _infer_treatment_levels(report: dict) -> list[dict]:
    source = S.as_text(report.get("tab_trtn")).upper()
    if not source:
        return []
    for where in report.get("tab_pop_effective") or report.get("tab_pop") or []:
        parsed, findings = parse_filter(where)
        if findings:
            continue
        values = _values_for_variable(parsed, source)
        if values:
            return [
                {
                    "value": value,
                    "label": str(value),
                    "order": index,
                    "source": "population_filter",
                    "status": "requires_label_review",
                }
                for index, value in enumerate(values, start=1)
            ]
    direct = S.as_text(report.get("tab_trtn")).strip()
    label = S.as_text(report.get("tab_trt")).strip()
    if re.match(r"^-?\d+(?:\.\d+)?$", direct):
        return [{
            "value": _value(direct),
            "label": _value(label) if label else direct,
            "order": 1,
            "source": "tab_treatment_constant",
            "status": "requires_label_review" if not label else "inferred",
        }]
    return []


def _values_for_variable(condition: dict | None, variable: str) -> list:
    if not condition:
        return []
    if condition.get("logic"):
        values = []
        for child in condition.get("conditions") or []:
            child_values = _values_for_variable(child, variable)
            if child_values:
                values.extend(child_values)
        return values
    if condition.get("variable") != variable:
        return []
    if condition.get("operator") == "IN":
        return condition.get("values") or []
    if condition.get("operator") == "=":
        return [condition.get("value")]
    return []


def _grouping(report: dict) -> dict:
    by_vars = []
    for value in (report.get("tab_by_var"),):
        by_vars.extend(v.upper() for v in sas_variables(value or ""))
    for row in report.get("rows") or []:
        by_vars.extend(v.upper() for v in sas_variables(row.get("row_byvar", "")))
    return {"by_variables": sorted(set(by_vars)), "subgroup_variables": []}


def _hierarchy(report: dict) -> list[dict]:
    if report.get("tab_shell_template") == "SOC_PT":
        return [
            {"level": 1, "variable": "AEBODSYS"},
            {"level": 2, "variable": "AEDECOD"},
        ]
    levels = []
    seen = set()
    for row in report.get("rows") or []:
        var = S.as_text(row.get("row_var")).upper()
        if var and var not in seen and row.get("row_indent") is not None:
            seen.add(var)
            levels.append({"level": int(row.get("row_indent") or 0), "variable": var})
    return levels


def _output_mapping(analyses: list[dict]) -> dict:
    return {
        "rows": [
            {
                "analysis_id": analysis["id"],
                "row": analysis.get("group_variable"),
                "column": "TRTN",
                "value": "DISPLAY_VALUE",
                "display_expression": (
                    {"type": "count_percent", "count": "N", "percent": "PCT",
                     "template": "{N} ({PCT}%)"}
                    if analysis.get("type") == "count" else
                    {"type": "summary", "template": "{STATISTIC}"}
                ),
            }
            for analysis in analyses
        ]
    }


def _statistical_methods(analyses: list[dict], findings: list[dict]) -> list[dict]:
    methods = []
    for analysis in analyses:
        if analysis.get("type") in ("count", "summary"):
            methods.append({"analysis_id": analysis["id"], "method": "descriptive"})
        else:
            findings.append(_finding(
                "statistical_method_required",
                f"Analysis {analysis.get('id')} needs an explicit statistical method.",
                "analysis_spec.statistical_methods",
                severity="review",
            ))
    return methods


def available_variables(spec: dict) -> set[str]:
    variables = {"studyid", "usubjid"}
    treatment = spec.get("treatment") or {}
    for item in spec.get("inputs") or []:
        inventory = item.get("variables") or item.get("variable_inventory") or []
        variables.update(S.as_text(v).lower() for v in inventory if S.as_text(v))
    for name in (treatment.get("numeric_variable"), treatment.get("label_variable")):
        if name:
            variables.add(str(name).lower())
    for item in spec.get("derived_variables") or []:
        if item.get("variable"):
            variables.add(str(item["variable"]).lower())
        variables.update(sas_variables(item.get("source", "")))
    return variables


def has_complete_input_inventory(spec: dict) -> bool:
    inputs = spec.get("inputs") or []
    return bool(inputs) and all(
        bool(item.get("variables") or item.get("variable_inventory"))
        and isinstance(item.get("variables") or item.get("variable_inventory"), list)
        for item in inputs
    )


def required_variables(spec: dict) -> set[str]:
    variables = set()
    for denom in spec.get("denominators") or []:
        variables.update(structured_filter_variables(denom.get("filter")))
        variables.update(str(v).lower() for v in denom.get("group_by") or [])
        if denom.get("count_variable"):
            variables.add(str(denom["count_variable"]).lower())
    for analysis in spec.get("analyses") or []:
        variables.update(structured_filter_variables(analysis.get("filter")))
        variables.update(str(v).lower() for v in analysis.get("group_by") or [])
        if analysis.get("group_variable"):
            variables.add(str(analysis["group_variable"]).lower())
        count = analysis.get("count") or {}
        if count.get("variable"):
            variables.add(str(count["variable"]).lower())
    return variables


def completeness_findings(spec: dict) -> list[dict]:
    findings: list[dict] = []
    if not spec.get("inputs"):
        findings.append(_finding("analysis_inputs_required", "At least one analysis input dataset is required.", severity="error"))
    elif not has_complete_input_inventory(spec):
        findings.append(_finding(
            "input_variable_inventory_required",
            "Input dataset variable inventories are required before variable availability can be proven language-independently.",
            "analysis_spec.inputs",
            severity="review",
        ))
    if not spec.get("analyses"):
        findings.append(_finding("analysis_operations_required", "No structured analysis operations are defined.", severity="review"))
    if not spec.get("output_mapping", {}).get("rows"):
        findings.append(_finding("output_mapping_required", "Output cell mapping is not defined.", severity="review"))
    if not (spec.get("treatment") or {}).get("levels"):
        findings.append(_finding("treatment_order_required", "Treatment order must be explicitly defined before the report is analytically complete.", "analysis_spec.treatment", severity="review"))
    if not spec.get("ordering"):
        findings.append(_finding("category_order_required", "Category ordering is not deterministic.", "analysis_spec.ordering", severity="review"))
    if not spec.get("missing_rules"):
        findings.append(_finding("missing_rules_required", "Missing-value behavior is not defined.", "analysis_spec.missing_rules", severity="review"))

    if has_complete_input_inventory(spec):
        available = available_variables(spec)
        for variable in sorted(required_variables(spec) - available):
            findings.append(_finding(
                "analysis_variable_unresolved",
                f"Variable {variable.upper()} is referenced by an analysis but is not available from inputs or preprocessing.",
                severity="error",
            ))
    for item in spec.get("derived_variables") or []:
        if item.get("operation") == "custom" and not item.get("r_code"):
            findings.append(_finding(
                "custom_preprocessing_requires_engine_equivalent",
                f"Derived variable {item.get('variable')} depends on SAS-only preprocessing.",
                "analysis_spec.derived_variables",
                severity="error",
            ))
    for item in spec.get("preprocessing") or []:
        if item.get("operation") == "custom" and not item.get("r_code"):
            findings.append(_finding(
                "custom_preprocessing_requires_engine_equivalent",
                f"Preprocessing for {item.get('dataset')} depends on SAS-only code.",
                "analysis_spec.preprocessing",
                severity="error",
            ))
    return findings


def summarize(spec: dict) -> dict:
    findings = spec.get("review_findings") or completeness_findings(spec)
    errors = sum(1 for f in findings if f.get("severity") == "error")
    review = sum(1 for f in findings if f.get("severity") == "review")
    return {
        "status": "complete" if not errors and not review else "incomplete",
        "errors": errors,
        "review": review,
        "findings": findings,
        "can_generate_sas": errors == 0,
        "can_generate_r": errors == 0,
    }
