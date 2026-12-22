/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — row metadata grid
 *
 * The spreadsheet-like part. One <table>, one real input per cell, because at
 * the scale this tool works at (tens of rows per report, ~20 columns) a real
 * input is cheaper than a virtualised canvas and gets native keyboard, IME,
 * autofill and accessibility for free.
 *
 * What it owns: rendering, inline editing, add / duplicate / delete / move,
 * drag reordering, filtering and column visibility. What it does not own:
 * the data. Every mutation goes back to the host through onChange, and the
 * host re-renders. That keeps undo, dirty-tracking and validation in one place
 * instead of spread across the grid.
 * ========================================================================= */
(function (global) {
  'use strict';

  var V = global.TLFValidation;

  /* Columns that are always present and are not metadata fields. */
  var FIXED_COLUMNS = [
    { key: '__handle', label: '', cls: 'c-handle' },
    { key: '__order', label: '#', cls: 'c-order' },
    { key: '__select', label: 'Select', cls: 'c-select' }
  ];
  var STATUS_COLUMN = { key: '__status', label: '', cls: 'c-status' };

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function selectionKey(row) {
    if (!row) return '';
    if (!row.__tlfStudioSelectId) {
      Object.defineProperty(row, '__tlfStudioSelectId', {
        value: 'row_' + Math.random().toString(36).slice(2),
        writable: true
      });
    }
    return row.__tlfStudioSelectId;
  }

  /**
   * @param {Object} options
   *   options.head        <thead> element
   *   options.body        <tbody> element
   *   options.fields      row field definitions from tlf_schema.json
   *   options.defaultCols keys shown when "all columns" is off
   *   options.onChange    (rows, description, edit?) => void
   *   options.onSelect    (order) => void
   *   options.onSelectionChange (selectedRows, selectedCount) => void
   */
  function RowGrid(options) {
    this.head = options.head;
    this.body = options.body;
    this.fields = options.fields || [];
    this.defaultCols = options.defaultCols || [];
    this.onChange = options.onChange || function () {};
    this.onSelect = options.onSelect || function () {};
    this.onSelectionChange = options.onSelectionChange || function () {};

    this.rows = [];
    this.issues = [];
    this.rowSelections = {};
    this.rowSource = null;
    this.filter = '';
    this.showAll = false;
    this.selected = null;
    this.dragOrder = null;

    this._bindDelegates();
  }

  RowGrid.prototype.setFields = function (fields, defaultCols) {
    this.fields = fields || [];
    if (defaultCols) this.defaultCols = defaultCols;
  };

  RowGrid.prototype.setData = function (rows, issues, report) {
    rows = rows || [];
    if (rows !== this.rowSource) {
      this.rowSelections = {};
      rows.forEach(function (row) {
        this.rowSelections[selectionKey(row)] = true;
      }, this);
      this.rowSource = rows;
    }
    this.rows = rows;
    this.effectiveRows = report ? V.normalizeReport(report).rows : [];
    this.issues = issues || [];
    var next = {};
    this.rows.forEach(function (row) {
      var key = selectionKey(row);
      if (Object.prototype.hasOwnProperty.call(this.rowSelections, key)) {
        next[key] = this.rowSelections[key];
      } else {
        next[key] = true;
      }
    }, this);
    this.rowSelections = next;
    if (this.selected !== null &&
        !this.rows.some(function (r) { return r.order === this.selected; }, this)) {
      this.selected = null;
    }
    this.render();
  };

  RowGrid.prototype.isRowSelected = function (row) {
    return this.rowSelections[selectionKey(row)] === true;
  };

  RowGrid.prototype.getSelectedRows = function () {
    var self = this;
    return this.rows.filter(function (row) {
      return self.isRowSelected(row);
    });
  };

  RowGrid.prototype.getSelectedCount = function () {
    return this.getSelectedRows().length;
  };

  RowGrid.prototype.getSelectionMap = function () {
    var self = this;
    var out = {};
    this.rows.forEach(function (row) {
      out[String(row.order)] = self.isRowSelected(row);
    });
    return out;
  };

  RowGrid.prototype.setSelectionMap = function (map) {
    map = map || {};
    this.rows.forEach(function (row) {
      var key = selectionKey(row);
      var order = String(row.order);
      this.rowSelections[key] = Object.prototype.hasOwnProperty.call(map, order)
        ? map[order] === true
        : true;
    }, this);
    this.render();
  };

  RowGrid.prototype.allRowsSelected = function () {
    var self = this;
    return this.rows.length > 0 && this.rows.every(function (row) {
      return self.isRowSelected(row);
    });
  };

  RowGrid.prototype.toggleAllRows = function () {
    var select = !this.allRowsSelected();
    this.rows.forEach(function (row) {
      this.rowSelections[selectionKey(row)] = select;
    }, this);
    this.render();
    this.onSelectionChange(this.getSelectedRows(), this.getSelectedCount());
  };

  RowGrid.prototype.setFilter = function (value) {
    this.filter = String(value || '').trim().toLowerCase();
    this.render();
  };

  RowGrid.prototype.setShowAll = function (flag) {
    this.showAll = !!flag;
    this.render();
  };

  RowGrid.prototype.visibleFields = function () {
    if (this.showAll) return this.fields;
    // The default view follows the schema's row_default_columns order.
    var byKey = Object.create(null);
    this.fields.forEach(function (f) { byKey[f.key] = f; });
    return this.defaultCols
      .map(function (key) { return byKey[key]; })
      .filter(Boolean);
  };

  RowGrid.prototype.matchesFilter = function (row) {
    if (!this.filter) return true;
    var needle = this.filter;
    return this.fields.some(function (f) {
      var value = row[f.key];
      if (value === null || value === undefined) return false;
      return String(value).toLowerCase().indexOf(needle) !== -1;
    });
  };

  // -- rendering -----------------------------------------------------------

  RowGrid.prototype.render = function () {
    var fields = this.visibleFields();
    this._renderHead(fields);
    this._renderBody(fields);
  };

  RowGrid.prototype._renderHead = function (fields) {
    var self = this;
    var tr = el('tr');
    FIXED_COLUMNS.forEach(function (col) {
      var th = el('th', col.cls);
      th.scope = 'col';
      if (col.key === '__select') {
        var selectLink = el('button', 'grid-select-link',
          self.allRowsSelected() ? 'Clear' : 'Select');
        selectLink.type = 'button';
        selectLink.title = self.allRowsSelected()
          ? 'Clear all row selections'
          : 'Select all rows';
        selectLink.addEventListener('click', function (event) {
          event.preventDefault();
          event.stopPropagation();
          self.toggleAllRows();
        });
        th.appendChild(selectLink);
      } else {
        th.textContent = col.label;
      }
      tr.appendChild(th);
    });
    fields.forEach(function (f) {
      var th = el('th', null, f.label);
      th.scope = 'col';
      th.title = f.description || f.help || f.excel;
      if (f.width) th.style.minWidth = f.width + 'px';
      tr.appendChild(th);
    });
    var statusTh = el('th', STATUS_COLUMN.cls, STATUS_COLUMN.label);
    statusTh.scope = 'col';
    tr.appendChild(statusTh);
    this.head.innerHTML = '';
    this.head.appendChild(tr);
  };

  RowGrid.prototype._renderBody = function (fields) {
    var self = this;
    this.body.innerHTML = '';

    var visible = this.rows.filter(function (r) {
      return self.matchesFilter(r);
    });

    if (!visible.length) {
      var tr = el('tr');
      var td = el('td', 'grid-empty',
        this.rows.length ? 'No rows match this filter.'
                         : 'No rows yet. Use “+ Row” to add one.');
      td.colSpan = FIXED_COLUMNS.length + fields.length + 1;
      tr.appendChild(td);
      this.body.appendChild(tr);
      return;
    }

    var byRow = this._issuesByRow();

    visible.forEach(function (row) {
      var tr = el('tr');
      tr.dataset.order = row.order;
      if (row.order === self.selected) tr.classList.add('is-selected');

      // handle
      var tdHandle = el('td', 'c-handle');
      tdHandle.dataset.label = '';
      var handle = el('div', 'drag-handle', '⋮⋮');
      handle.draggable = true;
      handle.title = 'Drag to reorder';
      tdHandle.appendChild(handle);
      tr.appendChild(tdHandle);

      // order
      var tdOrder = el('td', 'c-order');
      tdOrder.dataset.label = 'Order';
      tdOrder.appendChild(el('span', 'order-cell', row.order));
      tr.appendChild(tdOrder);

      // select
      var tdSelect = el('td', 'c-select');
      tdSelect.dataset.label = 'Select';
      var checkbox = document.createElement('input');
      checkbox.type = 'checkbox';
      checkbox.className = 'row-select';
      checkbox.checked = self.isRowSelected(row);
      checkbox.dataset.rowSelect = selectionKey(row);
      checkbox.setAttribute('aria-label', 'Select row ' + row.order);
      tdSelect.appendChild(checkbox);
      tr.appendChild(tdSelect);

      var rowIssues = byRow[row.order] || [];

      fields.forEach(function (f) {
        tr.appendChild(self._cell(row, f, rowIssues));
      });

      // status dot
      var worst = rowIssues.some(function (i) { return i.severity === V.ERROR; })
        ? 'err' : (rowIssues.length ? 'warn' : '');
      var tdStatus = el('td', 'c-status');
      tdStatus.dataset.label = '';
      var dot = el('span', 'status-dot' + (worst ? ' ' + worst : ''));
      if (rowIssues.length) {
        dot.title = rowIssues.map(function (i) { return i.message; }).join('\n');
      }
      tdStatus.appendChild(dot);
      tr.appendChild(tdStatus);

      self.body.appendChild(tr);
    });
  };

  RowGrid.prototype._issuesByRow = function () {
    var byRow = {};
    this.issues.forEach(function (i) {
      if (i.row === null || i.row === undefined) return;
      if (!byRow[i.row]) byRow[i.row] = [];
      byRow[i.row].push(i);
    });
    return byRow;
  };

  RowGrid.prototype._cell = function (row, field, rowIssues) {
    var td = el('td');
    td.dataset.label = field.label;
    var value = row[field.key];
    if (value === null || value === undefined) value = '';
    var effectiveRow = (this.effectiveRows || []).filter(function (item) {
      return item.order === row.order;
    })[0] || {};
    var effective = V.effectiveField(row, effectiveRow, field.key, this.rows);

    var invalid = rowIssues.some(function (i) {
      return i.field === field.key && i.severity === V.ERROR;
    });
    if (invalid) td.classList.add('cell-invalid');

    var control;
    if (field.type === 'select') {
      td.classList.add('cell-mono');
      control = document.createElement('select');
      (field.choices || ['']).forEach(function (choice) {
        var opt = document.createElement('option');
        opt.value = choice;
        opt.textContent = choice === '' ? '—' : choice;
        control.appendChild(opt);
      });
      // An imported value outside the vocabulary must stay visible rather
      // than being silently coerced to the first option.
      if ((field.choices || []).indexOf(String(value)) === -1 && value !== '') {
        var extra = document.createElement('option');
        extra.value = String(value);
        extra.textContent = String(value) + ' (?)';
        control.appendChild(extra);
      }
      control.value = String(value);
    } else if (field.type === 'code') {
      td.classList.add('cell-code');
      control = document.createElement('textarea');
      control.rows = 1;
      control.value = String(value);
      control.spellcheck = false;
    } else {
      control = document.createElement('input');
      control.type = 'text';
      control.value = String(value);
      control.spellcheck = false;
      if (field.type === 'int') {
        td.classList.add('cell-num');
        control.inputMode = 'numeric';
      } else if (field.type === 'text' &&
                 ['row_var', 'row_fmt', 'row_var_dsin', 'row_byvar',
                  'row_byfmt', 'row_count_var'].indexOf(field.key) !== -1) {
        td.classList.add('cell-mono');
      }
      if (effective) {
        control.placeholder = String(effective.value) +
          ' (' + effective.source + ')';
        control.title = control.placeholder;
      }
      if (field.datalist) {
        var listId = 'dl-' + field.key;
        if (!document.getElementById(listId)) {
          var dl = document.createElement('datalist');
          dl.id = listId;
          field.datalist.forEach(function (v) {
            var o = document.createElement('option');
            o.value = v;
            dl.appendChild(o);
          });
          document.body.appendChild(dl);
        }
        control.setAttribute('list', listId);
      }
    }

    control.dataset.field = field.key;
    if (effective && field.type === 'select') {
      var empty = control.querySelector('option[value=""]');
      if (empty) empty.textContent = String(effective.value) +
        ' (' + effective.source + ')';
    }
    control.dataset.order = row.order;
    control.setAttribute('aria-label', field.label + ', row ' + row.order);
    td.appendChild(control);
    return td;
  };

  // -- events --------------------------------------------------------------

  RowGrid.prototype._bindDelegates = function () {
    var self = this;

    // Commit on change (blur for text, immediate for select), not on every
    // keystroke: re-rendering the grid under a typing cursor loses the caret.
    this.body.addEventListener('change', function (event) {
      var control = event.target;
      if (control.classList && control.classList.contains('row-select')) {
        self.rowSelections[control.dataset.rowSelect] = control.checked;
        self._renderHead(self.visibleFields());
        self.onSelectionChange(self.getSelectedRows(), self.getSelectedCount());
        return;
      }
      if (!control.dataset || !control.dataset.field) return;
      self._commit(control);
    });

    // Selection drives the row inspector, so both focusing a cell and clicking
    // anywhere in the row have to announce it — tabbing through the grid
    // should move the inspector too, not just clicking.
    this.body.addEventListener('focusin', function (event) {
      if (event.target.classList &&
          event.target.classList.contains('row-select')) return;
      var tr = event.target.closest ? event.target.closest('tr') : null;
      if (!tr || !tr.dataset.order) return;
      self.select(Number(tr.dataset.order));
    });

    this.body.addEventListener('click', function (event) {
      if (event.target.classList &&
          event.target.classList.contains('row-select')) return;
      var tr = event.target.closest ? event.target.closest('tr') : null;
      if (!tr || !tr.dataset.order) return;
      if (Number(tr.dataset.order) !== self.selected) {
        self.select(Number(tr.dataset.order));
      }
    });

    this.body.addEventListener('keydown', function (event) {
      var control = event.target;
      if (!control.dataset || !control.dataset.field) return;

      // Enter moves down a row rather than submitting anything; Shift+Enter
      // in a where-clause cell inserts a newline, which is what a code cell
      // is for.
      if (event.key === 'Enter' && !(event.shiftKey &&
          control.tagName === 'TEXTAREA')) {
        event.preventDefault();
        self._commit(control);
        self._move(control, event.shiftKey ? -1 : 1);
        return;
      }
      if ((event.key === 'ArrowDown' || event.key === 'ArrowUp') &&
          (event.ctrlKey || event.metaKey)) {
        event.preventDefault();
        self._commit(control);
        self._move(control, event.key === 'ArrowDown' ? 1 : -1);
      }
    });

    // Drag reordering. The handle is the draggable element; the row it sits
    // in is what actually moves.
    this.body.addEventListener('dragstart', function (event) {
      var tr = event.target.closest('tr');
      if (!tr) return;
      self.dragOrder = Number(tr.dataset.order);
      tr.classList.add('is-dragging');
      if (event.dataTransfer) {
        event.dataTransfer.effectAllowed = 'move';
        event.dataTransfer.setData('text/plain', String(self.dragOrder));
      }
    });

    this.body.addEventListener('dragover', function (event) {
      if (self.dragOrder === null) return;
      var tr = event.target.closest('tr');
      if (!tr || !tr.dataset.order) return;
      event.preventDefault();
      var box = tr.getBoundingClientRect();
      var after = (event.clientY - box.top) > box.height / 2;
      self._clearDropMarks();
      tr.classList.add(after ? 'drop-after' : 'drop-before');
    });

    this.body.addEventListener('drop', function (event) {
      if (self.dragOrder === null) return;
      var tr = event.target.closest('tr');
      if (!tr || !tr.dataset.order) return;
      event.preventDefault();
      var box = tr.getBoundingClientRect();
      var after = (event.clientY - box.top) > box.height / 2;
      self.moveTo(self.dragOrder, Number(tr.dataset.order), after);
    });

    this.body.addEventListener('dragend', function () {
      self.dragOrder = null;
      self._clearDropMarks();
      Array.prototype.forEach.call(
        self.body.querySelectorAll('.is-dragging'),
        function (n) { n.classList.remove('is-dragging'); });
    });
  };

  RowGrid.prototype._clearDropMarks = function () {
    Array.prototype.forEach.call(
      this.body.querySelectorAll('.drop-before,.drop-after'),
      function (n) { n.classList.remove('drop-before', 'drop-after'); });
  };

  RowGrid.prototype._commit = function (control) {
    var key = control.dataset.field;
    var order = Number(control.dataset.order);
    var field = this.fields.filter(function (f) { return f.key === key; })[0];
    if (!field) return;

    var row = this.rows.filter(function (r) { return r.order === order; })[0];
    if (!row) return;

    var raw = control.value;
    var value;
    if (field.type === 'int') {
      value = V.isBlank(raw) ? null : V.toInt(raw);
      if (value === null && !V.isBlank(raw)) {
        // Non-numeric text in a numeric cell: put the old value back rather
        // than silently dropping what was typed into a null.
        control.value = row[key] === null || row[key] === undefined
          ? '' : row[key];
        return;
      }
    } else {
      value = raw;
    }

    var before = row[key];
    var same = (before === value) ||
      (V.isBlank(before) && V.isBlank(value)) ||
      (String(before === undefined || before === null ? '' : before) ===
       String(value === undefined || value === null ? '' : value));
    if (same) return;

    row[key] = value;
    this.onChange(this.rows, field.label + ' on row ' + order, {
      order: order, key: key, before: before, value: value
    });
  };

  RowGrid.prototype._move = function (control, delta) {
    var order = Number(control.dataset.order) + delta;
    var next = this.body.querySelector(
      'tr[data-order="' + order + '"] [data-field="' +
      control.dataset.field + '"]');
    if (next) {
      next.focus();
      if (next.select) next.select();
    }
  };

  // -- mutations -----------------------------------------------------------

  RowGrid.prototype.select = function (order, silent) {
    this.selected = order;
    Array.prototype.forEach.call(this.body.querySelectorAll('tr'),
      function (tr) {
        tr.classList.toggle('is-selected', Number(tr.dataset.order) === order);
      });
    if (!silent) this.onSelect(order);
  };

  RowGrid.prototype.blankRow = function () {
    var row = {};
    this.fields.forEach(function (f) {
      row[f.key] = (f.type === 'int') ? null : '';
    });
    row.row_summary = 'count';
    return row;
  };

  RowGrid.prototype.renumber = function () {
    this.rows.forEach(function (row, index) { row.order = index + 1; });
  };

  RowGrid.prototype.addRow = function () {
    var row = this.blankRow();
    var index = this.selected
      ? this.rows.findIndex(function (r) { return r.order === this.selected; }, this)
      : this.rows.length - 1;
    // A new row inherits the block number of the row it follows, which is
    // almost always what you want when extending a block.
    var previous = this.rows[index];
    if (previous) {
      row.row_block = previous.row_block;
      row.row_summary = previous.row_summary || 'count';
      row.row_var_dsin = previous.row_var_dsin || '';
    }
    this.rows.splice(index + 1, 0, row);
    this.rowSelections[selectionKey(row)] = true;
    this.renumber();
    this.selected = index + 2;
    this.onChange(this.rows, 'added a row');
  };

  RowGrid.prototype.duplicateRow = function () {
    if (this.selected === null) return;
    var index = this.rows.findIndex(function (r) {
      return r.order === this.selected;
    }, this);
    if (index === -1) return;
    var copy = JSON.parse(JSON.stringify(this.rows[index]));
    this.rows.splice(index + 1, 0, copy);
    this.rowSelections[selectionKey(copy)] = true;
    this.renumber();
    this.selected = index + 2;
    this.onChange(this.rows, 'duplicated row ' + (index + 1));
  };

  RowGrid.prototype.deleteRow = function () {
    if (this.selected === null) return;
    var index = this.rows.findIndex(function (r) {
      return r.order === this.selected;
    }, this);
    if (index === -1) return;
    this.rows.splice(index, 1);
    this.renumber();
    this.selected = this.rows.length
      ? Math.min(index + 1, this.rows.length) : null;
    this.onChange(this.rows, 'deleted row ' + (index + 1));
  };

  RowGrid.prototype.moveSelected = function (delta) {
    if (this.selected === null) return;
    var index = this.rows.findIndex(function (r) {
      return r.order === this.selected;
    }, this);
    var target = index + delta;
    if (index === -1 || target < 0 || target >= this.rows.length) return;
    var moved = this.rows.splice(index, 1)[0];
    this.rows.splice(target, 0, moved);
    this.renumber();
    this.selected = target + 1;
    this.onChange(this.rows, 'moved row ' + (index + 1) + ' to ' + (target + 1));
  };

  RowGrid.prototype.moveTo = function (fromOrder, toOrder, after) {
    var from = this.rows.findIndex(function (r) { return r.order === fromOrder; });
    var to = this.rows.findIndex(function (r) { return r.order === toOrder; });
    if (from === -1 || to === -1 || from === to) return;
    var moved = this.rows.splice(from, 1)[0];
    if (from < to) to -= 1;
    this.rows.splice(after ? to + 1 : to, 0, moved);
    this.renumber();
    this.selected = this.rows.indexOf(moved) + 1;
    this.onChange(this.rows, 'reordered rows');
  };

  global.TLFGrid = RowGrid;
})(window);
