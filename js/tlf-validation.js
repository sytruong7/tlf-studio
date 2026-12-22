/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — normalisation and validation
 *
 * The browser half of python/tlf_validate.py. Same rules, same rule ids, same
 * severities, so a finding in the side panel and a finding from
 * `python tlf_studio.py validate` are the same finding. When a rule
 * changes on one side, change it on the other — the ids exist so the two lists
 * can be diffed.
 *
 * Nothing here blocks editing. Errors mean "generation would produce wrong
 * SAS"; warnings mean "have a look". Drafting incomplete metadata is expected.
 * ========================================================================= */
(function (global) {
  'use strict';

  var ERROR = 'error';
  var WARNING = 'warning';
  var DICTIONARY_TERM_RE =
    /^(?:\w*decod|\w*bodsys|(?:ae|mh|ce)(?:soc|llt|hlt|hlgt)|cmatc[1-4]|cmclas)$/i;

  var YES_NO = ['', 'Y', 'N'];
  var SUMMARY_TYPES = ['count', 'summ'];
  var SORT_ORDERS = ['', 'ALPHA', 'FREQ'];
  var TITLE_TYPES = ['title', 'subtitle'];
  var TITLE_ALIGNMENTS = ['center', 'left', 'right'];
  var FOOTNOTE_TYPES = ['footnote', 'source', 'abbreviation'];

  /* Row variables a SOC/PT or PT-only shell normally groups on. Only used to
     raise a warning — study-specific names are legitimate. */
  var HIERARCHY_VARS = ['aebodsys', 'aedecod', 'cmatc4', 'cmdecod',
                        'mhbodsys', 'mhdecod', 'cmtext', 'atc4', 'soc', 'pt'];

  var PIPE_FIELDS = ['tab_datasets', 'tab_pop', 'tab_box'];
  var INT_TAB_FIELDS = ['tab_page_size', 'tab_sort_trt', 'tab_firstcol_nchar'];
  var INT_ROW_FIELDS = ['row_block', 'row_indent', 'row_decimal', 'row_pageno'];

  // -- small helpers -------------------------------------------------------

  function text(value) {
    if (value === null || value === undefined) return '';
    return String(value).trim();
  }

  function asList(value) { return Array.isArray(value) ? value : []; }

  function isBlank(value) { return text(value) === ''; }

  function toInt(value) {
    if (isBlank(value)) return null;
    var n = Number(String(value).trim());
    return isFinite(n) ? Math.trunc(n) : null;
  }

  function trimAscii(value) {
    if (value === null || value === undefined) return '';
    return String(value).replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  }

  function toList(value, keepNbsp) {
    var trim = keepNbsp ? trimAscii : text;
    if (Array.isArray(value)) {
      return value.filter(function (v) { return text(v) !== ''; }).map(trim);
    }
    if (isBlank(value)) return [];
    return String(value).split('|')
      .filter(function (v) { return text(v) !== ''; }).map(trim);
  }

  function normalizeTlfNumber(value) {
    var original = text(value);
    var match = original.match(/^([^\d]*)(\d+(?:\.\d+)*)$/);
    if (!match) return original;
    var prefix = match[1];
    var parts = match[2].split('.');
    return prefix + parts.map(function (part, index) {
      if (index === 0) return part;
      return part.length === 1 ? '0' + part : part;
    }).join('.');
  }

  function issue(severity, rule, message, field, rowOrder) {
    return {
      severity: severity, rule: rule, message: message,
      field: field || null,
      row: (rowOrder === undefined || rowOrder === null) ? null : rowOrder
    };
  }

  // -- SAS expressions held in metadata ---------------------------------------
  // Mirrors macro_references / where_is_incomplete / _expression_issues in
  // python/tlf_validate.py. Generated programs take no macro parameters, so a
  // macro variable reference in a condition or variable list fails at run time.

  var ROW_CODE_FIELDS = [
    ['row_where', 'Row_Where', true],
    ['row_bign_where', 'Row_BIGN_Where', true],
    ['row_var', 'Row_Var', false],
    ['row_byvar', 'Row_Byvar', false],
    ['row_count_var', 'Row_Count_Var', false],
    ['row_fmt', 'Row_Fmt', false],
    ['row_byfmt', 'Row_Byfmt', false]
  ];
  var TAB_CODE_FIELDS = [
    ['tab_trtn', 'Tab_TrtN'], ['tab_trt', 'Tab_Trt'], ['tab_by_var', 'Tab_By_Var']
  ];
  var LEADING_OPERATOR_RE = /^(?:[=<>]|[\^~]=|(?:and|eq|ge|gt|in|le|lt|ne|or)\b)/i;
  var TRAILING_OPERATOR_RE = /(?:[=<>]|\b(?:and|eq|ge|gt|in|le|lt|ne|or|not))$/i;

  function macroReferences(value) {
    var source = text(value);
    var bare = [];
    var quoted = [];
    var quote = '';
    var index = 0;
    var nameRe = /&+([A-Za-z_][A-Za-z0-9_]*)/y;
    while (index < source.length) {
      var ch = source.charAt(index);
      var target = null;
      if (quote) {
        if (ch === quote) quote = '';
        else if (quote === '"' && ch === '&') target = quoted;
      } else if (ch === "'" || ch === '"') {
        quote = ch;
      } else if (ch === '&') {
        target = bare;
      }
      if (target) {
        nameRe.lastIndex = index;
        var match = nameRe.exec(source);
        if (match) {
          var name = match[1].toUpperCase();
          if (target.indexOf(name) === -1) target.push(name);
          index = nameRe.lastIndex;
          continue;
        }
      }
      index++;
    }
    return { bare: bare, quoted: quoted };
  }

  function whereIsIncomplete(value) {
    var source = text(value)
      .replace(/'(?:''|[^'])*'/g, "'x'")
      .replace(/"(?:""|[^"])*"/g, "'x'").trim();
    for (;;) {
      var stripped = source.replace(/^[( ]+/, '').replace(/[) ]+$/, '');
      if (stripped === source) break;
      source = stripped;
    }
    if (!source) return false;
    return LEADING_OPERATOR_RE.test(source) || TRAILING_OPERATOR_RE.test(source);
  }

  function expressionIssues(value, label, field, isWhere, order) {
    var out = [];
    var refs = macroReferences(value);
    function names(list) {
      return list.map(function (name) { return '&' + name; }).join(', ');
    }
    if (refs.bare.length) {
      out.push(issue(ERROR, 'macro_reference_unresolved',
        label + ' references macro variable ' + names(refs.bare) +
        ', which the generated program does not define. Generated SAS takes ' +
        'no macro parameters; enter the literal value (for example ' +
        'saffl = "Y").', field, order));
    }
    if (refs.quoted.length) {
      out.push(issue(WARNING, 'macro_reference_in_literal',
        label + ' has ' + names(refs.quoted) + ' inside a double-quoted ' +
        'string, which SAS will try to resolve as a macro variable. Use ' +
        'single quotes for a literal ampersand.', field, order));
    }
    if (isWhere && !refs.bare.length && whereIsIncomplete(value)) {
      out.push(issue(ERROR, 'where_expression_incomplete',
        label + ' is not a complete condition (' + text(value).trim() +
        '): it starts or ends with an operator.', field, order));
    }
    return out;
  }

  // -- normalisation -------------------------------------------------------

  /**
   * Apply the same defaulting jm_read_tlf_meta.sas applies when it reads the
   * workbook. Returns a new object; the report passed in is never mutated,
   * because the editor holds what the user actually typed and the generator
   * holds the defaulted view, and conflating the two makes "why did my blank
   * field become 55" impossible to answer.
   */
  function normalizeBreakVariable(value) {
    return text(value).toLowerCase() === 'jm_aval_label' ? 'aval_label' : value;
  }

  function refreshAnalysisMacroNames(spec) {
    if (!spec || !Array.isArray(spec.analyses)) return spec;
    var changed = false;
    var analyses = spec.analyses.map(function (analysis) {
      var provenance = analysis && analysis.provenance;
      var name = provenance && text(provenance.source_macro).toUpperCase();
      if (name !== 'JM_AVAL_COUNT' && name !== 'JM_AVAL_SUM') return analysis;
      changed = true;
      return Object.assign({}, analysis, {
        provenance: Object.assign({}, provenance, { source_macro: name.slice(1) })
      });
    });
    // Only refresh provenance so saved analyses and custom code stay intact.
    return changed ? Object.assign({}, spec, { analyses: analyses }) : spec;
  }

  function normalizeReport(report) {
    var out = {};
    var key;
    for (key in report) {
      if (Object.prototype.hasOwnProperty.call(report, key)) out[key] = report[key];
    }

    out.tab_number = normalizeTlfNumber(report.tab_number);
    out.tab_program_name = text(report.tab_program_name);
    out.tab_description = text(report.tab_description);
    out.tab_baseline_visitn = text(report.tab_baseline_visitn);
    out.tab_page_by_var = text(report.tab_page_by_var);
    out.tab_by_label = text(report.tab_by_label);
    out.tab_breakvar = normalizeBreakVariable(report.tab_breakvar);
    PIPE_FIELDS.forEach(function (f) { out[f] = toList(report[f], f === 'tab_box'); });

    var fcw = toInt(report.tab_firstcol_nchar);
    out.tab_firstcol_nchar = (fcw === null) ? 55 : fcw;

    var page = toInt(report.tab_page_size);
    out.tab_page_size = (page === null) ? 14 : page;

    out.tab_shell_template = text(report.tab_shell_template).toUpperCase();
    out.tab_sort_ord = text(report.tab_sort_ord).toUpperCase();
    out.tab_total_trt = text(report.tab_total_trt).toUpperCase() || 'N';
    out.tab_continued_text = text(report.tab_continued_text).toUpperCase();
    out.tab_event_count_yn = text(report.tab_event_count_yn).toUpperCase();
    out.tab_club_trt = text(report.tab_club_trt).toUpperCase();
    out.tab_club_trt_values = text(report.tab_club_trt_values);
    out.tab_club_trtn = toInt(report.tab_club_trtn);

    var sortTrt = toInt(report.tab_sort_trt);
    if (out.tab_sort_ord === 'FREQ' && sortTrt === null) {
      sortTrt = (out.tab_total_trt === 'Y') ? 99 : 1;
    }
    out.tab_sort_trt = sortTrt;

    // One population filter is reused across every dataset, matching the
    // `%if &ntab_pop. gt 1` branch in the SAS step.
    if (out.tab_datasets.length && out.tab_pop.length === 1) {
      out.tab_pop_effective = out.tab_datasets.map(function () {
        return out.tab_pop[0];
      });
      out.tab_pop_reused = out.tab_datasets.length > 1;
    } else {
      out.tab_pop_effective = out.tab_pop.slice();
      out.tab_pop_reused = false;
    }

    out.titles = normalizeTitles(report.titles || []);
    out.footnotes = normalizeFootnotes(report.footnotes || []);
    out.rows = normalizeRows(report.rows || []);
    out.denominators = assignDenominators(out.rows);
    var savedSpec = refreshAnalysisMacroNames(report.analysis_spec);
    out.analysis_spec = savedSpec ? refreshDisplayDecimals(savedSpec, out.rows) : buildAnalysisSpec(out);
    return out;
  }

  function effectiveField(raw, normalized, key, rows) {
    if (!isBlank(raw && raw[key])) return null;
    var value = normalized && normalized[key];
    if (isBlank(value)) return null;
    var source = 'default';
    if (key === 'row_label_line' || key === 'row_indent' ||
        key === 'tab_sort_trt') source = 'inferred';
    if (key === 'row_bign_where' && rows) {
      var ordered = rows.slice().sort(function (a, b) {
        return (toInt(a.order) || 0) - (toInt(b.order) || 0);
      });
      var position = ordered.indexOf(raw);
      for (var i = position - 1; i >= 0; i--) {
        if (!isBlank(ordered[i].row_bign_where)) {
          return { value: value, source: '↑ carried from row ' +
            (toInt(ordered[i].order) || i + 1) };
        }
      }
    }
    return { value: value, source: source };
  }

  /**
   * Titles and footnotes are ordered lists whose position is the whole point —
   * title 1 prints above title 2 — so the order is re-derived from `order` and
   * then renumbered from 1, the same contract normalizeRows works to.
   *
   * @param {Array}  records
   * @param {Object} defaults  key → value applied when the field is blank.
   *                           Those fields are also lower-cased, since the
   *                           vocabularies are lower case and "Title" typed
   *                           into Excel should not read as a bad value.
   */
  function normalizeOrdered(records, defaults) {
    var ordered = asList(records).slice().sort(function (a, b) {
      var ao = toInt(a.order), bo = toInt(b.order);
      return (ao === null ? 1e6 : ao) - (bo === null ? 1e6 : bo);
    });

    return ordered.map(function (raw, index) {
      var out = {}, key;
      for (key in raw) {
        if (Object.prototype.hasOwnProperty.call(raw, key)) out[key] = raw[key];
      }
      out.order = index + 1;
      for (key in defaults) {
        if (Object.prototype.hasOwnProperty.call(defaults, key)) {
          out[key] = text(raw[key]).toLowerCase() || defaults[key];
        }
      }
      return out;
    });
  }

  function normalizeTitles(titles) {
    return normalizeOrdered(titles, {
      title_type: 'title', title_align: 'center'
    }).map(function (title) {
      title.title_text = text(title.title_text);
      return title;
    });
  }

  function normalizeFootnotes(footnotes) {
    return normalizeOrdered(footnotes, { footnote_type: 'footnote' })
      .map(function (footnote) {
        footnote.footnote_text = text(footnote.footnote_text);
        return footnote;
      });
  }

  // Mirrors tlf_validate._pinned_to_one_value / is_self_grouped_list.
  function pinnedToOneValue(variable, where) {
    var name = String(variable).trim().replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    var re = new RegExp('(^|[^\w.])' + name +
      '\s*(=|\beq\b)\s*(\'[^\']*\'|"[^"]*"|-?\d)', 'i');
    return re.test(where || '');
  }

  function isSelfGroupedList(row) {
    var v = text(row.row_var), by = text(row.row_byvar);
    return text(row.row_summary).toLowerCase() === 'count' && v !== '' &&
      by.indexOf(' ') === -1 && by.toLowerCase() === v.toLowerCase() &&
      !DICTIONARY_TERM_RE.test(v) && !pinnedToOneValue(v, row.row_where);
  }

  function isMultilineBlock(row) {
    if (!row.row_var) return false;
    if (row.row_byvar) return isSelfGroupedList(row);
    if (row.row_summary === 'summ') return true;
    return row.row_summary === 'count' && !!row.row_fmt;
  }

  function isHierarchyTerm(row, rows) {
    var by = text(row.row_byvar).toLowerCase();
    var variable = text(row.row_var).toLowerCase();
    if (text(row.row_summary).toLowerCase() !== 'count') return false;
    if (!by || by.indexOf(' ') !== -1 || by === variable) return false;
    return (rows || []).some(function (other) {
      return text(other.row_summary).toLowerCase() === 'count' &&
        !text(other.row_byvar) &&
        text(other.row_var).toLowerCase() === by;
    });
  }

  function hasSocPtShape(rows) {
    return (rows || []).some(function (row) {
      return isHierarchyTerm(row, rows);
    });
  }

  // Mirrors tlf_validate._has_ae_max_shape.
  function hasAeMaxShape(report) {
    var maxvar = text(report.tab_ae_maxvar).trim().toLowerCase();
    if (!maxvar) return false;
    var counts = (report.rows || []).filter(function (row) {
      return text(row.row_summary).toLowerCase() === 'count' && text(row.row_var);
    });
    if (!counts.length || !counts.every(function (row) {
      return text(row.row_var).trim().toLowerCase() === maxvar &&
        text(row.row_byvar).trim() !== '';
    })) return false;
    var shapes = counts.map(function (row) {
      return text(row.row_byvar).toLowerCase().split(/\s+/).filter(Boolean);
    });
    return shapes.some(function (longer) {
      return shapes.some(function (shorter) {
        return longer.length === shorter.length + 1 &&
          longer.slice(0, -1).join(' ') === shorter.join(' ');
      });
    });
  }

  function inferredTemplate(report) {
    var rows = report.rows || [];
    if (hasAeMaxShape(report)) {
      return { id: 'AE_SOC_PT_MAXSEV',
        reason: 'every count row counts Tab_AE_MaxVar within Row_Byvar groups' };
    }
    if (hasSocPtShape(rows)) return { id: 'SOC_PT', reason: 'Row_Byvar hierarchy' };
    var summaryRows = rows.filter(function (row) { return row.row_summary === 'summ'; });
    if (summaryRows.length) {
      var names = [text(report.tab_by_var)].concat(summaryRows.map(function (row) {
        return text(row.row_byvar);
      })).join(' ').toLowerCase().match(/\b[a-z_][a-z0-9_]*\b/g) || [];
      if (['paramn', 'paramcd', 'param'].some(function (name) {
        return names.indexOf(name) !== -1;
      }) && names.indexOf('avisitn') !== -1 && names.indexOf('avisit') !== -1) {
        return { id: 'DESC_PARAM_VISIT', reason: 'parameter and visit by-variable shape' };
      }
    }
    return { id: '', reason: '' };
  }

  function normalizeRows(rows) {
    var ordered = rows.slice().sort(function (a, b) {
      var ao = toInt(a.order), bo = toInt(b.order);
      return (ao === null ? 1e6 : ao) - (bo === null ? 1e6 : bo);
    });

    var carried = '';
    return ordered.map(function (raw, index) {
      var row = {}, key;
      for (key in raw) {
        if (Object.prototype.hasOwnProperty.call(raw, key)) row[key] = raw[key];
      }

      row.order = index + 1;
      // BLOCK_NUM is positional within the report, independent of Row_Block.
      row.block_num = index + 1;
      row.jm_block = 100 + index + 1;

      row.row_summary = text(raw.row_summary).toLowerCase();
      row.row_label_line = text(raw.row_label_line).toUpperCase();
      row.row_value_label = text(raw.row_value_label).toUpperCase();
      row.row_col_label = text(raw.row_col_label);
      row.row_pct = text(raw.row_pct).toUpperCase();
      row.row_total_only = text(raw.row_total_only).toUpperCase();
      row.row_var = text(raw.row_var);
      row.row_fmt = text(raw.row_fmt);
      row.row_byvar = text(raw.row_byvar);
      row.row_byfmt = text(raw.row_byfmt);
      row.row_where = text(raw.row_where);
      row.row_var_dsin = text(raw.row_var_dsin);
      row.row_text = raw.row_text === undefined || raw.row_text === null
        ? '' : String(raw.row_text);

      var bign = text(raw.row_bign_where);
      if (bign) carried = bign;
      row.row_bign_where = bign || carried;

      if (row.row_var) {
        var indent = toInt(raw.row_indent);
        if (indent === null) {
          // Label lines with a format and term rows of a two-level count
          // table sit one level in.
          indent = ((row.row_label_line === 'Y' && row.row_fmt) ||
                    isHierarchyTerm(row, ordered)) ? 2 : 0;
        }
        row.row_indent = indent;
        row.row_count_var = text(raw.row_count_var) || 'usubjid';
      } else {
        row.row_indent = toInt(raw.row_indent) || 0;
        row.row_count_var = text(raw.row_count_var);
      }

      // Keep in step with tlf_validate.py: a multi-line block (summ, or a
      // formatted count) with a blank label line gets 'Y', so each
      // statistic / category keeps its own text under a heading.
      if (!row.row_label_line && isMultilineBlock(row)) row.row_label_line = 'Y';

      if (row.row_summary === 'count') row.row_pct = row.row_pct || 'Y';
      if (row.row_summary === 'summ') {
        var dec = toInt(raw.row_decimal);
        row.row_decimal = (dec === null) ? 0 : dec;
      } else {
        row.row_decimal = toInt(raw.row_decimal);
      }

      row.row_block = toInt(raw.row_block);
      row.row_pageno = toInt(raw.row_pageno);
      row.row_label = row.row_text || 'Dummy row';
      return row;
    });
  }

  /**
   * Number the distinct denominator conditions. jm_read_tlf_meta.sas builds
   * these with `select distinct ... order by row_bign_where`, so the numbering
   * is alphabetical rather than first-seen. That ordering decides which
   * jm_bign<n> dataset each count row points at, so it is reproduced exactly.
   */
  function assignDenominators(rows) {
    var seen = {};
    rows.forEach(function (row) {
      if (row.row_bign_where) seen[row.row_bign_where] = true;
    });
    var conditions = Object.keys(seen).sort();
    var lookup = {};
    var denominators = conditions.map(function (where, index) {
      lookup[where] = index + 1;
      return { nbign_ord: index + 1, where: where };
    });
    rows.forEach(function (row) {
      row.nbign_ord = lookup[row.row_bign_where] || null;
    });
    return denominators;
  }

  // -- schema 2.0 analysis specification ----------------------------------

  function analysisIssue(rule, message, field, severity, rowOrder) {
    return {
      severity: severity || 'review',
      rule: rule,
      message: message,
      field: field || 'analysis_spec',
      row: (rowOrder === undefined || rowOrder === null) ? null : rowOrder
    };
  }

  function parseScalar(raw) {
    var value = text(raw);
    if ((value[0] === "'" && value[value.length - 1] === "'") ||
        (value[0] === '"' && value[value.length - 1] === '"')) {
      return value.slice(1, -1);
    }
    var numeric = Number(value);
    return isFinite(numeric) && value !== '' ? numeric : value;
  }

  function parseFilter(where) {
    var source = text(where);
    if (!source) return { filter: null, findings: [] };
    var findings = [];
    var conditions = splitConjunctions(source)
      .map(function (part) {
        var condition = parseCondition(part);
        if (condition) return condition;
        findings.push(analysisIssue('filter_requires_review',
          'WHERE condition "' + part +
          '" could not be represented semantically.',
          'analysis_spec.filters', 'error'));
        return {
          operation: 'custom',
          sas_expression: part,
          semantic_status: 'requires_review'
        };
      });
    var filter = conditions.length === 1
      ? conditions[0]
      : { logic: 'AND', conditions: conditions };
    filter.original_sas = source;
    return { filter: filter, findings: findings };
  }

  function splitConjunctions(source) {
    var marker = '\u0000';
    var protectedSource = source.replace(
      /\bbetween\s+(.+?)(\s+and\s+)(.+?)(?=\s+and\s+|$)/ig,
      function (match, lower, join, upper) {
        return match.replace(join, marker);
      });
    return protectedSource.split(/\s+and\s+/i).map(function (part) {
      return text(part.replace(marker, ' and '));
    }).filter(Boolean);
  }

  function parseCondition(part) {
    var match = part.match(/^not\s+missing\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)$/i);
    if (match) return { variable: match[1].toUpperCase(), operator: 'NOT_MISSING' };
    match = part.match(/^missing\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)$/i);
    if (match) return { variable: match[1].toUpperCase(), operator: 'MISSING' };
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s+not\s+in\s*\((.+)\)$/i);
    if (match) {
      return { variable: match[1].toUpperCase(), operator: 'NOT IN',
        values: match[2].split(',').map(parseScalar) };
    }
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s+in\s*\((.+)\)$/i);
    if (match) {
      return { variable: match[1].toUpperCase(), operator: 'IN',
        values: match[2].split(',').map(parseScalar) };
    }
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s+between\s+(.+?)\s+and\s+(.+)$/i);
    if (match) {
      return { variable: match[1].toUpperCase(), operator: 'BETWEEN',
        lower: parseScalar(match[2]), upper: parseScalar(match[3]) };
    }
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s+contains\s+(.+)$/i);
    if (match) {
      return { variable: match[1].toUpperCase(), operator: 'CONTAINS',
        value: parseScalar(match[2]) };
    }
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*=:\s*(.+)$/i);
    if (match) {
      return { variable: match[1].toUpperCase(), operator: 'STARTS_WITH',
        value: parseScalar(match[2]) };
    }
    match = part.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*(=|==|\^=|~=|!=|ne|eq|gt|ge|lt|le|>=|>|<=|<)\s*(.+)$/i);
    if (!match) return null;
    var op = match[2].toLowerCase();
    op = ({ '==': '=', eq: '=', ne: '!=', '^=': '!=', '~=': '!=',
      gt: '>', ge: '>=', lt: '<', le: '<=' })[op] || match[2];
    var value = parseScalar(match[3]);
    if (value === '' && op === '=') {
      return { variable: match[1].toUpperCase(), operator: 'MISSING' };
    }
    if (value === '' && op === '!=') {
      return { variable: match[1].toUpperCase(), operator: 'NOT_MISSING' };
    }
    return { variable: match[1].toUpperCase(), operator: op, value: value };
  }

  function variableTokens(value) {
    var textValue = Array.isArray(value) ? value.join(' ') : text(value);
    textValue = textValue
      .replace(/'(?:''|[^'])*'/g, ' ')
      .replace(/"(?:""|[^"])*"/g, ' ')
      .replace(/&[A-Za-z_][A-Za-z0-9_]*\.?/g, ' ')
      .replace(/%[A-Za-z_][A-Za-z0-9_]*/g, ' ');
    var found = {};
    (textValue.match(/\b[A-Za-z_][A-Za-z0-9_]*\b/g) || []).forEach(function (token) {
      var lower = token.toLowerCase();
      if (['and', 'or', 'not', 'in', 'ne', 'eq', 'gt', 'ge', 'lt', 'le',
           'then', 'else', 'if', 'do', 'end', 'missing'].indexOf(lower) === -1) {
        found[lower] = true;
      }
    });
    return Object.keys(found);
  }

  function rowDecimalPlaces(row) {
    return row.row_decimal == null
      ? (row.row_summary === 'summ' ? 0 : 1) : row.row_decimal;
  }

  function percentDecimals(rows) {
    var values = new Set(rows.filter(function (row) {
      return row.row_summary === 'count';
    }).map(rowDecimalPlaces));
    return values.size > 1 ? 'per row' : (values.size ? values.values().next().value : 1);
  }

  function refreshDisplayDecimals(spec, rows) {
    var byOrder = new Map(rows.map(function (row) { return [String(row.order), row]; }));
    var refreshed = Object.assign({}, spec, {
      display_rules: Object.assign({}, spec.display_rules, {
        count_decimals: 0, percent_decimals: percentDecimals(rows)
      })
    });
    if (Array.isArray(spec.analyses)) {
      refreshed.analyses = spec.analyses.map(function (analysis) {
        var provenance = analysis && analysis.provenance;
        var row = provenance && byOrder.get(String(provenance.row_order));
        return row ? Object.assign({}, analysis, {
          display: Object.assign({}, analysis.display, {decimals: rowDecimalPlaces(row)})
        }) : analysis;
      });
    }
    return refreshed;
  }

  function buildAnalysisSpec(report) {
    var findings = [];
    var inputs = report.tab_datasets.map(function (dataset, index) {
      return { id: dataset.toUpperCase(), dataset: dataset.toUpperCase(),
        alias: dataset.toUpperCase(), sequence: index + 1 };
    });
    if (inputs.length && inputs.some(function (item) {
      var inventory = item.variables || item.variable_inventory;
      return !Array.isArray(inventory) || !inventory.length;
    })) {
      findings.push(analysisIssue('input_variable_inventory_required',
        'Input dataset variable inventories are required before variable availability can be proven language-independently.',
        'analysis_spec.inputs', 'review'));
    }
    var preprocessing = [];
    report.tab_datasets.forEach(function (dataset, index) {
      var parsed = parseFilter(report.tab_pop_effective[index] || '');
      findings = findings.concat(parsed.findings);
      if (parsed.filter) {
        preprocessing.push({ operation: 'filter', dataset: dataset.toUpperCase(),
          filter: parsed.filter, sequence: index + 1 });
      }
    });
    var denominators = report.denominators.length ? report.denominators.map(function (den) {
      var parsed = parseFilter(den.where);
      findings = findings.concat(parsed.findings);
      return { id: 'DEN_' + String(den.nbign_ord).padStart(3, '0'),
        dataset: 'TARGET', count_variable: 'USUBJID', distinct: true,
        filter: parsed.filter, group_by: ['TRTN'] };
    }) : [{ id: 'DEN_001', dataset: 'TARGET', count_variable: 'USUBJID',
      distinct: true, filter: null, group_by: ['TRTN'] }];
    var denomLookup = {};
    denominators.forEach(function (den, index) { denomLookup[index + 1] = den.id; });
    var analyses = report.rows.filter(function (row) {
      return (row.row_summary === 'count' || row.row_summary === 'summ') && row.row_var;
    }).map(function (row) {
      var parsed = parseFilter(row.row_where);
      parsed.findings.forEach(function (finding) { finding.row = row.order; });
      findings = findings.concat(parsed.findings);
      var countVar = (row.row_count_var || 'usubjid').toUpperCase();
      var stats = row.row_summary === 'count'
        ? [{ id: 'N', operation: 'count' }]
        : ['N', 'NMISS', 'MEAN', 'SD', 'MEDIAN', 'Q1', 'Q3', 'MIN', 'MAX']
            .map(function (s) { return { id: s, operation: s }; });
      if (row.row_summary === 'count' && row.row_pct !== 'N') {
        stats.push({ id: 'PCT', operation: 'percent', numerator: 'N',
          denominator_id: denomLookup[row.nbign_ord] || 'DEN_001',
          multiplier: 100 });
      }
      return { id: 'AN_' + String(row.jm_block).padStart(3, '0'),
        type: row.row_summary === 'count' ? 'count' : 'summary',
        dataset: 'TARGET', group_variable: row.row_var.toUpperCase(),
        group_by: variableTokens(row.row_byvar).map(function (v) {
          return v.toUpperCase();
        }).concat(['TRTN']),
        filter: parsed.filter,
        denominator_id: denomLookup[row.nbign_ord] || 'DEN_001',
        count: { unit: countVar === 'USUBJID' ? 'subject' : 'event',
          variable: countVar, distinct: countVar === 'USUBJID' },
        statistics: stats,
        display: { row_text: row.row_text, decimals: rowDecimalPlaces(row),
          format: row.row_summary === 'count' ? 'n (pct%)' : 'summary' },
        provenance: { source_program: report.tab_program_name,
          row_order: row.order, row_block: row.row_block,
          source_macro: row.row_summary === 'count' ? 'M_AVAL_COUNT' : 'M_AVAL_SUM' }
      };
    });
    if (!report.treatment_levels || !report.treatment_levels.length) {
      findings.push(analysisIssue('treatment_levels_required',
        'Treatment levels and display order are not fully defined in schema 2.0 metadata.',
        'analysis_spec.treatment', 'review'));
    }
    var joins = [];
    for (var i = 1; i < report.tab_datasets.length; i++) {
      joins.push({ left: i === 1 ? report.tab_datasets[0].toUpperCase() : 'TARGET',
        right: report.tab_datasets[i].toUpperCase(), output: 'TARGET',
        type: 'left', keys: ['STUDYID', 'USUBJID', 'TRTN', 'TRT'],
        retain: 'left' });
    }
    var spec = {
      schema_version: '2.0',
      inputs: inputs,
      population: { dataset: inputs[0] ? inputs[0].id : '',
        filter: preprocessing[0] ? preprocessing[0].filter : null,
        subject_identifier: 'USUBJID' },
      preprocessing: preprocessing,
      derived_variables: [],
      joins: joins,
      treatment: { numeric_variable: 'TRTN', label_variable: 'TRT',
        source_numeric_variable: report.tab_trtn,
        source_label_variable: report.tab_trt,
        levels: report.treatment_levels || [],
        total: { include: report.tab_total_trt === 'Y', value: 99,
          label: report.tab_total_trtlab || 'Total', order: 99 } },
      denominators: denominators,
      analyses: analyses,
      grouping: { by_variables: [], subgroup_variables: [] },
      ordering: [{ variable: 'analysis row',
        method: report.tab_sort_ord === 'FREQ' ? 'frequency_descending' : 'ascending' }],
      missing_rules: { include: false, label: 'Missing',
        sort_position: 'last', include_in_denominator: false },
      display_rules: { count_decimals: 0, percent_decimals: percentDecimals(report.rows),
        zero_display: '0', zero_percent_display: '0.0%',
        missing_stat_display: '-' },
      hierarchy: report.tab_shell_template === 'SOC_PT'
        ? [{ level: 1, variable: 'AEBODSYS' }, { level: 2, variable: 'AEDECOD' }]
        : [],
      output_mapping: { rows: analyses.map(function (analysis) {
        return { analysis_id: analysis.id, row: analysis.group_variable,
          column: 'TRTN', value: 'DISPLAY_VALUE' };
      }) },
      statistical_methods: analyses.map(function (analysis) {
        return { analysis_id: analysis.id, method: 'descriptive' };
      }),
      provenance: { source_program: report.tab_program_name },
      engine_overrides: [],
      review_findings: findings
    };
    spec.language_independent_status = findings.some(function (finding) {
      return finding.severity === 'error' || finding.severity === 'review';
    }) ? 'incomplete' : 'complete';
    spec.status = spec.language_independent_status;
    return spec;
  }

  function summarizeAnalysisSpec(spec) {
    var findings = (spec && spec.review_findings) || [];
    var errors = findings.filter(function (f) { return f.severity === 'error'; }).length;
    var review = findings.filter(function (f) { return f.severity === 'review'; }).length;
    return { status: errors || review ? 'incomplete' : 'complete',
      errors: errors, review: review, findings: findings };
  }

  // -- validation ----------------------------------------------------------

  /**
   * @param report      raw or already-normalised report
   * @param allNumbers  every tab_number in the document, for the uniqueness rule
   * @param templates   either the template ids, or the objects from
   *                    tlf_templates.json (which also carry `partial`)
   * @param allProgramNames every program name in the document, for target uniqueness
   */
  function programNameKey(value) {
    return text(value).trim().toLowerCase().replace(/\.sas$/i, '').replace(/[^a-z0-9_.\-]/g, '_');
  }

  function validateReport(report, allNumbers, templates, allProgramNames) {
    var n = report.denominators ? report : normalizeReport(report);
    var out = [];
    var lost = [];
    function walkLost(value, path) {
      if (typeof value === 'string') {
        if (value.indexOf('\ufffd') !== -1) lost.push(path);
      } else if (Array.isArray(value)) {
        value.forEach(function (item, index) {
          walkLost(item, path + '[' + index + ']');
        });
      } else if (value && typeof value === 'object') {
        Object.keys(value).forEach(function (key) {
          walkLost(value[key], path ? path + '.' + key : key);
        });
      }
    }
    walkLost(report, '');
    if (lost.length) {
      out.push(issue(WARNING, 'lost_character',
        'Text contains U+FFFD (a character lost on import) in ' +
        lost.slice(0, 6).join(', ') + '. Run python tlf_studio.py ' +
        'migrate-lost-characters or retype the character.',
        lost[0].split('.')[0].split('[')[0]));
    }
    var specs = toTemplateSpecs(templates);
    var known = specs.map(function (t) { return t.id; });

    if (!n.tab_number) {
      out.push(issue(ERROR, 'tab_number_required',
        'TLF number is required.', 'tab_number'));
    } else if (allNumbers) {
      var lower = n.tab_number.toLowerCase();
      var hits = allNumbers.filter(function (x) {
        return normalizeTlfNumber(x).toLowerCase() === lower;
      });
      if (hits.length > 1) {
        out.push(issue(ERROR, 'tab_number_unique',
          'TLF number "' + n.tab_number + '" is used by ' + hits.length +
          ' reports.', 'tab_number'));
      }
    }

    if (!n.tab_program_name) {
      out.push(issue(ERROR, 'tab_program_name_required',
        'Program name is required before SAS can be generated.',
        'tab_program_name'));
    }

    if (n.tab_program_name && allProgramNames) {
      var programKey = programNameKey(n.tab_program_name);
      var programCount = allProgramNames.filter(function (name) {
        return programNameKey(name) === programKey;
      }).length;
      if (programCount > 1) {
        out.push(issue(ERROR, 'tab_program_name_unique',
          'Program name "' + n.tab_program_name + '" is used by ' + programCount + ' reports.',
          'tab_program_name'));
      }
    }

    if (!n.tab_datasets.length) {
      out.push(issue(ERROR, 'tab_datasets_required',
        'At least one input dataset is required.', 'tab_datasets'));
    }
    if (!n.tab_pop.length) {
      var isFigure = text(n.tab_number).toLowerCase().indexOf('figure') === 0;
      var popSeverity = (!n.rows.length || isFigure) ? WARNING : ERROR;
      out.push(issue(popSeverity, 'tab_pop_required',
        'At least one population filter is required.', 'tab_pop'));
    } else if (n.tab_datasets.length &&
               n.tab_pop.length !== n.tab_datasets.length) {
      if (n.tab_pop.length === 1) {
        out.push(issue(WARNING, 'tab_pop_reused',
          'One population filter is applied to all ' + n.tab_datasets.length +
          ' datasets.', 'tab_pop'));
      } else {
        out.push(issue(ERROR, 'tab_pop_count',
          n.tab_pop.length + ' population filters for ' + n.tab_datasets.length +
          ' datasets. Supply one per dataset, or exactly one to reuse.',
          'tab_pop'));
      }
    }

    n.tab_pop.forEach(function (pop, index) {
      out.push.apply(out, expressionIssues(pop, 'Tab_Pop filter ' + (index + 1),
        'tab_pop', true));
    });
    TAB_CODE_FIELDS.forEach(function (pair) {
      out.push.apply(out, expressionIssues(n[pair[0]], pair[1], pair[0], false));
    });

    var needsTrt = n.rows.some(function (row) {
      return (row.row_summary === 'count' || row.row_summary === 'summ') &&
        text(row.row_var);
    });
    if (!text(n.tab_trtn)) {
      out.push(issue(needsTrt ? ERROR : WARNING, 'tab_trtn_required',
        'Numeric treatment variable is required.', 'tab_trtn'));
    }
    if (!text(n.tab_trt)) {
      out.push(issue(needsTrt ? ERROR : WARNING, 'tab_trt_required',
        'Character treatment variable is required.', 'tab_trt'));
    }

    if (YES_NO.indexOf(n.tab_total_trt) === -1) {
      out.push(issue(ERROR, 'tab_total_trt_value',
        'Total column must be Y or N.', 'tab_total_trt'));
    }

    if (n.tab_club_trt === 'Y') {
      var clubCodes = n.tab_club_trt_values.trim().split(/[\s,]+/).filter(Boolean);
      if (!clubCodes.length) {
        out.push(issue(ERROR, 'club_values_required',
          'Treatments to combine are required when Combined column is Y.',
          'tab_club_trt_values'));
      } else if (clubCodes.some(function (code) { return !/^-?\d+$/.test(code); })) {
        out.push(issue(ERROR, 'club_values_invalid',
          'Combined treatment source codes must be integers.',
          'tab_club_trt_values'));
      } else {
        var clubValue = n.tab_club_trtn === null ? 98 : n.tab_club_trtn;
        if (clubValue === 99 || clubCodes.some(function (code) {
          return Number(code) === clubValue;
        })) {
          out.push(issue(ERROR, 'club_trtn_conflict',
            'Combined treatment number must differ from the total and source treatment numbers.',
            'tab_club_trtn'));
        }
      }
    }

    if (known.indexOf(n.tab_shell_template) === -1) {
      out.push(issue(ERROR, 'tab_shell_template_value',
        'Unknown shell template "' + n.tab_shell_template + '".',
        'tab_shell_template'));
    }

    if (SORT_ORDERS.indexOf(n.tab_sort_ord) === -1) {
      out.push(issue(ERROR, 'tab_sort_ord_value',
        'Sort order must be blank, ALPHA or FREQ.', 'tab_sort_ord'));
    }

    if (text(n.tab_by_varfmt).trim().split(/\s+/).filter(Boolean).length >
        text(n.tab_by_var).trim().split(/\s+/).filter(Boolean).length) {
      out.push(issue(WARNING, 'tab_by_varfmt_extra',
        'More Tab_By_VarFmt values than Tab_By_Var variables; extra formats are ignored.',
        'tab_by_varfmt'));
    }

    var page = toInt(report.tab_page_size);
    if (page !== null && page <= 0) {
      out.push(issue(ERROR, 'tab_page_size_positive',
        'Page size must be a positive integer.', 'tab_page_size'));
    } else if (page === null) {
      out.push(issue(WARNING, 'tab_page_size_default',
        'Page size is blank; M_PGBRK will use 14.', 'tab_page_size'));
    }

    var fcw = toInt(report.tab_firstcol_nchar);
    if (fcw !== null && fcw <= 0) {
      out.push(issue(ERROR, 'tab_firstcol_positive',
        'First column width must be a positive integer.', 'tab_firstcol_nchar'));
    }

    ['tab_cellwidth', 'tab_trtuidth'].forEach(function (key) {
      var value = text(n[key]).trim();
      var match = /^(\d+(?:\.\d+)?)\s*(in|cm|mm|pt|px|%)?$/i.exec(value);
      if (value && (!match || Number(match[1]) <= 0)) {
        out.push(issue(ERROR, 'report_width_invalid',
          key + ' must be a positive number with optional in, cm, mm, pt, px or % unit.', key));
      }
    });

    return out.concat(validateTitles(n))
              .concat(validateRows(n))
              .concat(validateTemplate(n, specs));
  }

  /* Titles and footnotes are optional everywhere: a report with none simply
     keeps taking them from the study TOC through %JM_TF. These rules only
     catch entries that exist but cannot print. */
  function validateTitles(n) {
    var out = [];

    [['title', n.titles, 'title_text'], ['footnote', n.footnotes, 'footnote_text']].forEach(function (entry) {
      var kind = entry[0], seen = Object.create(null);
      entry[1].forEach(function (item) {
        var key = String(item[entry[2]] || '').trim().replace(/\s+/g, ' ').toLowerCase();
        if (!key) return;
        if (Object.prototype.hasOwnProperty.call(seen, key)) {
          out.push(issue(WARNING, kind + '_duplicate',
            kind.charAt(0).toUpperCase() + kind.slice(1) + ' ' + item.order +
            ' repeats ' + kind + ' ' + seen[key] + '; the TOC prints each line, so it ' +
            "would appear twice. Remove it (or run 'python tlf_studio.py migrate-dedupe-titles').",
            entry[2], item.order));
        } else {
          seen[key] = item.order;
        }
      });
    });

    n.titles.forEach(function (title) {
      if (!title.title_text) {
        out.push(issue(ERROR, 'title_text_required',
          'Title ' + title.order + ' has no text, so it would print as a ' +
          'blank line.', 'title_text', title.order));
      }
      if (TITLE_TYPES.indexOf(title.title_type) === -1) {
        out.push(issue(ERROR, 'title_type_value',
          'Title type must be ' + TITLE_TYPES.join(' or ') + ' (found ' +
          (title.title_type || 'blank') + ').', 'title_type', title.order));
      }
      if (TITLE_ALIGNMENTS.indexOf(title.title_align) === -1) {
        out.push(issue(ERROR, 'title_align_value',
          'Title alignment must be ' + TITLE_ALIGNMENTS.join(', ') +
          ' (found ' + (title.title_align || 'blank') + ').',
          'title_align', title.order));
      }
    });

    n.footnotes.forEach(function (footnote) {
      if (!footnote.footnote_text) {
        out.push(issue(ERROR, 'footnote_text_required',
          'Footnote ' + footnote.order + ' has no text, so it would print ' +
          'as a blank line.', 'footnote_text', footnote.order));
      }
      if (FOOTNOTE_TYPES.indexOf(footnote.footnote_type) === -1) {
        out.push(issue(ERROR, 'footnote_type_value',
          'Footnote type must be one of ' + FOOTNOTE_TYPES.join(', ') +
          ' (found ' + (footnote.footnote_type || 'blank') + ').',
          'footnote_type', footnote.order));
      }
    });

    /* SAS allows ten of each. Past that the generated program will not
       compile, which is a worse way to find out than a warning here. */
    if (n.titles.length > 10) {
      out.push(issue(ERROR, 'title_count',
        'SAS supports at most ten title lines; this report has ' +
        n.titles.length + '.', 'title_text'));
    }
    if (n.footnotes.length > 10) {
      out.push(issue(ERROR, 'footnote_count',
        'SAS supports at most ten footnote lines; this report has ' +
        n.footnotes.length + '.', 'footnote_text'));
    }

    return out;
  }

  /** Accept either ['', 'SOC_PT', …] or the objects from tlf_templates.json. */
  function toTemplateSpecs(templates) {
    if (!templates || !templates.length) return [{ id: '' }];
    return templates.map(function (t) {
      return (typeof t === 'string') ? { id: t } : t;
    });
  }

  /* Row_Var_Dsin (FX-05 option A) -- mirrors _row_referenced_variables and
     _row_dataset_variables in python/tlf_validate.py. */
  var ROW_OPERATORS = new Set(['and', 'or', 'not', 'in', 'ne', 'eq', 'gt',
    'lt', 'ge', 'le', 'between', 'is', 'missing', 'null', 'like']);

  function rowReferencedVariables(row) {
    var found = new Set();
    ['row_var', 'row_where', 'row_byvar', 'row_count_var'].forEach(function (key) {
      var value = text(row[key]).replace(/'(?:''|[^'])*'|"(?:""|[^"])*"/g, ' ');
      var re = /\b([A-Za-z_][A-Za-z0-9_]*)\b(\s*\()?/g;
      var m;
      while ((m = re.exec(value)) !== null) {
        if (m[2]) continue;
        var name = m[1].toLowerCase();
        if (!ROW_OPERATORS.has(name)) found.add(name);
      }
    });
    return found;
  }

  function codeStatements(value) {
    var joined = Array.isArray(value) ? value.map(text).join('\n') : text(value);
    return joined.split(';').map(function (s) { return s.trim(); })
      .filter(Boolean);
  }

  function rowDatasetVariables(n, dataset) {
    var spec = n.analysis_spec || {};
    var low = text(dataset).toLowerCase();
    var vars = new Set(['trtn', 'trt', 'usubjid', 'studyid']);
    var complete = false;
    asList(spec.inputs).forEach(function (item) {
      if (text(item.dataset).toLowerCase() !== low) return;
      (item.variables || item.variable_inventory || []).forEach(function (v) {
        if (text(v)) vars.add(text(v).toLowerCase());
      });
      complete = item.inventory_status === 'complete';
    });
    asList(spec.derived_variables).forEach(function (item) {
      if (text(item.dataset).toLowerCase() === low && item.variable) {
        vars.add(text(item.variable).toLowerCase());
      }
    });
    asList(spec.preprocessing).forEach(function (item) {
      if (text(item.dataset).toLowerCase() !== low) return;
      if (item.operation === 'custom') {
        codeStatements(item.sas_code).forEach(function (statement) {
          var re = /(?:^|\bthen\b|\belse\b|\bdo\b)\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)/gi;
          var m;
          while ((m = re.exec(statement)) !== null) {
            var name = m[1].toLowerCase();
            if (['if', 'then', 'else', 'do'].indexOf(name) === -1) vars.add(name);
          }
        });
      } else if (item.operation === 'record_expansion') {
        (item.creates || []).forEach(function (v) { vars.add(text(v).toLowerCase()); });
      }
    });
    return { variables: vars, complete: complete };
  }

  function validateRows(n) {
    var out = [];
    if (!n.rows.length) {
      out.push(issue(WARNING, 'rows_missing',
        'This report has no row metadata, so nothing will be counted or ' +
        'summarised.'));
      return out;
    }

    var seen = {};
    var seenDenominators = Object.create(null);
    var unverifiedByDataset = {};
    n.rows.forEach(function (row) {
      var order = row.order;
      var source = text(row.row_var_dsin).trim();
      if (source && source.toLowerCase() !== 'target') {
        var matched = n.tab_datasets.find(function (name) {
          return text(name).toLowerCase() === source.toLowerCase();
        });
        if (!matched) {
          out.push(issue(ERROR, 'row_var_dsin_not_in_datasets',
            'Row_Var_Dsin=' + source + ' is not one of Tab_Datasets.',
            'row_var_dsin', order));
        } else {
          var avail = rowDatasetVariables(n, matched);
          var missing = Array.from(rowReferencedVariables(row))
            .filter(function (v) { return !avail.variables.has(v); }).sort();
          if (avail.complete) {
            missing.forEach(function (v) {
              out.push(issue(ERROR, 'row_var_dsin_missing_variable',
                v.toUpperCase() + ' is not available in ' + matched +
                ' for this row.', 'row_var_dsin', order));
            });
          } else if (missing.length) {
            var entry = unverifiedByDataset[matched] ||
              (unverifiedByDataset[matched] = { order: order, variables: new Set() });
            missing.forEach(function (v) { entry.variables.add(v); });
          }
        }
      }
      if (seen[order]) {
        out.push(issue(ERROR, 'row_order_unique',
          'Duplicate row order; row order must be stable and unique.',
          'order', order));
      }
      seen[order] = true;

      if (SUMMARY_TYPES.indexOf(row.row_summary) === -1) {
        out.push(issue(ERROR, 'row_summary_value',
          'Summary type must be "count" or "summ" (found ' +
          (row.row_summary || 'blank') + ').', 'row_summary', order));
      }

      if (!row.row_var && !row.row_text) {
        out.push(issue(WARNING, 'row_empty',
          'Row has neither a variable nor a label, so it will produce nothing.',
          'row_var', order));
      }

      if (row.row_summary === 'count' && row.row_var && !row.row_bign_where) {
        out.push(issue(WARNING, 'row_bign_missing',
          'No denominator condition is in effect for this count row, so ' +
          'percentages have no big N.', 'row_bign_where', order));
      }

      ROW_CODE_FIELDS.forEach(function (spec) {
        var value = row[spec[0]];
        if (spec[0] === 'row_bign_where') {
          // Carried forward by normalisation: report each distinct
          // denominator once, on the first row that uses it.
          if (seenDenominators[value]) return;
          seenDenominators[value] = true;
        }
        out.push.apply(out, expressionIssues(value, spec[1], spec[0], spec[2], order));
      });

      if (YES_NO.indexOf(row.row_pct) === -1) {
        out.push(issue(ERROR, 'row_pct_value', 'Percent must be Y or N.',
          'row_pct', order));
      }

      if (YES_NO.indexOf(row.row_label_line) === -1) {
        out.push(issue(ERROR, 'row_label_line_value',
          'Label line must be Y or N.', 'row_label_line', order));
      }

      if (row.row_indent !== null && row.row_indent < 0) {
        out.push(issue(ERROR, 'row_indent_negative',
          'Indent cannot be negative.', 'row_indent', order));
      }

      if (row.row_decimal !== null && (row.row_decimal < 0 || row.row_decimal > 6)) {
        out.push(issue(ERROR, 'row_decimal_range',
          'Decimal places must be a whole number from 0 to 6.', 'row_decimal', order));
      }

      // Keep in step with tlf_validate.py (_categories_share_row_text).
      if (row.row_summary === 'count' && row.row_var && row.row_text &&
          !row.row_label_line && !row.row_fmt && !row.row_where &&
          !row.row_byvar && !DICTIONARY_TERM_RE.test(row.row_var.trim())) {
        out.push(issue(WARNING, 'row_label_line_ambiguous',
          'Label line is blank, so every value of ' + row.row_var +
          ' prints this Row_Text. If the variable has more than one value, ' +
          'set Label line = Y (or add a format or where-condition).',
          'row_label_line', order));
      }
      if (['', 'VALUE', 'TEXT'].indexOf(row.row_value_label) === -1) {
        out.push(issue(ERROR, 'row_value_label_invalid',
          'First-column source must be VALUE, TEXT or blank.',
          'row_value_label', order));
      }

      // A row with a label but no variable is a legitimate heading line, so
      // this is a note rather than a blocker.
      if (!row.row_var && row.row_text) {
        out.push(issue(WARNING, 'row_label_only',
          'No analysis variable, so this row renders as a heading line with ' +
          'no counts.', 'row_var', order));
      }

      if (row.row_byfmt && !row.row_byvar) {
        out.push(issue(WARNING, 'row_byfmt_without_byvar',
          'A by-format is set but there is no by-variable to apply it to.',
          'row_byfmt', order));
      }
    });
    var numbered = new Set(asList((n.analysis_spec || {}).derived_variables)
      .filter(function (item) {
        return item.operation === 'row_number' ||
          text(item.original_expression).trim().toLowerCase() === '_n_';
      }).map(function (item) { return text(item.variable).toLowerCase(); }));
    var countRows = n.rows.filter(function (row) {
      return row.row_summary === 'count' && row.row_var;
    });
    var candidates = countRows.filter(function (row) {
      return numbered.has(text(row.row_count_var).toLowerCase()) &&
        row.row_label_line !== 'Y';
    });
    var shown = countRows.filter(function (row) {
      return candidates.indexOf(row) === -1;
    });
    var socPt = n.tab_shell_template === 'SOC_PT' ||
      (!n.tab_shell_template && inferredTemplate(n).id === 'SOC_PT');
    var drop = socPt ? shown.some(function (row) {
      return isHierarchyTerm(row, shown);
    }) : (n.tab_event_count_yn === 'Y' && shown.some(function (row) {
      return !row.row_count_var || text(row.row_count_var).toLowerCase() === 'usubjid';
    }));
    if (drop) {
      candidates.forEach(function (row) {
        if (!socPt && text(row.row_byvar).trim()) return;
        out.push(issue(WARNING, 'event_feeder_row_hidden',
          'Row block ' + (isBlank(row.row_block) ? row.jm_block : row.row_block) +
          ' (Row_Count_Var=' +
          row.row_count_var + ') is not printed: it ' +
          (n.tab_event_count_yn === 'Y' ? 'feeds the [E] event counts' : 'is unused') +
          ' (Tab_Event_Count_YN=' + (n.tab_event_count_yn || 'N') + ').',
          'row_count_var', row.order));
      });
    }
    Object.keys(unverifiedByDataset).forEach(function (dataset) {
      var entry = unverifiedByDataset[dataset];
      var names = Array.from(entry.variables).sort().map(function (v) {
        return v.toUpperCase();
      }).join(', ');
      out.push(issue(WARNING, 'row_var_dsin_unverified',
        'Row_Var_Dsin=' + dataset + ': confirm ' + names + ' exist in ' + dataset +
        ' (no complete variable inventory, and no derivation or preprocessing ' +
        'step creates them there).', 'row_var_dsin', entry.order));
    });
    return out;
  }

  function validateTemplate(n, specs) {
    var out = [];
    var template = n.tab_shell_template;
    var spec = (specs || []).filter(function (t) {
      return t.id === template;
    })[0];

    var suggested = template ? { id: '', reason: '' } : inferredTemplate(n);
    if (suggested.id === 'SOC_PT') {
      out.push(issue(WARNING, 'tab_shell_template_soc_pt_inferred',
        'This report has a two-level SOC/PT count shape but no shell ' +
        'template selected; TLF Studio will generate it with SOC/PT ' +
        'hierarchy handling.', 'tab_shell_template'));
    } else if (suggested.id === 'AE_SOC_PT_MAXSEV') {
      out.push(issue(WARNING, 'tab_shell_template_ae_max_inferred',
        'Every count row counts Tab_AE_MaxVar within Row_Byvar groups but no ' +
        'shell template is selected; TLF Studio will generate it with the ' +
        'AE_SOC_PT_MAXSEV layout. Set Shell template explicitly.',
        'tab_shell_template'));
    } else if (suggested.id === 'DESC_PARAM_VISIT') {
      out.push(issue(WARNING, 'tab_shell_template_desc_inferred',
        'DESC_PARAM_VISIT is inferred from ' + suggested.reason +
        '; set Shell template explicitly.', 'tab_shell_template'));
    }

    if (template.indexOf('MAX') !== -1 && !text(n.tab_ae_maxvar)) {
      out.push(issue(WARNING, 'ae_maxvar_missing',
        'Shell template ' + template + ' implies maximum severity, toxicity ' +
        'or relationship logic, but AE maximum variable is blank.',
        'tab_ae_maxvar'));
    }

    if (template === 'SOC_PT' || template === 'PT_ONLY') {
      var haystack = n.rows.map(function (r) {
        return (r.row_var + ' ' + r.row_byvar).toLowerCase();
      }).join(' ');
      var found = HIERARCHY_VARS.some(function (v) {
        return haystack.indexOf(v) !== -1;
      });
      if (!found) {
        out.push(issue(WARNING, 'hierarchy_vars_missing',
          'No row uses a recognised grouping or term variable, which a ' +
          template + ' shell normally needs.', 'tab_shell_template'));
      }
    }

    if (template === 'SOC_PT') {
      var counts = n.rows.filter(function (r) {
        return r.row_summary === 'count';
      });
      if (counts.length < 2) {
        out.push(issue(WARNING, 'soc_pt_needs_two_levels',
          'A SOC/PT shell collapses the last two count blocks into one ' +
          'reporting block, so it expects at least two count rows.',
          'tab_shell_template'));
      }
    }

    if (template === 'DESC_PARAM_VISIT' && !text(n.tab_by_var)) {
      out.push(issue(WARNING, 'desc_by_var_missing',
        'A parameter/visit shell normally sets by variables such as ' +
        '"paramn paramcd param avisitn avisit".', 'tab_by_var'));
    }
    if (template === 'DESC_PARAM_VISIT') {
      var summaryDenominators = {};
      n.rows.forEach(function (row) {
        if (row.row_summary === 'summ' && row.row_var) {
          summaryDenominators[row.nbign_ord || 1] = true;
        }
      });
      if (Object.keys(summaryDenominators).length > 1) {
        out.push(issue(ERROR, 'desc_single_denominator',
          'DESC_PARAM_VISIT summary columns require one shared denominator.',
          'row_bign_where'));
      }
      var byNames = text(n.tab_by_var).toLowerCase().match(/\b[a-z_][a-z0-9_]*\b/g) || [];
      ['aperiod', 'aperiodc', 'avisitn', 'avisit'].forEach(function (name) {
        if (byNames.indexOf(name) === -1) {
          out.push(issue(ERROR, 'desc_by_var_required',
            'DESC_PARAM_VISIT requires ' + name.toUpperCase() + ' in Tab_By_Var.',
            'tab_by_var'));
        }
      });
      var pageNames = text(n.tab_page_by_var).toLowerCase().match(/\b[a-z_][a-z0-9_]*\b/g) || [];
      if (pageNames.some(function (name) { return byNames.indexOf(name) === -1; })) {
        out.push(issue(ERROR, 'desc_page_by_subset',
          'Tab_Page_By_Var must be a subset of Tab_By_Var.',
          'tab_page_by_var'));
      }
    }

    if (spec && spec.partial) {
      out.push(issue(WARNING, 'template_partial',
        'Shell template ' + template + ' is generated on a best-effort ' +
        'basis; review the output against ' +
        (spec.reference_program || 'the reference template') + '.',
        'tab_shell_template'));
    }

    return out;
  }

  function summarize(issues) {
    var errors = 0, warnings = 0;
    issues.forEach(function (i) {
      if (i.severity === ERROR) errors++;
      else if (i.severity === WARNING) warnings++;
    });
    return {
      errors: errors,
      warnings: warnings,
      status: errors ? 'error' : (warnings ? 'warning' : 'ok'),
      canGenerate: errors === 0
    };
  }

  global.TLFValidation = {
    ERROR: ERROR,
    WARNING: WARNING,
    YES_NO: YES_NO,
    SUMMARY_TYPES: SUMMARY_TYPES,
    SORT_ORDERS: SORT_ORDERS,
    TITLE_TYPES: TITLE_TYPES,
    TITLE_ALIGNMENTS: TITLE_ALIGNMENTS,
    FOOTNOTE_TYPES: FOOTNOTE_TYPES,
    PIPE_FIELDS: PIPE_FIELDS,
    INT_TAB_FIELDS: INT_TAB_FIELDS,
    INT_ROW_FIELDS: INT_ROW_FIELDS,
    text: text,
    isBlank: isBlank,
    toInt: toInt,
    rowDecimalPlaces: rowDecimalPlaces,
    toList: toList,
    trimAscii: trimAscii,
    normalizeTlfNumber: normalizeTlfNumber,
    normalizeBreakVariable: normalizeBreakVariable,
    refreshAnalysisMacroNames: refreshAnalysisMacroNames,
    normalizeReport: normalizeReport,
    isSelfGroupedList: isSelfGroupedList,
    effectiveField: effectiveField,
    buildAnalysisSpec: buildAnalysisSpec,
    parseFilter: parseFilter,
    macroReferences: macroReferences,
    whereIsIncomplete: whereIsIncomplete,
    summarizeAnalysisSpec: summarizeAnalysisSpec,
    programNameKey: programNameKey,
    validateReport: validateReport,
    inferredTemplate: inferredTemplate,
    summarize: summarize
  };
})(window);
