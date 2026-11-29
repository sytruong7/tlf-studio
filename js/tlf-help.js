/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — in-application help
 *
 * One global entry point (File actions ▸ User Manual) and a small set of
 * contextual book icons that open the manual at the section covering the
 * surface the reader is looking at.
 *
 * Wiring is declarative: put data-help="<anchor>" on any element and this
 * module opens the manual at that anchor. The anchors are the ones documented
 * in the manual's own anchor index, and for the six editor tabs the anchor IS
 * the data-tab value already on the segmented control, so the tab help button
 * needs no lookup table.
 *
 * Every help target opens in one reusable named window, so a reader who clicks
 * help on several screens can use the same manual tab.
 * ======================================================================== */
(function (global) {
  'use strict';

  var doc = global.document;

  /* Where the manual lives, relative to index.html. Served by the same local
     server as the app, so no CORS or file-path issues either way. */
  var BASE = 'user_manual/index.html';
  var WINDOW_NAME = 'tlfStudioManual';

  function url(anchor) {
    return anchor ? BASE + '#' + anchor : BASE;
  }

  function open(anchor) {
    // The same-origin manual uses a named tab so each entry point can reuse it.
    var win = global.open(url(anchor), WINDOW_NAME);
    if (win && !win.closed) {
      try {
        win.opener = null;
        win.focus();
      } catch (err) { /* browser access can be restricted */ }
    }
    return win;
  }

  /* Keep an element's href in step with its data-help, so middle-click and
     "open in new tab" work and the status bar shows a real destination. */
  function point(el, anchor) {
    if (!el) return;
    el.dataset.help = anchor;
    if (el.tagName === 'A') el.setAttribute('href', url(anchor));
  }

  /* ---- the tab strip -----------------------------------------------------
   * One control for six screens. It follows the active tab rather than
   * repeating a book icon on each one, which would be six times the ink for the same
   * affordance. */
  function bindTabHelp() {
    var tabs = doc.getElementById('editorTabs');
    var btn = doc.getElementById('btnTabHelp');
    if (!tabs || !btn) return;

    var LABELS = {
      report: 'Report', rows: 'Rows', analysis: 'Analysis Spec',
      preview: 'Preview', sas: 'Generated SAS', history: 'History'
    };

    function sync() {
      var on = tabs.querySelector('.seg-btn.is-on') ||
               tabs.querySelector('[aria-selected="true"]');
      var tab = (on && on.dataset.tab) || 'report';
      point(btn, tab);
      var label = LABELS[tab] || tab;
      btn.setAttribute('title', 'Open the manual on ' + label);
      btn.setAttribute('aria-label', 'Help for the ' + label + ' tab');
    }

    sync();
    /* The active tab is set by class, and not always by a click on the strip
       (restoring a session, jumping from a validation finding), so watch the
       attribute rather than only listening for clicks. */
    new global.MutationObserver(sync).observe(tabs, {
      subtree: true, attributes: true,
      attributeFilter: ['class', 'aria-selected']
    });
  }

  /* ---- everything else ---------------------------------------------------
   * Delegated, so it covers controls that do not exist yet — the import
   * review dialog is built on first use. */
  function bindDelegate() {
    doc.addEventListener('click', function (event) {
      var el = event.target.closest('[data-help]');
      if (!el) return;
      event.preventDefault();
      event.stopPropagation();
      open(el.dataset.help);
    });
  }

  function init() {
    bindDelegate();
    bindTabHelp();
  }

  if (doc.readyState === 'loading') {
    doc.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }

  global.TlfHelp = { url: url, open: open, point: point, BASE: BASE };
})(window);
