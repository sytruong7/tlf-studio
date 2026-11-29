// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
/* Pure rail-width helpers, shared by browser and Node. */
(function (global) {
  'use strict';
  var KEY = 'tlfStudio.railWidth';
  var MAX_RATIO = 1.75;
  var STEP = 16;
  function clamp(width, base) {
    width = Number(width);
    return isFinite(width) ? Math.max(base, Math.min(Math.round(width), Math.round(base * MAX_RATIO))) : base;
  }
  function read(storage) {
    try {
      var value = storage.getItem(KEY);
      if (value === null || String(value).trim() === '') return null;
      value = Number(value);
      return isFinite(value) ? value : null;
    } catch (error) { return null; }
  }
  function write(storage, width) {
    try {
      if (width === null) storage.removeItem(KEY);
      else if (isFinite(Number(width))) storage.setItem(KEY, String(Math.round(Number(width))));
    } catch (error) {}
  }
  global.TLFRailWidth = { KEY: KEY, MAX_RATIO: MAX_RATIO, STEP: STEP, clamp: clamp, read: read, write: write };
})(typeof window !== 'undefined' ? window : globalThis);
