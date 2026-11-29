// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
/* Pure Run Programs progress estimates, shared by browser and Node. */
(function (global) {
  'use strict';
  var STEP_MS = 3000;
  var MAX = 99;

  function create(total) {
    return { total: total, startedAt: Object.create(null), percent: 0 };
  }

  function update(tracker, done, running, estimates, now) {
    if (!tracker.total) return 0;
    if (done >= tracker.total) {
      tracker.percent = 100;
      return tracker.percent;
    }
    var points = 100 * done;
    running.forEach(function (name) {
      if (tracker.startedAt[name] === undefined) tracker.startedAt[name] = now;
      var elapsed = Math.max(0, now - tracker.startedAt[name]);
      var seconds = estimates[name];
      var partial = seconds > 0
        ? elapsed / (seconds * 10)
        : Math.floor(elapsed / STEP_MS);
      points += Math.min(MAX, partial);
    });
    tracker.percent = Math.max(tracker.percent, Math.min(MAX, Math.floor(points / tracker.total)));
    return tracker.percent;
  }

  global.TLFRunProgress = { STEP_MS: STEP_MS, MAX: MAX, create: create, update: update };
})(typeof window !== 'undefined' ? window : globalThis);
