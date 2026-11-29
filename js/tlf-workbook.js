/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — Excel interchange
 *
 * JSON is still the format TLF Studio keeps, generates from and versions. This
 * module is the two-way door to Excel, so a study can be bulk-edited in the
 * tool people already have open:
 *
 *     TLF Studio -> export .xlsx -> edit in Excel -> import -> review -> save
 *
 * The mapping is driven entirely by tlf_schema.json. Every field carries the
 * Excel column name it came from in the original TLF specification workbook,
 * so the sheets read like the spec the study team already knows rather than
 * like a dump of JSON keys. Adding a field to the schema adds a column here;
 * there is no second list to keep in step.
 *
 * Two things it deliberately does NOT do:
 *
 *   - It does not put JSON in cells. Nested arrays (rows, titles, footnotes,
 *     the dataset/population pairs) each get their own worksheet, joined back
 *     on Tab_Number. The one exception is an unrecognised value carried
 *     through from a hand-edited JSON file; see UNKNOWN COLUMNS below.
 *
 *   - It does not treat an import as trustworthy. read() returns findings
 *     alongside the reconstructed document and never throws away the study
 *     that is open — applying the result is the caller's decision.
 *
 * Blank cells are written as absent keys, not empty strings, because the JSON
 * on disk omits blank fields and a round trip should not rewrite every report.
 * ========================================================================= */
(function (global) {
  'use strict';

  var FORMAT_NAME = 'TLF Studio Excel';
  /* The interchange's own version, not the metadata schema's. Bump it when a
     sheet or column changes shape; import refuses anything newer than this
     because a future column it has never heard of would be dropped silently. */
  var FORMAT_VERSION = 1;

  var SHEETS = {
    tlfs: 'TLFs',
    rows: 'Rows',
    titles: 'Titles',
    footnotes: 'Footnotes',
    datasets: 'Datasets',
    codelists: 'Code Lists',
    study: 'Study',
    info: 'File_Info'
  };

  /* The join key. It is the study's own TLF number rather than a surrogate id,
     because that is what a statistician recognises in a spreadsheet — at the
     cost of a rename in the TLFs sheet needing the same rename in the child
     sheets, which import checks for and reports. */
  var KEY_COLUMN = 'Tab_Number';

  /* Held on the report but normalised into the Datasets sheet, so they are
     left out of the TLFs sheet to avoid two places disagreeing. */
  var DATASET_FIELDS = ['tab_datasets', 'tab_pop'];

  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  // -- helpers -------------------------------------------------------------

  function text(value) {
    if (value === null || value === undefined) return '';
    return String(value).trim();
  }

  function normalizeTlfNumber(value) {
    var validator = global.TLFValidation || {};
    if (validator.normalizeTlfNumber) return validator.normalizeTlfNumber(value);
    var original = text(value);
    var match = original.match(/^([^\d]*)(\d+(?:\.\d+)*)$/);
    if (!match) return original;
    var parts = match[2].split('.');
    return match[1] + parts.map(function (part, index) {
      if (index === 0) return part;
      return part.length === 1 ? '0' + part : part;
    }).join('.');
  }

  function pad(n) { return (n < 10 ? '0' : '') + n; }

  /** 18Aug2026 16:52 — the DATE9 form the rest of the study runs on. */
  function stamp(date) {
    var d = date || new Date();
    return pad(d.getDate()) + MONTHS[d.getMonth()] + d.getFullYear() + ' ' +
           pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  function toInt(value) {
    if (value === null || value === undefined || text(value) === '') return null;
    var n = Number(text(value));
    return isFinite(n) ? Math.trunc(n) : NaN;
  }

  function trimAscii(value) {
    if (value === null || value === undefined) return '';
    return String(value).replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  }

  function pipeList(value, keepNbsp) {
    var trim = keepNbsp ? trimAscii : text;
    if (Array.isArray(value)) {
      return value.filter(function (v) { return text(v) !== ''; }).map(trim);
    }
    if (text(value) === '') return [];
    return String(value).split('|')
      .filter(function (v) { return text(v) !== ''; }).map(trim);
  }

  function isPlainValue(value) {
    return value === null || value === undefined ||
           typeof value === 'string' || typeof value === 'number' ||
           typeof value === 'boolean';
  }

  // -- schema access -------------------------------------------------------

  function fieldsOf(schema, name) {
    return (schema && schema[name]) || [];
  }

  function tabFields(schema) {
    return fieldsOf(schema, 'tab_fields').filter(function (f) {
      return DATASET_FIELDS.indexOf(f.key) === -1;
    });
  }

  /* Width in Excel's character unit. The schema's `width` is a pixel hint for
     the row grid, so it is scaled rather than used directly. */
  function widthOf(field, fallback) {
    if (field && field.width) return Math.round(field.width / 7) + 2;
    return fallback || 14;
  }

  function columnFor(field) {
    return {
      header: field.excel,
      key: field.key,
      type: field.type,
      width: widthOf(field, field.type === 'int' ? 10 : 18),
      choices: field.choices || null
    };
  }

  /**
   * Write one field's value into a cell.
   *
   * Integers go out as numbers so Excel can sum and sort them; everything else
   * goes out as text. A value TLF Studio does not recognise — an object or an
   * array on a field that is not a pipe list, which only a hand-edited JSON
   * file produces — is JSON-encoded so it survives the trip instead of being
   * silently dropped.
   */
  function cellFor(field, value) {
    if (value === undefined || value === null) return '';
    if (field.type === 'pipe') return pipeList(value, field.key === 'tab_box').join('|');
    if (field.type === 'int') {
      var n = toInt(value);
      return (n === null || isNaN(n)) ? text(value) : n;
    }
    if (!isPlainValue(value)) return JSON.stringify(value);
    return typeof value === 'number' ? value : text(value);
  }

  /**
   * Read a cell back into the field's JSON shape.
   * Returns undefined for a blank, which the caller takes as "omit the key".
   */
  function valueFor(field, cell, findings, where) {
    var raw = field.key === 'tab_box' ? trimAscii(cell) : text(cell);
    if (raw === '') return undefined;

    if (field.type === 'pipe') {
      var list = pipeList(raw, field.key === 'tab_box');
      return list.length ? list : undefined;
    }

    if (field.type === 'int') {
      var n = toInt(raw);
      if (n === null) return undefined;
      if (isNaN(n)) {
        findings.error(where, field.excel, raw,
          'Expected a whole number.');
        return undefined;
      }
      return n;
    }

    if (field.choices && field.choices.length) {
      var match = null;
      field.choices.forEach(function (choice) {
        if (choice !== '' && choice.toLowerCase() === raw.toLowerCase()) {
          match = choice;
        }
      });
      if (match === null) {
        findings.error(where, field.excel, raw,
          'Expected ' + field.choices.filter(function (c) { return c !== ''; })
            .join(', ') + '.');
        return undefined;
      }
      /* Accept the user's casing loosely but store the schema's, so
         "SUMM" typed into Excel does not become a value nothing matches. */
      return match;
    }

    if (raw.charAt(0) === '{' || raw.charAt(0) === '[') {
      try { return JSON.parse(raw); } catch (error) { /* plain text after all */ }
    }
    return raw;
  }

  // -- findings ------------------------------------------------------------

  /**
   * Collects what is wrong with a workbook, in the terms the person editing it
   * can act on: which sheet, which Excel row, which column, and the value that
   * was there. `Rows / Excel row 18 / Row_Summary: ...`
   */
  function makeFindings() {
    var list = [];

    function push(severity, where, column, value, message) {
      var place = where || {};
      list.push({
        severity: severity,
        sheet: place.sheet || '',
        row: place.row || null,          // Excel's own row number, 1-based
        column: column || '',
        value: value === undefined ? '' : String(value),
        message: message
      });
    }

    return {
      list: list,
      error: function (where, column, value, message) {
        push('error', where, column, value, message);
      },
      warn: function (where, column, value, message) {
        push('warning', where, column, value, message);
      },
      errors: function () {
        return list.filter(function (f) { return f.severity === 'error'; });
      },
      warnings: function () {
        return list.filter(function (f) { return f.severity === 'warning'; });
      }
    };
  }

  /** "Rows / Excel row 18 / Row_Summary: Invalid value "SummaryX"." */
  function describe(finding) {
    var parts = [];
    if (finding.sheet) parts.push(finding.sheet);
    if (finding.row) parts.push('Excel row ' + finding.row);
    if (finding.column) parts.push(finding.column);
    var head = parts.join(' / ');
    var value = finding.value === '' ? '' :
      ' Found "' + finding.value + '".';
    return (head ? head + ': ' : '') + finding.message + value;
  }

  // ==========================================================================
  // JSON -> workbook
  // ==========================================================================

  function buildSheets(document, schema, options) {
    var settings = options || {};
    var reports = (document && document.reports) || [];
    var tabs = tabFields(schema);
    var rowFields = fieldsOf(schema, 'row_fields');
    var titleFields = fieldsOf(schema, 'title_fields');
    var footnoteFields = fieldsOf(schema, 'footnote_fields');

    var known = {};
    fieldsOf(schema, 'tab_fields').forEach(function (f) { known[f.key] = true; });
    known.rows = known.titles = known.footnotes = true;

    /* Anything on a report the schema has never heard of — a key added by
       hand, or a field from a newer TLF Studio — gets a column of its own so
       exporting and re-importing does not quietly delete it. */
    var extras = [];
    reports.forEach(function (report) {
      Object.keys(report || {}).forEach(function (key) {
        if (!known[key] && extras.indexOf(key) === -1) extras.push(key);
      });
    });

    // ---- TLFs ----
    var tlfColumns = [{ header: 'TLF_Order', width: 11, key: '__order' }]
      .concat(tabs.map(columnFor))
      .concat(extras.map(function (key) {
        return { header: key, key: key, type: 'text', width: 20 };
      }));

    var tlfRows = reports.map(function (report, index) {
      var line = [index + 1];
      tabs.forEach(function (field) {
        var value = field.key === 'tab_number'
          ? normalizeTlfNumber(report[field.key])
          : report[field.key];
        line.push(cellFor(field, value));
      });
      extras.forEach(function (key) {
        var value = report[key];
        line.push(isPlainValue(value) ? (value === undefined ? '' : value)
                                      : JSON.stringify(value));
      });
      return line;
    });

    // ---- child sheets, all joined on Tab_Number ----
    function childSheet(fields, listKey, orderHeader) {
      var columns = [
        { header: KEY_COLUMN, width: 20 },
        { header: orderHeader, width: 11 }
      ].concat(fields.map(columnFor));

      var rows = [];
      reports.forEach(function (report) {
        var number = normalizeTlfNumber(report.tab_number);
        (report[listKey] || []).forEach(function (record, index) {
          var line = [number, index + 1];
          fields.forEach(function (field) {
            line.push(cellFor(field, record[field.key]));
          });
          rows.push(line);
        });
      });
      return { columns: columns, rows: rows };
    }

    var rowsSheet = childSheet(rowFields, 'rows', 'Row_Order');
    var titlesSheet = childSheet(titleFields, 'titles', 'Title_Order');
    var footnotesSheet = childSheet(footnoteFields, 'footnotes',
                                    'Footnote_Order');

    /* Datasets and population filters are one table, not two lists: the nth
       filter belongs to the nth dataset. Pairing them in a sheet says that far
       better than two pipe-delimited cells do. A study that gives one filter
       for several datasets keeps exactly that — one filter on the first line
       and blanks below — because SAS reuses it, and rewriting it as a repeat
       would change what the metadata says. */
    var datasetRows = [];
    reports.forEach(function (report) {
      var number = normalizeTlfNumber(report.tab_number);
      var datasets = pipeList(report.tab_datasets);
      var pops = pipeList(report.tab_pop);
      var count = Math.max(datasets.length, pops.length);
      for (var i = 0; i < count; i++) {
        datasetRows.push([number, i + 1, datasets[i] || '', pops[i] || '']);
      }
    });

    // ---- Code Lists: a reference, never read back ----
    var codeRows = [];
    function addCodes(sheetName, fields) {
      fields.forEach(function (field) {
        if (!field.choices || !field.choices.length) return;
        field.choices.forEach(function (choice) {
          if (choice === '') return;
          codeRows.push([sheetName, field.excel, field.label || '', choice,
                         field.help || '']);
        });
      });
    }
    addCodes(SHEETS.tlfs, fieldsOf(schema, 'tab_fields'));
    addCodes(SHEETS.rows, rowFields);
    addCodes(SHEETS.titles, titleFields);
    addCodes(SHEETS.footnotes, footnoteFields);

    // ---- Study: document-level metadata, including anything unrecognised ----
    var studyRows = [];
    var handled = { reports: true };
    [['version', 'Metadata version'], ['source', 'Source'],
     ['project_id', 'Project']].forEach(function (pair) {
      handled[pair[0]] = true;
      if (document[pair[0]] !== undefined) {
        studyRows.push([pair[0], document[pair[0]], pair[1]]);
      }
    });
    Object.keys(document || {}).forEach(function (key) {
      if (handled[key]) return;
      var value = document[key];
      studyRows.push([key, isPlainValue(value) ? value : JSON.stringify(value),
        'Carried through from the TLF Studio file so nothing is lost on ' +
        're-import.']);
    });

    // ---- File_Info ----
    var counts = { rows: 0, titles: 0, footnotes: 0 };
    reports.forEach(function (report) {
      counts.rows += (report.rows || []).length;
      counts.titles += (report.titles || []).length;
      counts.footnotes += (report.footnotes || []).length;
    });

    var infoRows = [
      ['File Format', FORMAT_NAME],
      ['Export Scope', settings.exportScope || 'all'],
      ['Format Version', FORMAT_VERSION],
      ['Schema Version', (schema && schema.version) || ''],
      ['TLF Studio Version', settings.appVersion || ''],
      ['Study', text(document.project_id) || '(none)'],
      ['TLF Count', reports.length],
      ['Row Count', counts.rows],
      ['Title Count', counts.titles],
      ['Footnote Count', counts.footnotes],
      ['Exported', stamp(settings.now)],
      ['Key Column', KEY_COLUMN]
    ];

    return [
      {
        name: SHEETS.tlfs, columns: tlfColumns, rows: tlfRows
      },
      {
        name: SHEETS.rows, columns: rowsSheet.columns, rows: rowsSheet.rows
      },
      {
        name: SHEETS.titles, columns: titlesSheet.columns,
        rows: titlesSheet.rows
      },
      {
        name: SHEETS.footnotes, columns: footnotesSheet.columns,
        rows: footnotesSheet.rows
      },
      {
        name: SHEETS.datasets,
        columns: [
          { header: KEY_COLUMN, width: 20 },
          { header: 'Dataset_Order', width: 13 },
          { header: 'Tab_Datasets', width: 16 },
          { header: 'Tab_Pop', width: 46 }
        ],
        rows: datasetRows
      },
      {
        name: SHEETS.codelists,
        columns: [
          { header: 'Sheet', width: 12 },
          { header: 'Column', width: 22 },
          { header: 'Field', width: 24 },
          { header: 'Allowed Value', width: 20 },
          { header: 'Notes', width: 52 }
        ],
        rows: codeRows
      },
      {
        name: SHEETS.study,
        columns: [
          { header: 'Property', width: 20 },
          { header: 'Value', width: 34 },
          { header: 'Notes', width: 52 }
        ],
        rows: studyRows
      },
      {
        name: SHEETS.info,
        columns: [
          { header: 'Property', width: 22 },
          { header: 'Value', width: 34 }
        ],
        rows: infoRows,
        autofilter: false
      }
    ];
  }

  /** Build the .xlsx bytes for a TLF Studio document. */
  function write(document, schema, options) {
    return global.TLFExcel.write(buildSheets(document, schema, options));
  }

  // ==========================================================================
  // Workbook -> JSON
  // ==========================================================================

  /* Sheet lookup is case- and space-insensitive: Excel users rename "File_Info"
     to "File Info" without meaning anything by it. */
  function findSheet(book, name) {
    var wanted = name.toLowerCase().replace(/[\s_]+/g, '');
    var found = null;
    book.names.forEach(function (actual) {
      if (actual.toLowerCase().replace(/[\s_]+/g, '') === wanted && !found) {
        found = actual;
      }
    });
    return found;
  }

  function headerIndex(headerRow) {
    var index = {};
    (headerRow || []).forEach(function (cell, position) {
      var key = text(cell).toLowerCase();
      if (key && index[key] === undefined) index[key] = position;
    });
    return index;
  }

  function isEmptyRow(row) {
    if (!row || !row.length) return true;
    for (var i = 0; i < row.length; i++) {
      if (text(row[i]) !== '') return false;
    }
    return true;
  }

  /**
   * Rebuild a record with its keys in schema order.
   *
   * JSON objects do not care about key order but Git diffs do, and version
   * history is the reason this tool exists. Reading a workbook naturally
   * produces keys in whatever order the sheets were visited — datasets last,
   * because the Datasets sheet is read after the TLFs sheet — which would
   * make a two-cell edit show up as a rewrite of every report. Emitting in
   * schema order, with `order` first and the child lists last, reproduces
   * exactly the layout TLF Studio writes, so the diff of an import is the
   * edits and nothing else.
   */
  function canonical(report, schema) {
    var out = {};
    var taken = {};

    function take(key) {
      if (report[key] !== undefined) out[key] = report[key];
      taken[key] = true;
    }

    fieldsOf(schema, 'tab_fields').forEach(function (field) {
      take(field.key);
    });

    Object.keys(report).forEach(function (key) {
      if (taken[key] || key === 'rows' || key === 'titles' ||
          key === 'footnotes') return;
      out[key] = report[key];
    });

    function orderedList(listKey, fieldGroup) {
      if (!report[listKey]) return;
      var fields = fieldsOf(schema, fieldGroup);
      out[listKey] = report[listKey].map(function (record) {
        var line = {};
        if (record.order !== undefined) line.order = record.order;
        fields.forEach(function (field) {
          if (record[field.key] !== undefined) line[field.key] = record[field.key];
        });
        Object.keys(record).forEach(function (key) {
          if (line[key] === undefined && record[key] !== undefined) {
            line[key] = record[key];
          }
        });
        return line;
      });
    }

    orderedList('titles', 'title_fields');
    orderedList('footnotes', 'footnote_fields');
    orderedList('rows', 'row_fields');
    return out;
  }

  /**
   * Read a workbook back into a TLF Studio document.
   *
   * @param  {ArrayBuffer|Uint8Array} data
   * @param  {Object} schema    tlf_schema.json
   * @param  {Object} current   the document open in the editor, used only to
   *                            keep document-level keys the workbook does not
   *                            carry
   * @return {Object} { ok, document, findings, counts, info }
   */
  function read(data, schema, current) {
    var findings = makeFindings();
    var book = global.TLFExcel.read(data);

    // ---- File_Info: is this even one of ours? ----
    var infoName = findSheet(book, SHEETS.info);
    var info = {};
    if (infoName) {
      (book.sheets[infoName] || []).slice(1).forEach(function (line) {
        var key = text(line[0]);
        if (key) info[key.toLowerCase()] = text(line[1]);
      });
    }

    var format = info['file format'];
    if (!infoName || !format) {
      findings.error({ sheet: SHEETS.info }, 'File Format', '',
        'This workbook has no File_Info sheet, so it is not a TLF Studio ' +
        'export. Export a copy first, edit that, and import it back.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }
    if (format.toLowerCase() !== FORMAT_NAME.toLowerCase()) {
      findings.error({ sheet: SHEETS.info }, 'File Format', format,
        'Expected ' + FORMAT_NAME + '.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }

    var formatVersion = toInt(info['format version']);
    if (formatVersion !== null && !isNaN(formatVersion) &&
        formatVersion > FORMAT_VERSION) {
      findings.error({ sheet: SHEETS.info }, 'Format Version',
        info['format version'],
        'This workbook came from a newer TLF Studio (format ' +
        formatVersion + '; this one reads up to ' + FORMAT_VERSION +
        '). Importing it could drop columns this version does not know about.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }

    var schemaVersion = toInt(info['schema version']);
    var currentSchema = toInt(schema && schema.version);
    if (schemaVersion !== null && !isNaN(schemaVersion) &&
        currentSchema !== null && schemaVersion > currentSchema) {
      findings.error({ sheet: SHEETS.info }, 'Schema Version',
        info['schema version'],
        'The workbook was exported against metadata schema ' + schemaVersion +
        '; this TLF Studio understands ' + currentSchema + '.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }

    // ---- TLFs ----
    var tlfName = findSheet(book, SHEETS.tlfs);
    if (!tlfName) {
      findings.error({ sheet: SHEETS.tlfs }, '', '',
        'The workbook has no ' + SHEETS.tlfs + ' sheet, so there is nothing ' +
        'to import.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }

    var tabs = tabFields(schema);
    var tlfSheet = book.sheets[tlfName] || [];
    var tlfHeader = headerIndex(tlfSheet[0]);

    if (tlfHeader[KEY_COLUMN.toLowerCase()] === undefined) {
      findings.error({ sheet: tlfName, row: 1 }, KEY_COLUMN, '',
        'The key column is missing, so rows, titles and footnotes cannot be ' +
        'matched to their TLF.');
      return { ok: false, findings: findings, document: null, counts: null,
               info: info };
    }

    tabs.forEach(function (field) {
      if (field.required && tlfHeader[field.excel.toLowerCase()] === undefined) {
        findings.error({ sheet: tlfName, row: 1 }, field.excel, '',
          'A required column is missing from the sheet.');
      }
    });

    /* Columns nobody recognises are kept, not dropped: they are how a
       hand-added key survives the round trip. They are reported so a typo in
       a column name does not look like it worked. */
    var extraColumns = [];
    var claimed = {};
    claimed[KEY_COLUMN.toLowerCase()] = true;
    claimed.tlf_order = true;
    tabs.forEach(function (f) { claimed[f.excel.toLowerCase()] = true; });
    DATASET_FIELDS.forEach(function (key) {
      var field = null;
      fieldsOf(schema, 'tab_fields').forEach(function (f) {
        if (f.key === key) field = f;
      });
      if (field) claimed[field.excel.toLowerCase()] = true;
    });
    (tlfSheet[0] || []).forEach(function (cell, position) {
      var header = text(cell);
      if (!header || claimed[header.toLowerCase()]) return;
      extraColumns.push({ header: header, position: position });
    });

    var reports = [];
    var byNumber = {};
    var duplicates = {};

    for (var r = 1; r < tlfSheet.length; r++) {
      var line = tlfSheet[r] || [];
      if (isEmptyRow(line)) continue;
      var where = { sheet: tlfName, row: r + 1 };

      var number = normalizeTlfNumber(line[tlfHeader[KEY_COLUMN.toLowerCase()]]);
      if (!number) {
        findings.error(where, KEY_COLUMN, '',
          'Every TLF needs a number; this line has none.');
        continue;
      }
      if (byNumber[number.toLowerCase()]) {
        if (!duplicates[number.toLowerCase()]) {
          findings.error(where, KEY_COLUMN, number,
            'Duplicate TLF number — rows and titles could not be matched to ' +
            'one of them.');
          duplicates[number.toLowerCase()] = true;
        }
        continue;
      }

      var report = { tab_number: number };
      tabs.forEach(function (field) {
        if (field.key === 'tab_number') return;
        var at = tlfHeader[field.excel.toLowerCase()];
        if (at === undefined) return;
        var value = valueFor(field, line[at], findings, where);
        if (value !== undefined) report[field.key] = value;
      });

      extraColumns.forEach(function (column) {
        var raw = text(line[column.position]);
        if (raw === '') return;
        if (raw.charAt(0) === '{' || raw.charAt(0) === '[') {
          try { report[column.header] = JSON.parse(raw); return; }
          catch (error) { /* keep it as text */ }
        }
        report[column.header] = raw;
      });

      report.rows = [];
      report.titles = [];
      report.footnotes = [];
      reports.push(report);
      byNumber[number.toLowerCase()] = report;
    }

    if (!reports.length) {
      findings.error({ sheet: tlfName }, '', '',
        'The ' + SHEETS.tlfs + ' sheet has no TLFs in it.');
    }

    // ---- child sheets ----
    function readChild(sheetKey, fields, listKey, orderColumn) {
      var name = findSheet(book, SHEETS[sheetKey]);
      if (!name) {
        /* Rows are the substance of a TLF spec, so a missing Rows sheet is an
           error. A study can legitimately have no titles or footnotes. */
        if (listKey === 'rows') {
          findings.error({ sheet: SHEETS[sheetKey] }, '', '',
            'The workbook has no ' + SHEETS[sheetKey] + ' sheet.');
        }
        return;
      }

      var sheet = book.sheets[name] || [];
      var header = headerIndex(sheet[0]);
      if (header[KEY_COLUMN.toLowerCase()] === undefined) {
        findings.error({ sheet: name, row: 1 }, KEY_COLUMN, '',
          'Without the key column these records cannot be matched to a TLF.');
        return;
      }

      var pending = [];
      for (var i = 1; i < sheet.length; i++) {
        var line = sheet[i] || [];
        if (isEmptyRow(line)) continue;
        var where = { sheet: name, row: i + 1 };
        var number = normalizeTlfNumber(line[header[KEY_COLUMN.toLowerCase()]]);

        if (!number) {
          findings.error(where, KEY_COLUMN, '',
            'This line has no TLF number, so there is nothing to attach it to.');
          continue;
        }
        var owner = byNumber[number.toLowerCase()];
        if (!owner) {
          findings.error(where, KEY_COLUMN, number,
            'No TLF with this number exists on the ' + SHEETS.tlfs + ' sheet.');
          continue;
        }

        var record = {};
        fields.forEach(function (field) {
          var at = header[field.excel.toLowerCase()];
          if (at === undefined) return;
          var value = valueFor(field, line[at], findings, where);
          if (value !== undefined) record[field.key] = value;
        });

        var orderAt = header[orderColumn.toLowerCase()];
        var order = orderAt === undefined ? null : toInt(line[orderAt]);
        if (order !== null && isNaN(order)) {
          findings.error(where, orderColumn, text(line[orderAt]),
            'Expected a whole number.');
          order = null;
        }

        pending.push({ owner: owner, order: order, record: record,
                       seen: pending.length });
      }

      /* Sort by the order column so inserting "1.5" in Excel does what the
         person meant, and fall back to sheet order where it is blank. */
      pending.sort(function (a, b) {
        var ao = a.order === null ? Infinity : a.order;
        var bo = b.order === null ? Infinity : b.order;
        if (ao !== bo) return ao - bo;
        return a.seen - b.seen;
      });
      pending.forEach(function (item) {
        item.record.order = item.owner[listKey].length + 1;
        item.owner[listKey].push(item.record);
      });
    }

    readChild('rows', fieldsOf(schema, 'row_fields'), 'rows', 'Row_Order');
    readChild('titles', fieldsOf(schema, 'title_fields'), 'titles',
              'Title_Order');
    readChild('footnotes', fieldsOf(schema, 'footnote_fields'), 'footnotes',
              'Footnote_Order');

    // ---- Datasets ----
    var datasetName = findSheet(book, SHEETS.datasets);
    if (datasetName) {
      var dsSheet = book.sheets[datasetName] || [];
      var dsHeader = headerIndex(dsSheet[0]);
      var keyAt = dsHeader[KEY_COLUMN.toLowerCase()];
      var nameAt = dsHeader['tab_datasets'];
      var popAt = dsHeader['tab_pop'];

      if (keyAt === undefined) {
        findings.error({ sheet: datasetName, row: 1 }, KEY_COLUMN, '',
          'Without the key column these datasets cannot be matched to a TLF.');
      } else if (nameAt === undefined && popAt === undefined) {
        findings.error({ sheet: datasetName, row: 1 }, 'Tab_Datasets', '',
          'Neither Tab_Datasets nor Tab_Pop is on this sheet.');
      } else {
        var gathered = {};
        for (var d = 1; d < dsSheet.length; d++) {
          var dsLine = dsSheet[d] || [];
          if (isEmptyRow(dsLine)) continue;
          var dsWhere = { sheet: datasetName, row: d + 1 };
          var dsNumber = normalizeTlfNumber(dsLine[keyAt]);
          if (!dsNumber) {
            findings.error(dsWhere, KEY_COLUMN, '',
              'This line has no TLF number, so there is nothing to attach ' +
              'it to.');
            continue;
          }
          if (!byNumber[dsNumber.toLowerCase()]) {
            findings.error(dsWhere, KEY_COLUMN, dsNumber,
              'No TLF with this number exists on the ' + SHEETS.tlfs +
              ' sheet.');
            continue;
          }
          var bucket = gathered[dsNumber.toLowerCase()] ||
                       (gathered[dsNumber.toLowerCase()] =
                         { datasets: [], pops: [] });
          var dsValue = nameAt === undefined ? '' : text(dsLine[nameAt]);
          var popValue = popAt === undefined ? '' : text(dsLine[popAt]);
          if (dsValue) bucket.datasets.push(dsValue);
          if (popValue) bucket.pops.push(popValue);
        }
        Object.keys(gathered).forEach(function (key) {
          var report = byNumber[key];
          if (gathered[key].datasets.length) {
            report.tab_datasets = gathered[key].datasets;
          }
          if (gathered[key].pops.length) {
            report.tab_pop = gathered[key].pops;
          }
        });
      }
    } else {
      findings.warn({ sheet: SHEETS.datasets }, '', '',
        'No Datasets sheet, so input datasets and population filters were ' +
        'left as they are in the study that is open.');
      reports.forEach(function (report) {
        var existing = byNumber[normalizeTlfNumber(report.tab_number).toLowerCase()];
        var previous = null;
        ((current && current.reports) || []).forEach(function (old) {
          if (normalizeTlfNumber(old.tab_number).toLowerCase() ===
              normalizeTlfNumber(report.tab_number).toLowerCase()) previous = old;
        });
        if (previous && existing) {
          if (previous.tab_datasets) existing.tab_datasets = previous.tab_datasets;
          if (previous.tab_pop) existing.tab_pop = previous.tab_pop;
        }
      });
    }

    // ---- Study ----
    var document = { version: (schema && schema.version) || 1 };
    var studyName = findSheet(book, SHEETS.study);
    if (studyName) {
      (book.sheets[studyName] || []).slice(1).forEach(function (line) {
        var key = text(line[0]);
        if (!key) return;
        var value = line[1];
        if (text(value) === '') return;
        var raw = text(value);
        if (raw.charAt(0) === '{' || raw.charAt(0) === '[') {
          try { document[key] = JSON.parse(raw); return; }
          catch (error) { /* keep it as text */ }
        }
        document[key] = (key === 'version') ? (toInt(raw) || raw) : raw;
      });
    } else if (current) {
      Object.keys(current).forEach(function (key) {
        if (key !== 'reports') document[key] = current[key];
      });
    }

    /* Empty lists are dropped so the imported JSON matches what TLF Studio
       writes: absent rather than [] when there is nothing. */
    reports.forEach(function (report) {
      ['rows', 'titles', 'footnotes'].forEach(function (key) {
        if (!report[key].length) delete report[key];
      });
    });

    /* Same reasoning as canonical(): reports sits where TLF Studio writes it,
       after the study-level scalars and before anything carried through, so
       an import does not reshuffle the top of the file. */
    var ordered = {};
    ['version', 'source', 'project_id'].forEach(function (key) {
      if (document[key] !== undefined) ordered[key] = document[key];
    });
    ordered.reports = reports.map(function (report) {
      return canonical(report, schema);
    });
    Object.keys(document).forEach(function (key) {
      if (ordered[key] === undefined) ordered[key] = document[key];
    });
    document = ordered;

    var counts = { reports: reports.length, rows: 0, titles: 0, footnotes: 0 };
    reports.forEach(function (report) {
      counts.rows += (report.rows || []).length;
      counts.titles += (report.titles || []).length;
      counts.footnotes += (report.footnotes || []).length;
    });

    return {
      ok: findings.errors().length === 0,
      document: document,
      findings: findings,
      counts: counts,
      info: info
    };
  }

  // ==========================================================================
  // What the import would change
  // ==========================================================================

  /* Key order is an accident of how a record was built — the JSON on disk
     keeps the order the study was first imported in, while a record rebuilt
     from a worksheet follows the schema's column order. Sorting keys before
     comparing is what stops an unedited workbook from reporting every row as
     changed. */
  function stable(value) {
    if (value === undefined) return 'null';
    return JSON.stringify(value, function (key, entry) {
      if (!entry || typeof entry !== 'object' || Array.isArray(entry)) {
        return entry;
      }
      var sorted = {};
      Object.keys(entry).sort().forEach(function (name) {
        sorted[name] = entry[name];
      });
      return sorted;
    });
  }

  /**
   * Compare an incoming document with the one that is open, in the terms the
   * preview dialog reports: how many TLFs and rows are added, changed or gone.
   * Comparison is on the normalised view so that a field the schema defaults
   * does not read as a change when the user never touched it.
   */
  function diff(current, incoming, normalize) {
    var norm = normalize || function (report) { return report; };
    var before = {};
    var order = [];

    ((current && current.reports) || []).forEach(function (report) {
      var key = normalizeTlfNumber(report.tab_number).toLowerCase();
      before[key] = report;
      order.push(key);
    });

    var summary = {
      added: [], removed: [], changed: [],
      rowsAdded: 0, rowsRemoved: 0, rowsChanged: 0,
      titlesChanged: 0, footnotesChanged: 0,
      total: (incoming.reports || []).length
    };

    var seen = {};
    (incoming.reports || []).forEach(function (report) {
      var key = normalizeTlfNumber(report.tab_number).toLowerCase();
      seen[key] = true;
      var previous = before[key];

      if (!previous) {
        summary.added.push(normalizeTlfNumber(report.tab_number));
        summary.rowsAdded += (report.rows || []).length;
        return;
      }

      var a = norm(previous);
      var b = norm(report);
      var fieldsChanged = [];

      Object.keys(a).concat(Object.keys(b)).forEach(function (field) {
        if (field === 'rows' || field === 'titles' || field === 'footnotes') {
          return;
        }
        if (fieldsChanged.indexOf(field) !== -1) return;
        if (stable(a[field]) !== stable(b[field])) fieldsChanged.push(field);
      });

      var rowsBefore = a.rows || [];
      var rowsAfter = b.rows || [];
      var changedRows = 0;
      var shared = Math.min(rowsBefore.length, rowsAfter.length);
      for (var i = 0; i < shared; i++) {
        if (stable(rowsBefore[i]) !== stable(rowsAfter[i])) changedRows++;
      }
      var addedRows = Math.max(rowsAfter.length - rowsBefore.length, 0);
      var removedRows = Math.max(rowsBefore.length - rowsAfter.length, 0);

      var titlesDiffer = stable(a.titles) !== stable(b.titles);
      var footnotesDiffer = stable(a.footnotes) !== stable(b.footnotes);

      summary.rowsAdded += addedRows;
      summary.rowsRemoved += removedRows;
      summary.rowsChanged += changedRows;
      if (titlesDiffer) summary.titlesChanged++;
      if (footnotesDiffer) summary.footnotesChanged++;

      if (fieldsChanged.length || changedRows || addedRows || removedRows ||
          titlesDiffer || footnotesDiffer) {
        summary.changed.push({
          number: normalizeTlfNumber(report.tab_number),
          fields: fieldsChanged,
          rowsChanged: changedRows,
          rowsAdded: addedRows,
          rowsRemoved: removedRows,
          titles: titlesDiffer,
          footnotes: footnotesDiffer
        });
      }
    });

    order.forEach(function (key) {
      if (!seen[key]) summary.removed.push(normalizeTlfNumber(before[key].tab_number));
    });

    return summary;
  }

  global.TLFWorkbook = {
    FORMAT_NAME: FORMAT_NAME,
    FORMAT_VERSION: FORMAT_VERSION,
    SHEETS: SHEETS,
    KEY_COLUMN: KEY_COLUMN,
    write: write,
    buildSheets: buildSheets,
    read: read,
    diff: diff,
    describe: describe,
    stamp: stamp
  };
})(typeof window !== 'undefined' ? window : this);
