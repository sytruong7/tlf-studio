# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""
TLF Studio -- R program generation from schema 2.0 analysis_spec.

The R generator consumes the same engine-neutral analysis specification as the
SAS generator.  It does not parse generated SAS.
"""

from __future__ import annotations

from datetime import date
import re
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

import tlf_analysis_spec as A  # noqa: E402
import tlf_generate_sas as G  # noqa: E402
import tlf_schema as S  # noqa: E402


def _file_name(program_name: str) -> str:
    sas = G.file_name(program_name)
    return re.sub(r"\.sas$", ".R", sas, flags=re.I)


def _var(name: str) -> str:
    text = S.as_text(name)
    if re.match(r"^[A-Za-z.][A-Za-z0-9._]*$", text):
        return text
    return f"`{text}`"


def _r_literal(value) -> str:
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if value is None:
        return "NA"
    if value is True:
        return "TRUE"
    if value is False:
        return "FALSE"
    return str(value)


def _filter_to_r(condition: dict | None) -> str:
    if not condition:
        return "TRUE"
    if condition.get("logic") == "AND":
        return " & ".join(
            f"({_filter_to_r(child)})" for child in condition.get("conditions") or []
        ) or "TRUE"
    if condition.get("logic") == "OR":
        return " | ".join(
            f"({_filter_to_r(child)})" for child in condition.get("conditions") or []
        ) or "TRUE"
    if condition.get("operation") == "custom":
        raise ValueError(
            f"Cannot generate R for SAS-only filter: {condition.get('sas_expression')}"
        )
    variable = _var(condition.get("variable", ""))
    op = condition.get("operator")
    if op == "ALWAYS_TRUE":
        return "TRUE"
    if op == "MISSING":
        return f"is.na({variable}) | {variable} == \"\""
    if op == "NOT_MISSING":
        return f"!is.na({variable}) & {variable} != \"\""
    if op == "IN":
        values = ", ".join(_r_literal(v) for v in condition.get("values") or [])
        return f"{variable} %in% c({values})"
    if op == "NOT IN":
        values = ", ".join(_r_literal(v) for v in condition.get("values") or [])
        return f"!({variable} %in% c({values}))"
    if op == "BETWEEN":
        return (
            f"{variable} >= {_r_literal(condition.get('lower'))} & "
            f"{variable} <= {_r_literal(condition.get('upper'))}"
        )
    if op == "CONTAINS":
        return f"stringr::str_detect({variable}, {_r_literal(condition.get('value'))})"
    if op == "STARTS_WITH":
        return f"stringr::str_starts({variable}, {_r_literal(condition.get('value'))})"
    if op == "!=":
        op = "!="
    if op == "=":
        op = "=="
    return f"{variable} {op} {_r_literal(condition.get('value'))}"


def _derive_expression(item: dict) -> str:
    operation = item.get("operation")
    if operation == "row_number":
        return "dplyr::row_number()"
    if operation == "constant":
        return _r_literal(item.get("value"))
    if operation == "copy":
        source = item.get("source") or item.get("original_expression")
        if str(source).startswith("&"):
            raise ValueError(
                f"Cannot generate R for macro-derived variable {item.get('variable')}: {source}"
            )
        return _var(source)
    if operation == "derive":
        expression = item.get("r_expression") or item.get("expression")
        if not expression:
            raise ValueError(
                f"Derived variable {item.get('variable')} has no R expression."
            )
        return expression
    if operation == "custom" and item.get("r_code"):
        return item["r_code"]
    raise ValueError(
        f"Preprocessing operation {operation!r} for {item.get('variable')} "
        "cannot be generated in R yet."
    )


class RGenerator:
    def __init__(self, report: dict, today: date | None = None):
        self.report = A.normalize_report(report)
        self.spec = self.report["analysis_spec"]
        self.today = today or date.today()
        self.lines: list[str] = []
        self.errors: list[str] = []
        self.warnings: list[str] = []

    def w(self, *lines: str) -> None:
        self.lines.extend(lines)

    def generate(self) -> str:
        summary = A.summarize(self.spec)
        for finding in summary["findings"]:
            if finding.get("severity") == "error":
                self.errors.append(finding["message"])
            elif finding.get("severity") == "review":
                self.warnings.append(finding["message"])
        if self.errors:
            return self._stub()

        try:
            self._header()
            self._inputs()
            self._preprocessing()
            self._joins()
            self._denominators()
            self._analyses()
            self._output_mapping()
        except ValueError as exc:
            self.errors.append(str(exc))
            self.lines = []
            return self._stub()
        return "\n".join(self.lines).rstrip() + "\n"

    def _stub(self) -> str:
        name = S.as_text(self.report.get("tab_program_name")) or "tlf_report"
        out = [
            "# This R program was not generated.",
            f"# Program: {name}",
            "#",
            "# The schema 2.0 analysis specification has unresolved items:",
        ]
        for message in self.errors:
            out.append(f"# - {message}")
        return "\n".join(out) + "\n"

    def _header(self) -> None:
        self.w(
            "# Generated by TLF Studio from analysis_spec schema 2.0",
            f"# Date created: {self.today.strftime('%m/%d/%Y')}",
            "",
            "library(dplyr)",
            "library(tidyr)",
            "",
        )
        if self.warnings:
            self.w("# Metadata-review findings remain:")
            for message in self.warnings[:12]:
                self.w(f"# - {message}")
            self.w("")

    def _inputs(self) -> None:
        self.w("# Input datasets are expected as data frames with these names:")
        for item in self.spec.get("inputs") or []:
            self.w(f"# - {item['dataset']}")
        self.w("")

    def _preprocessing(self) -> None:
        for step in self.spec.get("preprocessing") or []:
            if step.get("operation") != "filter":
                if step.get("operation") == "custom":
                    if step.get("r_code"):
                        self.w(step["r_code"])
                        continue
                    raise ValueError(
                        f"Cannot generate R for SAS-only preprocessing on "
                        f"{step.get('dataset')}: {step.get('sas_code')}"
                    )
                continue
            dataset = step["dataset"]
            self.w(f"{dataset} <- {dataset} |> dplyr::filter({_filter_to_r(step.get('filter'))})")
        for item in sorted(self.spec.get("derived_variables") or [],
                           key=lambda x: x.get("sequence") or 0):
            dataset = item.get("dataset") or "TARGET"
            variable = _var(item.get("variable", ""))
            expression = _derive_expression(item)
            self.w(f"{dataset} <- {dataset} |> dplyr::mutate({variable} = {expression})")
        treatment = self.spec.get("treatment") or {}
        total = treatment.get("total") or {}
        if total.get("include"):
            trtn = _var(treatment.get("numeric_variable") or "TRTN")
            trt = _var(treatment.get("label_variable") or "TRT")
            for item in self.spec.get("inputs") or []:
                dataset = item.get("dataset")
                self.w(
                    f"{dataset} <- dplyr::bind_rows({dataset}, "
                    f"{dataset} |> dplyr::mutate({trtn} = {_r_literal(total.get('value'))}, "
                    f"{trt} = {_r_literal(total.get('label') or 'Total')}))"
                )
        if (self.spec.get("preprocessing") or []) or (self.spec.get("derived_variables") or []):
            self.w("")

    def _joins(self) -> None:
        joins = self.spec.get("joins") or []
        if not joins:
            inputs = self.spec.get("inputs") or []
            if inputs:
                first = inputs[0]["dataset"]
                self.w(f"TARGET <- {first}", "")
            return
        for join in joins:
            keys = ", ".join(_r_literal(k) for k in join.get("keys") or [])
            left = join.get("left")
            right = join.get("right")
            output = join.get("output") or "TARGET"
            verb = "left_join" if join.get("type") == "left" else "inner_join"
            self.w(
                f"{output} <- {left} |> dplyr::{verb}({right}, by = c({keys}))"
            )
        self.w("")

    def _denominators(self) -> None:
        for denom in self.spec.get("denominators") or []:
            group = ", ".join(_var(v) for v in denom.get("group_by") or [])
            count_var = _var(denom.get("count_variable", "USUBJID"))
            source = denom.get("dataset") or "TARGET"
            line = f"{denom['id']} <- {source}"
            if denom.get("filter"):
                line += f" |> dplyr::filter({_filter_to_r(denom.get('filter'))})"
            if group:
                line += f" |> dplyr::group_by({group})"
            if denom.get("distinct", True):
                line += f" |> dplyr::summarise(DENOM = dplyr::n_distinct({count_var}), .groups = \"drop\")"
            else:
                line += " |> dplyr::summarise(DENOM = dplyr::n(), .groups = \"drop\")"
            self.w(line)
        self.w("")

    def _analyses(self) -> None:
        for analysis in self.spec.get("analyses") or []:
            if analysis.get("type") == "count":
                self._count_analysis(analysis)
            elif analysis.get("type") == "summary":
                self._summary_analysis(analysis)

    def _count_analysis(self, analysis: dict) -> None:
        groups = analysis.get("group_by") or []
        if analysis.get("group_variable"):
            groups = [analysis["group_variable"]] + groups
        group_clause = ", ".join(_var(v) for v in sorted(set(groups)))
        count = analysis.get("count") or {}
        count_var = _var(count.get("variable", "USUBJID"))
        source = analysis.get("dataset") or "TARGET"
        line = f"{analysis['id']} <- {source}"
        if analysis.get("filter"):
            line += f" |> dplyr::filter({_filter_to_r(analysis.get('filter'))})"
        if group_clause:
            line += f" |> dplyr::group_by({group_clause})"
        if count.get("distinct"):
            line += f" |> dplyr::summarise(N = dplyr::n_distinct({count_var}), .groups = \"drop\")"
        else:
            line += " |> dplyr::summarise(N = dplyr::n(), .groups = \"drop\")"
        self.w(line)
        if any(s.get("operation") == "percent" for s in analysis.get("statistics") or []):
            denom = analysis.get("denominator_id") or "DEN_001"
            denom_spec = self._denominator(denom)
            by_keys = denom_spec.get("group_by") or ["TRTN"]
            by_clause = _r_literal(by_keys[0]) if len(by_keys) == 1 else (
                "c(" + ", ".join(_r_literal(k) for k in by_keys) + ")"
            )
            self.w(
                f"{analysis['id']} <- {analysis['id']} |> "
                f"dplyr::left_join({denom}, by = {by_clause}) |> "
                "dplyr::mutate(PCT = dplyr::if_else(DENOM > 0, 100 * N / DENOM, NA_real_))"
            )
        self.w("")

    def _denominator(self, denominator_id: str) -> dict:
        for item in self.spec.get("denominators") or []:
            if item.get("id") == denominator_id:
                return item
        return {"id": denominator_id, "group_by": ["TRTN"]}

    def _summary_analysis(self, analysis: dict) -> None:
        groups = analysis.get("group_by") or []
        group_clause = ", ".join(_var(v) for v in sorted(set(groups)))
        value = _var(analysis.get("group_variable", "AVAL"))
        source = analysis.get("dataset") or "TARGET"
        line = f"{analysis['id']} <- {source}"
        if analysis.get("filter"):
            line += f" |> dplyr::filter({_filter_to_r(analysis.get('filter'))})"
        if group_clause:
            line += f" |> dplyr::group_by({group_clause})"
        line += (
            f" |> dplyr::summarise(N = sum(!is.na({value})), "
            f"NMISS = sum(is.na({value})), MEAN = mean({value}, na.rm = TRUE), "
            f"SD = stats::sd({value}, na.rm = TRUE), "
            f"MEDIAN = stats::median({value}, na.rm = TRUE), "
            f"Q1 = stats::quantile({value}, 0.25, na.rm = TRUE), "
            f"Q3 = stats::quantile({value}, 0.75, na.rm = TRUE), "
            f"MIN = min({value}, na.rm = TRUE), MAX = max({value}, na.rm = TRUE), "
            ".groups = \"drop\")"
        )
        self.w(line, "")

    def _output_mapping(self) -> None:
        rows = (self.spec.get("output_mapping") or {}).get("rows") or []
        ids = [row.get("analysis_id") for row in rows if row.get("analysis_id")]
        if ids:
            self.w("TLF_ANALYSIS_RESULTS <- dplyr::bind_rows(")
            for index, analysis_id in enumerate(ids):
                comma = "," if index < len(ids) - 1 else ""
                self.w(f"  dplyr::mutate({analysis_id}, ANALYSIS_ID = \"{analysis_id}\"){comma}")
            self.w(")")


def generate_report(report: dict, today: date | None = None) -> dict:
    generator = RGenerator(report, today=today)
    script = generator.generate()
    return {
        "tab_number": generator.report.get("tab_number", ""),
        "file_name": _file_name(generator.report.get("tab_program_name")
                                or generator.report.get("tab_number")
                                or "tlf_report"),
        "r": script,
        "warnings": generator.warnings,
        "errors": generator.errors,
        "generated": not generator.errors,
    }


def generate_document(document: dict, today: date | None = None) -> list:
    return [generate_report(report, today=today)
            for report in document.get("reports") or []]
