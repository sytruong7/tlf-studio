// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
/* Pure generation-settings helpers, shared by browser and Node. */
(function (global) {
  'use strict';
  var TABS = [
    { id: 'session-style', label: 'Session & Style', keys: ['name', 'session', 'style'] },
    { id: 'toc-paging', label: 'TOC & Paging', keys: ['toc', 'pagebreak', 'report'] },
    { id: 'data-treatment', label: 'Data & Treatment', keys: ['keys', 'treatment', 'merge', 'output'] },
    { id: 'layout-display', label: 'Layout & Display', keys: ['layout', 'display'] },
    { id: 'summary', label: 'Summary', keys: ['summary'] },
    { id: 'descriptive', label: 'Descriptive', keys: ['desc'] }
  ];
  // Label and help for every setting. The Settings dialog shows the label,
  // the help under the control and the key itself (overrides and generated
  // SAS use it). Help never names a macro prefix, so one map serves every
  // build; the dialog adds the actual default beside it.
  // tests/test_settings_labels.js fails if a default-profile key is missing.
  var FIELDS = {
    'name': { label: 'Profile name', help: 'A name for this set of settings, for your own reference. It is not written into the programs.' },
    'session.init': { label: 'Start-up statement', help: 'Statement at the top of every program. It sets up the SAS session and study paths.' },
    'session.clean_start': { label: 'Clean-up before the report', help: 'Statement run before each report, to clear WORK datasets left by an earlier program.' },
    'session.clean_end': { label: 'Clean-up after the report', help: 'Statement run at the end of each report.' },
    'session.pre_macro': { label: 'Setup program', help: 'Study setup program (macro) included before each report to prepare and bind the analysis datasets.' },
    'style.ods_style': { label: 'ODS style', help: 'ODS style template used for the RTF output.' },
    'style.body_title_opt': { label: 'Titles in body', help: '1 puts titles and footnotes in the RTF body (BODYTITLE) and numbers pages; 0 keeps them in the RTF header and footer.' },
    'style.pointsize': { label: 'Font size (pt)', help: 'Font size for the style template. Leave empty to use the style\'s own size.' },
    'style.formchar': { label: 'FORMCHAR', help: 'Box-drawing characters for OPTIONS FORMCHAR=.' },
    'toc.infile': { label: 'TOC workbook folder', help: 'Folder of the study TOC workbook, usually a macro variable set by the setup program.' },
    'toc.tocver': { label: 'TOC version', help: '2 reads TLF_TOC.xlsx (the TLF Studio layout); 1 reads the legacy TOC layout.' },
    'toc.produce_statements': { label: 'Write TITLE and FOOTNOTE statements', help: 'Y: the title macro writes TITLE and FOOTNOTE statements from the TOC. N: it only reads them.' },
    'toc.reserved_footnotes': { label: 'Reserved footnote lines', help: 'Footnote lines kept for the program and date footers; footnotes from TLF Studio are numbered after them.' },
    'toc.footnote_just': { label: 'Footnote alignment', help: 'Alignment of footnotes: l (left), c (centre) or r (right).' },
    'toc.title_guard': { label: 'Repeated TOC titles', help: 'fix prints each repeated TOC title line once and warns; warn only warns; off adds no check.' },
    'report.indent_opt': { label: 'Indent first column', help: 'Y indents the first report column (INDENTOPT of the report macro).' },
    'report.break_opt': { label: 'Break before group', help: 'Y adds a COMPUTE BEFORE break on the break variable (BREAKOPT of the report macro).' },
    'pagebreak.groupopt': { label: 'Keep groups on one page', help: 'Y keeps each group together when pages are broken (tables only).' },
    'pagebreak.reptype': { label: 'Output type for paging', help: 'Table or Listing: how the page-break macro counts lines.' },
    'keys.subject': { label: 'Subject ID variable', help: 'Variable that identifies a subject in the analysis datasets.' },
    'keys.study': { label: 'Study ID variable', help: 'Variable that identifies the study in the analysis datasets.' },
    'keys.trtn': { label: 'Treatment number variable', help: 'Numeric treatment variable used for columns and sorting.' },
    'keys.trt': { label: 'Treatment label variable', help: 'Character treatment variable that labels the columns.' },
    'treatment.total_value': { label: 'Total column code', help: 'Numeric treatment code given to the Total column.' },
    'treatment.total_label': { label: 'Total column label', help: 'Header text of the Total column.' },
    'treatment.club_value': { label: 'Combined column code', help: 'Numeric treatment code given to the combined (clubbed) column.' },
    'treatment.club_label': { label: 'Combined column label', help: 'Header text of the combined column.' },
    'merge.generic': { label: 'Merge condition (most shells)', help: 'Statement after MERGE when a report reads two datasets (a is the first dataset, b the second).' },
    'merge.desc_param_visit': { label: 'Merge condition (DESC_PARAM_VISIT)', help: 'The same statement for the parameter-by-visit descriptive shell.' },
    'output.dataset': { label: 'Output dataset', help: 'Dataset the final report data is written to, for QC.' },
    'output.keep': { label: 'Variables kept in the output dataset', help: 'KEEP list for the output dataset.' },
    'layout.span_suffix': { label: 'Spanning header suffix', help: 'RTF text added after each spanning header.' },
    'layout.box_nbsp': { label: 'Box indent (spaces)', help: 'Non-breaking spaces used to indent lines in the box (top-left) cell.' },
    'layout.label_line_extra_indent': { label: 'Extra indent under a label line', help: 'Spaces added to values listed under a label-line heading.' },
    'layout.fmt_label_indent': { label: 'Indent for formatted labels', help: 'Spaces used to indent formatted value labels.' },
    'layout.group_spacing': { label: 'Space between groups', help: 'Text added after each group label to separate groups (^n is a line break).' },
    'display.zero_tidy': { label: 'Tidy zero counts', help: 'Show a zero count as 0, without a percentage.' },
    'display.cmdecod_semicolon': { label: 'Tidy medication names', help: 'Remove the space after a semicolon in CMDECOD values.' },
    'display.event_count_format': { label: 'Event count format', help: 'How the number of events is shown; {n} is replaced by the count.' },
    'display.event_block_offset': { label: 'Event block number offset', help: 'Added to a block number to make the internal block that holds event counts.' },
    'summary.trans_vars': { label: 'Statistics shown, in order', help: 'Summary statistics shown for continuous variables, in display order.' },
    'summary.q1q3_above_range': { label: 'Show Q1, Q3 above Min, Max', help: 'When ticked, the Q1, Q3 row is placed above the Min, Max row.' },
    'summary.relabel': { label: 'Statistic labels', help: 'Match a statistic (NAME:Label) and give the label to print instead.' },
    'desc.cellwidth': { label: 'First column width', help: 'Width of the first column in the descriptive shell, unless the report sets its own.' },
    'desc.trtwidth': { label: 'Treatment column width', help: 'Width of each treatment column in the descriptive shell, unless the report sets its own.' },
    'desc.lines_per_visit': { label: 'Lines per visit', help: 'Lines one visit takes on the page; used to work out how many visits fit.' },
    'desc.max_visits_per_page': { label: 'Visits per page', help: 'Most visits placed on one page.' },
    'desc.indent_with_period': { label: 'Indent with a study period', help: 'Spaces used to indent visits when the data has a study period.' },
    'desc.indent_without_period': { label: 'Indent without a study period', help: 'Spaces used to indent visits when there is no study period.' },
    'desc.column_offset': { label: 'Column offset (in)', help: 'Reserved: not used by the generator at present.' },
    'desc.groupopt': { label: 'Keep parameters together', help: 'Y keeps each parameter together when pages are broken.' },
    'desc.by_label': { label: 'BY-group label', help: 'Label printed before each parameter in the page title, unless the report sets its own.' },
    'desc.box_with_period': { label: 'Box text with a study period', help: 'Box (top-left) cell text when the data has a study period.' },
    'desc.box_without_period': { label: 'Box text without a study period', help: 'Box cell text when there is no study period.' },
    'run.sasPath': { label: 'SAS path', help: 'The SAS command or the full path of the SAS executable that Run Programs starts.' },
    'run.sasOptions': { label: 'SAS options', help: 'Extra command-line options passed to SAS, such as -memsize 4G.' },
    'run.mode': { label: 'Run programs', help: 'Sequentially runs one program at a time; Simultaneously runs several at once.' },
    'run.maxJobs': { label: 'Simultaneous jobs', help: 'Most SAS sessions run at the same time.' },
    'run.completionSound': { label: 'Play a sound when runs and saves finish', help: 'A short sound when Run Programs or Save Study Programs ends.' }
  };
  function fieldFor(path) {
    var key = Array.isArray(path) ? path.join('.') : path;
    return Object.prototype.hasOwnProperty.call(FIELDS, key) ? FIELDS[key] : null;
  }
  // Every leaf path of a profile, with summary.relabel as one table field.
  function leafPaths(profile, prefix) {
    var out = [];
    Object.keys(profile || {}).forEach(function (key) {
      var path = prefix ? prefix + '.' + key : key;
      var value = profile[key];
      if (path !== 'summary.relabel' && value && typeof value === 'object' && !Array.isArray(value)) {
        out = out.concat(leafPaths(value, path));
      } else {
        out.push(path);
      }
    });
    return out;
  }
  function clone(value) { return JSON.parse(JSON.stringify(value)); }
  function tabsFor(profile) {
    var tabs = clone(TABS), mapped = [];
    tabs.forEach(function (tab) { mapped = mapped.concat(tab.keys); });
    var other = Object.keys(profile).filter(function (key) { return mapped.indexOf(key) < 0; });
    if (other.length) tabs.push({ id: 'other', label: 'Other', keys: other });
    return tabs;
  }
  function parts(path) { return Array.isArray(path) ? path : path.split('.'); }
  function get(profile, path) {
    return parts(path).reduce(function (value, key) {
      return value === null || value === undefined ? undefined : value[key];
    }, profile);
  }
  function set(profile, path, value) {
    var next = clone(profile), keys = parts(path), target = next;
    keys.forEach(function (key, i) {
      if (key === '__proto__' || key === 'constructor' || key === 'prototype') {
        throw new Error('Invalid setting path.');
      }
      if (i === keys.length - 1) target[key] = clone(value);
      else {
        if (!target[key] || typeof target[key] !== 'object') target[key] = {};
        target = target[key];
      }
    });
    return next;
  }
  function parseValue(defaultValue, raw) {
    if (typeof defaultValue === 'boolean') {
      if (raw && typeof raw === 'object') raw = raw.checked;
      return raw === true || raw === 'on' || raw === 'true';
    }
    if (typeof defaultValue === 'number') {
      if (String(raw).trim() === '' || !isFinite(Number(raw))) return { error: 'Enter a valid number.' };
      return Number(raw);
    }
    return raw === null || raw === undefined ? '' : String(raw);
  }
  global.TLFGenerationSettings = { TABS: TABS, FIELDS: FIELDS, fieldFor: fieldFor, leafPaths: leafPaths,
    tabsFor: tabsFor, get: get, set: set, parseValue: parseValue };
})(typeof window !== 'undefined' ? window : globalThis);
