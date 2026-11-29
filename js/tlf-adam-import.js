// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
/* Pure ADaM import selection and report helpers, shared by browser and Node. */
(function (global) {
  'use strict';
  function select(selected, anchor, index, modifiers) {
    modifiers = modifiers || {};
    var next = selected.slice();
    if (modifiers.shift) {
      if (anchor === null || anchor === undefined) anchor = index;
      if (!modifiers.ctrl) next = [];
      for (var i = Math.min(anchor, index); i <= Math.max(anchor, index); i++) {
        if (next.indexOf(i) < 0) next.push(i);
      }
    } else {
      anchor = index;
      if (modifiers.ctrl) {
        var at = next.indexOf(index);
        if (at < 0) next.push(index);
        else next.splice(at, 1);
      } else next = [index];
    }
    return { selected: next.sort(function (a, b) { return a - b; }), anchor: anchor };
  }
  function toggleAll(selected, count) {
    if (count > 0 && selected.length === count) return [];
    var next = [];
    for (var i = 0; i < count; i++) next.push(i);
    return next;
  }
  function toggleAllLabel(selected, count) {
    return count > 0 && selected.length === count ? 'Deselect All' : 'Select All';
  }
  function percent(done, total) {
    if (!(total > 0) || !isFinite(total) || !isFinite(done)) return 0;
    return Math.max(0, Math.min(100, Math.round(100 * done / total)));
  }
  function value(value) {
    if (value === null || value === undefined) return '';
    return typeof value === 'object' ? JSON.stringify(value) : value;
  }
  function reportSheet(updates) {
    var headers = ['TLF', 'Program', 'Dataset', 'Variable', 'Metadata', 'Change',
      'Old Value', 'New Value'];
    var widths = [20, 28, 18, 24, 32, 24, 50, 50];
    return {
      name: 'ADaM Import',
      columns: headers.map(function (header, i) { return { header: header, width: widths[i] }; }),
      rows: updates.map(function (u) {
        return [value(u.tlf), value(u.program), value(u.dataset), value(u.variable),
          [u.target, u.attribute].filter(Boolean).join('.'), value(u.change),
          value(u.old !== undefined ? u.old : u.old_value),
          value(u.new !== undefined ? u.new : u.new_value)];
      })
    };
  }
  function valuesSheet(checks) {
    var headers = ['TLF', 'Program', 'Dataset', 'Variable', 'Location', 'Status',
      'Spec Values', 'Data Values'];
    var widths = [20, 28, 18, 24, 40, 18, 50, 50];
    function priority(check) {
      return check.status === 'updated' || check.status === 'mismatch' ? 0 : 1;
    }
    return {
      name: 'ADaM Values',
      columns: headers.map(function (header, i) { return { header: header, width: widths[i] }; }),
      rows: checks.slice().sort(function (a, b) { return priority(a) - priority(b); }).map(function (check) {
        return [value(check.tlf), value(check.program), value(check.dataset), value(check.variable),
          value(check.location), value(check.status), (check.spec_values || []).join(', '),
          (check.data_values || []).join(', ')];
      })
    };
  }
  global.TLFAdamImport = { select: select, toggleAll: toggleAll, toggleAllLabel: toggleAllLabel,
    percent: percent, reportSheet: reportSheet,
    valuesSheet: valuesSheet };
})(typeof window !== 'undefined' ? window : globalThis);
