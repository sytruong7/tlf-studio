/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio -> CDISC ARS JSON export adapter
 *
 * This is deliberately an export adapter, not a replacement storage model.
 * TLF Studio does not currently capture enough metadata to create true ARS
 * Analysis objects without inventing reason, purpose, or methodId, so row-level
 * specifications are preserved as programming-code parameters instead.
 * ========================================================================= */
(function (global) {
  'use strict';

  var VALID_TABS = true;

  function text(value) {
    if (value === null || value === undefined) return '';
    if (Array.isArray(value)) return value.map(text).filter(Boolean).join(' | ');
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

  function reportNumber(report) {
    return normalizeTlfNumber(report && report.tab_number);
  }

  function clone(value) {
    return JSON.parse(JSON.stringify(value || {}));
  }

  function idPart(value, fallback) {
    var out = text(value).toUpperCase()
      .replace(/\.[A-Z0-9]+$/i, '')
      .replace(/[^A-Z0-9]+/g, '_')
      .replace(/^_+|_+$/g, '');
    return out || fallback || 'ITEM';
  }

  function programBase(report, index) {
    return idPart(report.tab_program_name || reportNumber(report),
      'TLF_' + String(index + 1));
  }

  function ordered(list) {
    return (list || []).slice().sort(function (a, b) {
      return (Number(a.order) || 0) - (Number(b.order) || 0);
    });
  }

  function valueArray(value) {
    if (value === null || value === undefined) return [];
    if (Array.isArray(value)) return value.map(text).filter(function (item) {
      return item !== '';
    });
    var single = text(value);
    return single ? [single] : [];
  }

  function addParam(params, name, value, description) {
    var values = valueArray(value);
    if (!values.length) return;
    if (values.length === 1) {
      var param = {
        name: name,
        value: [values[0]]
      };
      if (description) param.description = description;
      params.push(param);
      return;
    }
    values.forEach(function (item, index) {
      var param = {
        name: name + '.' + String(index + 1),
        value: [item]
      };
      if (description) param.description = description;
      params.push(param);
    });
  }

  function addReportParams(params, report) {
    Object.keys(report || {}).sort().forEach(function (key) {
      if (key === 'rows' || key === 'titles' || key === 'footnotes') return;
      addParam(params, 'tlfStudio.' + key,
        key === 'tab_number' ? reportNumber(report) : report[key]);
    });

    ordered(report.titles).forEach(function (title, index) {
      Object.keys(title || {}).sort().forEach(function (key) {
        addParam(params, 'tlfStudio.title.' + (index + 1) + '.' + key,
          title[key]);
      });
    });

    ordered(report.footnotes).forEach(function (footnote, index) {
      Object.keys(footnote || {}).sort().forEach(function (key) {
        addParam(params, 'tlfStudio.footnote.' + (index + 1) + '.' + key,
          footnote[key]);
      });
    });

    ordered(report.rows).forEach(function (row, index) {
      var order = Number(row.order) || (index + 1);
      Object.keys(row || {}).sort().forEach(function (key) {
        addParam(params, 'tlfStudio.row.' + order + '.' + key, row[key]);
      });
    });
  }

  function warningForWhere(report, row, order) {
    var field = text(row.row_where) ? 'row_where' : 'row_bign_where';
    var where = text(row.row_where || row.row_bign_where);
    if (!where) return null;
    if (/[A-Za-z_][A-Za-z0-9_]*\s*\(/.test(where)) {
      return {
        tlfNumber: reportNumber(report),
        programName: text(report.tab_program_name),
        field: field,
        reason: 'Contains a SAS function and cannot be safely converted to a structured ARS WhereClause.',
        value: where,
        parameter: 'tlfStudio.row.' + order + '.' + field,
        message: 'Warning: ' + field + ' for ' +
          (reportNumber(report) || text(report.tab_program_name) || 'a TLF') +
          ' contains a SAS function (' + where + ') and was preserved as ' +
          'tlfStudio.row.' + order + '.' + field + ' rather than converted to a ' +
          'structured ARS WhereClause.'
      };
    }
    return null;
  }

  function displaySection(sectionType, base, name, lines) {
    var clean = lines.filter(function (line) { return text(line.value); });
    if (!clean.length) return null;
    return {
      sectionType: sectionType,
      orderedSubSections: clean.map(function (line, index) {
        return {
          order: index + 1,
          subSection: {
            id: 'TXT_' + base + '_' + name + '_' + String(index + 1),
            text: text(line.value)
          }
        };
      })
    };
  }

  function uniqueLines(lines) {
    var seen = Object.create(null);
    return lines.filter(function (line) {
      var key = String(line.value || '').trim().replace(/\s+/g, ' ').toLowerCase();
      if (!key || seen[key]) return false;
      seen[key] = true;
      return true;
    });
  }

  function displayFor(report, index) {
    var base = programBase(report, index);
    var titleLines = uniqueLines(ordered(report.titles).map(function (title) {
      return { value: title.title_text };
    }));
    var footLines = uniqueLines(ordered(report.footnotes).map(function (footnote) {
      return { value: footnote.footnote_text };
    }));
    var sections = [];
    var header = displaySection('Header', base, 'HEADER', [
      { value: report.tab_span_header }
    ]);
    var rowHeader = displaySection('Rowlabel Header', base, 'ROWLABEL_HEADER',
      valueArray(report.tab_box).map(function (value) {
        return { value: value };
      }));
    var titles = displaySection('Title', base, 'TITLE', titleLines);
    var footnotes = displaySection('Footnote', base, 'FOOTNOTE', footLines);
    [header, titles, rowHeader, footnotes].forEach(function (section) {
      if (section) sections.push(section);
    });
    return {
      order: 1,
      display: {
        id: 'DSP_' + base + '_01',
        version: 1,
        name: reportNumber(report) || text(report.tab_program_name) ||
          ('TLF ' + String(index + 1)),
        label: reportNumber(report) || text(report.tab_program_name) ||
          ('TLF ' + String(index + 1)),
        displayTitle: titleLines.map(function (line) {
          return text(line.value);
        }).filter(Boolean).join(' ') || reportNumber(report) ||
          text(report.tab_program_name),
        displaySections: sections
      }
    };
  }

  function outputFor(report, index, warnings) {
    var base = programBase(report, index);
    var program = text(report.tab_program_name);
    var docId = 'DOC_' + base;
    var params = [];
    addReportParams(params, report);
    addParam(params, 'tlfStudio.export.note',
      'TLF Studio rows are preserved as programming-code parameters. Full ARS Analysis objects are not emitted because reason, purpose, and methodId are not available in the current metadata.');
    ordered(report.rows).forEach(function (row, rowIndex) {
      var order = Number(row.order) || (rowIndex + 1);
      var warning = warningForWhere(report, row, order);
      if (warning) warnings.push(warning);
    });
    return {
      referenceDocument: program ? {
        id: docId,
        name: program,
        label: program,
        location: 'generated/' + program,
        description: 'SAS program referenced by TLF Studio metadata.'
      } : null,
      output: {
        id: 'OUT_' + base,
        version: 1,
        name: reportNumber(report) || program || ('TLF ' + String(index + 1)),
        label: reportNumber(report) || program || ('TLF ' + String(index + 1)),
        description: program ? 'TLF Studio output for ' + program : '',
        displays: [displayFor(report, index)],
        programmingCode: {
          context: 'SAS',
          documentRef: program ? { referenceDocumentId: docId } : undefined,
          parameters: params
        }
      }
    };
  }

  function convert(metadata, options) {
    var doc = clone(metadata);
    var opts = options || {};
    var reports = doc.reports || [];
    var project = text(opts.project || doc.project_id);
    var projectId = idPart(project || 'TLF_STUDIO', 'TLF_STUDIO');
    var warnings = [];
    var referenceDocuments = [];
    var outputs = [];
    var listItems = [];

    reports.forEach(function (report, index) {
      var mapped = outputFor(report, index, warnings);
      if (mapped.referenceDocument) referenceDocuments.push(mapped.referenceDocument);
      outputs.push(mapped.output);
      listItems.push({
        level: 1,
        order: index + 1,
        name: reportNumber(report) || mapped.output.name || mapped.output.id,
        outputId: mapped.output.id,
        label: mapped.output.label
      });
    });

    var event = {
      id: 'RE_' + projectId,
      version: 1,
      name: project || 'TLF Studio Reporting Event',
      label: project || 'TLF Studio Reporting Event',
      description: 'CDISC ARS ReportingEvent exported from TLF Studio metadata.',
      mainListOfContents: {
        name: 'Main List of Contents',
        contentsList: {
          listItems: listItems
        }
      },
      referenceDocuments: referenceDocuments,
      outputs: outputs
    };

    return {
      object: event,
      warnings: warnings
    };
  }

  function pointerToPath(pointer) {
    if (!pointer) return '$';
    return '$' + pointer.split('/').slice(1).map(function (part) {
      part = part.replace(/~1/g, '/').replace(/~0/g, '~');
      return /^\d+$/.test(part) ? '[' + part + ']' : '.' + part;
    }).join('');
  }

  function normalizeSchemaError(error) {
    return {
      path: pointerToPath(error.instancePath || error.dataPath || ''),
      rule: error.keyword || 'schema',
      message: error.message || 'Schema validation failed.'
    };
  }

  function validateAgainstSchema(reportingEvent, schema) {
    if (!schema) return [];
    if (!global.Ajv) {
      return [{
        path: '$',
        rule: 'validator',
        message: 'Draft JSON Schema validator did not load.'
      }];
    }
    var ajv = new global.Ajv({ allErrors: true, strict: false });
    var validate = ajv.compile(schema);
    if (validate(reportingEvent)) return [];
    return (validate.errors || []).map(normalizeSchemaError);
  }

  function sanityValidate(reportingEvent) {
    var errors = [];
    function need(condition, path, message) {
      if (!condition) errors.push({ path: path, message: message });
    }
    need(reportingEvent && typeof reportingEvent === 'object', '$',
      'ReportingEvent must be an object.');
    if (!reportingEvent || typeof reportingEvent !== 'object') return errors;
    ['id', 'name'].forEach(function (key) {
      need(text(reportingEvent[key]), '$.' + key, key + ' is required.');
    });
    need(reportingEvent.mainListOfContents,
      '$.mainListOfContents', 'mainListOfContents is required.');
    need(Array.isArray(reportingEvent.outputs), '$.outputs',
      'outputs must be an array.');
    (reportingEvent.outputs || []).forEach(function (output, index) {
      var path = '$.outputs[' + index + ']';
      ['id', 'name', 'label'].forEach(function (key) {
        need(text(output[key]), path + '.' + key, key + ' is required.');
      });
      need(Array.isArray(output.displays), path + '.displays',
        'displays must be an array.');
      need(output.programmingCode && output.programmingCode.context,
        path + '.programmingCode.context',
        'programmingCode.context is required.');
      need(output.programmingCode &&
        Array.isArray(output.programmingCode.parameters),
        path + '.programmingCode.parameters',
        'programmingCode.parameters must be an array.');
    });
    var items = reportingEvent.mainListOfContents &&
      reportingEvent.mainListOfContents.contentsList &&
      reportingEvent.mainListOfContents.contentsList.listItems;
    need(Array.isArray(items),
      '$.mainListOfContents.contentsList.listItems',
      'main list of contents must contain listItems.');
    (items || []).forEach(function (item, index) {
      var path = '$.mainListOfContents.contentsList.listItems[' + index + ']';
      need(Number(item.level) >= 1, path + '.level',
        'level is required and must be at least 1.');
      need(Number(item.order) >= 1, path + '.order',
        'order is required and must be at least 1.');
      need(text(item.name), path + '.name', 'name is required.');
      need(text(item.outputId), path + '.outputId', 'outputId is required.');
    });
    (reportingEvent.outputs || []).forEach(function (output, outputIndex) {
      ((output.programmingCode && output.programmingCode.parameters) || [])
        .forEach(function (parameter, parameterIndex) {
          var path = '$.outputs[' + outputIndex + '].programmingCode.parameters[' +
            parameterIndex + '].value';
          need(Array.isArray(parameter.value), path,
            'value must be an array.');
          need(!parameter.value || parameter.value.length <= 1, path,
            'value may contain at most one item.');
        });
    });
    return errors;
  }

  function validateReferences(reportingEvent) {
    var errors = [];
    var outputIds = {};
    var documentIds = {};
    ((reportingEvent && reportingEvent.outputs) || []).forEach(function (output) {
      if (output && output.id) outputIds[output.id] = true;
    });
    ((reportingEvent && reportingEvent.referenceDocuments) || [])
      .forEach(function (document) {
        if (document && document.id) documentIds[document.id] = true;
      });

    var listItems = reportingEvent && reportingEvent.mainListOfContents &&
      reportingEvent.mainListOfContents.contentsList &&
      reportingEvent.mainListOfContents.contentsList.listItems;
    (listItems || []).forEach(function (item, index) {
      if (item && item.outputId && !outputIds[item.outputId]) {
        errors.push({
          path: '$.mainListOfContents.contentsList.listItems[' + index + '].outputId',
          rule: 'reference',
          message: 'outputId does not reference an exported Output.'
        });
      }
    });

    ((reportingEvent && reportingEvent.outputs) || []).forEach(function (output, index) {
      var ref = output && output.programmingCode &&
        output.programmingCode.documentRef &&
        output.programmingCode.documentRef.referenceDocumentId;
      if (ref && !documentIds[ref]) {
        errors.push({
          path: '$.outputs[' + index + '].programmingCode.documentRef.referenceDocumentId',
          rule: 'reference',
          message: 'referenceDocumentId does not reference an exported ReferenceDocument.'
        });
      }
    });
    return errors;
  }

  function validate(reportingEvent, schema) {
    var errors = schema
      ? validateAgainstSchema(reportingEvent, schema)
      : sanityValidate(reportingEvent);
    return errors.concat(validateReferences(reportingEvent));
  }

  function fileStamp(date) {
    var now = date || new Date();
    function pad(value) { return String(value).padStart(2, '0'); }
    return String(now.getFullYear()) + pad(now.getMonth() + 1) +
      pad(now.getDate()) + '_' + pad(now.getHours()) + pad(now.getMinutes());
  }

  function fileName(project) {
    var clean = text(project).replace(/[^A-Za-z0-9._-]+/g, '_')
      .replace(/^_+|_+$/g, '');
    return 'cdisc_ars_' + (clean ? clean + '_' : '') + fileStamp() + '.json';
  }

  global.TLFArs = {
    convert: convert,
    validate: validate,
    validateAgainstSchema: validateAgainstSchema,
    validateReferences: validateReferences,
    fileName: fileName,
    schemaPath: 'schemas/ars_export.schema.json',
    _idPart: idPart
  };
})(window);
