/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — grouped field containers
 *
 * Report and row field editors, driven by data/tlf_schema.json. There are
 * too many fields to meet as a flat list, so both are rendered here as
 * labelled, collapsible containers built from the `group` on each field in
 * the TLF Studio schema — Identification,
 * Data and population, Treatment columns, Layout and reporting for a report;
 * Structure, Analysis, Display for a row.
 *
 * The same renderer drives the report editor and the row inspector, so a field
 * looks and behaves the same wherever you meet it, and adding a field to the
 * schema puts it in the right container in both places without touching this
 * file.
 *
 * Each container shows how many of its fields are filled, so a collapsed group
 * still says whether there is anything inside it.
 * ========================================================================= */
(function (global) {
  'use strict';

  var V = global.TLFValidation;

  /* Which groups start open. Identification and Structure are what you look at
     first; the rest are opened when wanted. Overridden by the caller's
     remembered state once the user has collapsed or expanded anything. */
  var DEFAULT_OPEN = ['decimals', 'identity', 'data', 'structure', 'analysis'];

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function isFilled(value) {
    if (Array.isArray(value)) return value.length > 0;
    return !V.isBlank(value);
  }

  /**
   * Render grouped field containers into `host`.
   *
   * @param {Object} options
   *   host        element to render into (cleared first)
   *   fields      field definitions from the schema
   *   groups      {groupKey: "Label"} from the schema
   *   record      the object being edited (a report, or a row)
   *   issues      validation findings to attach to fields
   *   openState   {groupKey: bool} — mutated as the user toggles
   *   compact     true for the row inspector (single column, tighter)
   *   onChange    (key, value, field) => void
   */
  function render(options) {
    var host = options.host;
    var fields = options.fields || [];
    var groups = options.groups || {};
    var record = options.record || {};
    var openState = options.openState || {};
    var compact = !!options.compact;

    host.innerHTML = '';

    var byField = {};
    (options.issues || []).forEach(function (issue) {
      if (issue.field && !byField[issue.field]) byField[issue.field] = issue;
    });

    var order = Object.keys(groups);
    var placed = {};

    order.forEach(function (key) {
      var members = fields.filter(function (f) {
        return (f.group || order[0]) === key;
      });
      if (!members.length) return;
      members.forEach(function (f) { placed[f.key] = true; });
      host.appendChild(buildGroup(key, groups[key], members, record, byField,
                                  openState, compact, options.onChange,
                                  options.effectiveRecord, options.rows));
    });

    // A field whose group is not in the schema's group map still has to be
    // reachable rather than quietly vanishing from the editor.
    var orphans = fields.filter(function (f) { return !placed[f.key]; });
    if (orphans.length) {
      host.appendChild(buildGroup('other', 'Other', orphans, record, byField,
                                  openState, compact, options.onChange,
                                  options.effectiveRecord, options.rows));
    }
  }

  function buildGroup(key, label, fields, record, byField, openState, compact,
                      onChange, effectiveRecord, rows) {
    var open = openState[key];
    if (open === undefined) open = DEFAULT_OPEN.indexOf(key) !== -1;

    var section = el('section', 'fgroup' + (open ? ' is-open' : ''));
    section.dataset.group = key;

    var filled = fields.filter(function (f) {
      return isFilled(record[f.key]);
    }).length;

    var worst = '';
    fields.forEach(function (f) {
      var issue = byField[f.key];
      if (!issue) return;
      if (issue.severity === V.ERROR) worst = 'error';
      else if (!worst) worst = 'warning';
    });

    var head = el('button', 'fgroup-head');
    head.type = 'button';
    head.setAttribute('aria-expanded', open ? 'true' : 'false');
    head.appendChild(el('span', 'fgroup-chevron', '▸'));
    head.appendChild(el('span', 'fgroup-title', label));
    head.appendChild(el('span', 'fgroup-count mono',
      filled + '/' + fields.length));
    if (worst) {
      head.appendChild(el('span', 'fgroup-dot ' + worst));
    }
    head.addEventListener('click', function () {
      var nowOpen = !section.classList.contains('is-open');
      section.classList.toggle('is-open', nowOpen);
      head.setAttribute('aria-expanded', nowOpen ? 'true' : 'false');
      openState[key] = nowOpen;
    });
    section.appendChild(head);

    var body = el('div', 'fgroup-body' + (compact ? ' compact' : ''));
    fields.forEach(function (field) {
      body.appendChild(buildField(field, record, byField[field.key], onChange,
                                  effectiveRecord, rows));
    });
    section.appendChild(body);
    return section;
  }

  function buildField(field, record, issue, onChange, effectiveRecord, rows) {
    var wrap = el('div', 'field');
    var isPipe = V.PIPE_FIELDS.indexOf(field.key) !== -1;
    var isCode = field.type === 'code' || field.editor === 'code';
    if (isPipe || isCode) wrap.classList.add('wide');

    var id = 'f-' + field.key + '-' + Math.random().toString(36).slice(2, 7);

    var label = el('label');
    label.htmlFor = id;
    label.appendChild(document.createTextNode(field.label));
    if (field.required) {
      var req = el('span', 'req', '*');
      req.title = 'Required before SAS can be generated';
      label.appendChild(req);
    }
    var excel = el('span', 'excel', field.excel);
    excel.title = 'Column name in the original workbook';
    label.appendChild(excel);
    wrap.appendChild(label);

    var value = record[field.key];
    var control = buildControl(field, value, isPipe, isCode);
    var effective = V.effectiveField(record, effectiveRecord, field.key, rows);
    if (effective) {
      if (control.tagName === 'INPUT' || control.tagName === 'TEXTAREA') {
        control.placeholder = String(effective.value) + ' (' + effective.source + ')';
      } else if (control.tagName === 'SELECT') {
        var empty = control.querySelector('option[value=""]');
        if (empty) empty.textContent = String(effective.value) +
          ' (' + effective.source + ')';
      }
      wrap.appendChild(el('div', 'hint', String(effective.value) +
        ' (' + effective.source + ')'));
    }
    control.id = id;
    control.dataset.field = field.key;
    control.addEventListener('change', function () {
      commit(field, control, record, isPipe, onChange);
    });
    wrap.appendChild(control);

    var hint = field.help || field.description || '';
    if (isPipe) hint = (hint ? hint + ' ' : '') + 'One value per line.';
    if (field.sas_note) {
      hint = (hint ? hint + ' ' : '') + field.sas_note;
    }
    if (hint) wrap.appendChild(el('div', 'hint', hint));

    if (issue) {
      wrap.classList.add(issue.severity === V.ERROR ? 'has-error'
                                                    : 'has-warning');
      wrap.appendChild(el('div',
        'msg ' + (issue.severity === V.ERROR ? 'err' : 'warn'), issue.message));
    }
    return wrap;
  }

  function buildControl(field, value, isPipe, isCode) {
    var control;
    if (isPipe) {
      control = document.createElement('textarea');
      control.className = 'mono';
      control.rows = Math.max(2, Array.isArray(value) ? value.length : 1);
      control.value = Array.isArray(value) ? value.join('\n') : V.text(value);
    } else if (isCode) {
      control = document.createElement('textarea');
      control.className = 'mono';
      control.rows = 2;
      control.value = V.text(value);
    } else if (field.type === 'select') {
      control = document.createElement('select');
      control.className = 'mono';
      (field.choices || ['']).forEach(function (choice) {
        if (field.key === 'tab_study_status' &&
            choice === (V.text(value) === 'active' ? '' : 'active')) return;
        var option = document.createElement('option');
        option.value = choice;
        option.textContent = field.key === 'tab_study_status'
          ? (choice === 'not_applicable' ? 'Not applicable' : 'Active')
          : (choice === '' ? '— none —' : choice);
        control.appendChild(option);
      });
      // An imported value outside the vocabulary stays visible and stays
      // selected rather than being coerced to the first option behind the
      // user's back.
      if ((field.choices || []).indexOf(V.text(value)) === -1 &&
          !V.isBlank(value)) {
        var extra = document.createElement('option');
        extra.value = V.text(value);
        extra.textContent = V.text(value) + '  (not a known value)';
        control.appendChild(extra);
      }
      control.value = V.text(value);
    } else {
      control = document.createElement('input');
      control.type = 'text';
      control.className = 'mono';
      control.value = (value === null || value === undefined) ? ''
        : String(value);
      if (field.placeholder) control.placeholder = field.placeholder;
      if (field.type === 'int') control.inputMode = 'numeric';
      if (field.datalist) attachDatalist(control, field);
    }
    control.spellcheck = false;
    return control;
  }

  function attachDatalist(control, field) {
    var listId = 'dl-' + field.key;
    if (!document.getElementById(listId)) {
      var list = document.createElement('datalist');
      list.id = listId;
      field.datalist.forEach(function (value) {
        var option = document.createElement('option');
        option.value = value;
        list.appendChild(option);
      });
      document.body.appendChild(list);
    }
    control.setAttribute('list', listId);
  }

  function commit(field, control, record, isPipe, onChange) {
    var raw = control.value;
    var value;
    if (isPipe) {
      var trim = field.key === 'tab_box' ? V.trimAscii
        : function (v) { return v.trim(); };
      value = raw.split(/[\n|]/)
        .filter(function (v) { return v.trim() !== ''; }).map(trim);
    } else if (field.type === 'int') {
      value = V.isBlank(raw) ? null : V.toInt(raw);
      if (value === null && !V.isBlank(raw)) {
        // Non-numeric text in a numeric field: restore rather than silently
        // turning what was typed into a null.
        control.value = (record[field.key] === null ||
                         record[field.key] === undefined)
          ? '' : record[field.key];
        if (onChange) onChange(null, null, field, 'not-a-number');
        return;
      }
    } else {
      value = raw.trim();
    }
    if (onChange) onChange(field.key, value, field);
  }

  global.TLFFields = {
    render: render,
    isFilled: isFilled,
    DEFAULT_OPEN: DEFAULT_OPEN
  };
})(window);
