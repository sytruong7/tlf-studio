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
  global.TLFGenerationSettings = { TABS: TABS, tabsFor: tabsFor, get: get, set: set, parseValue: parseValue };
})(typeof window !== 'undefined' ? window : globalThis);
