/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — import review
 *
 * The gate between "the user picked a workbook" and "the study changed".
 * Nothing here writes to the metadata; it shows what the file contains, what
 * it would change, and what is wrong with it, and resolves true only if the
 * person says go ahead.
 *
 * Two rules it exists to enforce:
 *
 *   - A workbook with validation errors cannot be imported at all. Excel is
 *     forgiving in ways SAS metadata is not — a controlled value pasted over a
 *     dropdown, a TLF number typed with a trailing space — and the cost of
 *     letting that through is a study that generates wrong SAS.
 *
 *   - Nothing is applied before the summary is read. The dialog is built
 *     against a document that has already been parsed and compared, so
 *     Cancel really does leave the open study untouched.
 *
 * The dialog markup is created here rather than living in index.html: it is
 * only ever opened by this module, and keeping it next to the code that fills
 * it means one place to change when the summary changes.
 * ========================================================================= */
(function (global) {
  'use strict';

  var dialog = null;
  var nodes = {};

  function el(tag, className, text) {
    var node = global.document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function plural(count, one, many) {
    return count + ' ' + (count === 1 ? one : (many || one + 's'));
  }

  function build() {
    if (dialog) return;
    var doc = global.document;

    dialog = el('dialog', 'dialog import-dialog');
    dialog.id = 'importDialog';

    var form = el('form');
    form.method = 'dialog';

    /* This dialog is the gate between a workbook and a changed study, and the
       rules it applies are not self-evident from the screen. Link the manual
       section that explains them. tlf-help.js picks the control up by
       delegation, so it works even though the dialog is built on first use. */
    var heading = el('h2');
    nodes.title = el('span', 'import-title', 'Import TLF Studio Excel file');
    heading.id = 'importDialogTitle';
    heading.appendChild(nodes.title);
    dialog.setAttribute('aria-labelledby', heading.id);
    var help = el('a', 'help-btn');
    help.setAttribute('data-help', 'import-review');
    help.setAttribute('href', 'user_manual/index.html#import-review');
    help.setAttribute('target', '_blank');
    help.setAttribute('rel', 'noopener');
    help.setAttribute('title', 'Open the manual on the import review');
    help.setAttribute('aria-label', 'Help for the import review');
    heading.appendChild(help);
    form.appendChild(heading);
    nodes.source = el('p', 'dialog-note');
    form.appendChild(nodes.source);

    nodes.stats = el('ul', 'import-stats');
    form.appendChild(nodes.stats);

    nodes.findings = el('div', 'import-findings');
    form.appendChild(nodes.findings);

    nodes.changes = el('div', 'import-changes');
    nodes.changes.hidden = true;
    form.appendChild(nodes.changes);

    var actions = el('div', 'dialog-actions');
    nodes.cancel = el('button', 'btn btn-sm', 'Cancel');
    nodes.cancel.type = 'button';
    nodes.review = el('button', 'btn btn-sm', 'Review changes');
    nodes.review.type = 'button';
    nodes.confirm = el('button', 'btn btn-sm btn-dark', 'Import');
    nodes.confirm.type = 'submit';
    /* The help ? is the first focusable node in the heading; keep the dialog's
       initial focus on its primary action, as it was before. */
    nodes.confirm.autofocus = true;
    actions.appendChild(nodes.cancel);
    actions.appendChild(nodes.review);
    actions.appendChild(nodes.confirm);
    form.appendChild(actions);

    dialog.appendChild(form);
    doc.body.appendChild(dialog);

    nodes.form = form;
  }

  function renderStats(entries) {
    nodes.stats.innerHTML = '';
    entries.forEach(function (entry) {
      if (entry.value === 0 && entry.hideWhenZero) return;
      var item = el('li', entry.tone ? 'is-' + entry.tone : null);
      item.appendChild(el('span', 'import-stat-value mono', String(entry.value)));
      item.appendChild(el('span', 'import-stat-label', entry.label));
      nodes.stats.appendChild(item);
    });
  }

  function renderFindings(findings, describe) {
    nodes.findings.innerHTML = '';
    var errors = findings.errors();
    var warnings = findings.warnings();
    if (!errors.length && !warnings.length) return;

    function section(title, list, kind) {
      if (!list.length) return;
      var block = el('div', 'import-finding-block is-' + kind);
      block.appendChild(el('div', 'import-finding-head', title));
      var ul = el('ul', 'import-finding-list mono');
      /* Long lists are capped in the dialog rather than scrolled forever: the
         first dozen are enough to find the pattern, and the count says how
         many more are waiting. */
      list.slice(0, 12).forEach(function (finding) {
        ul.appendChild(el('li', null, describe(finding)));
      });
      if (list.length > 12) {
        ul.appendChild(el('li', 'import-finding-more',
          'and ' + (list.length - 12) + ' more'));
      }
      block.appendChild(ul);
      nodes.findings.appendChild(block);
    }

    section(plural(errors.length, 'problem') + ' to fix in the file',
            errors, 'error');
    section(plural(warnings.length, 'warning'), warnings, 'warning');
  }

  function renderChanges(summary, labelFor, noun) {
    noun = noun || 'workbook';
    nodes.changes.innerHTML = '';

    if (!summary.added.length && !summary.removed.length &&
        !summary.changed.length) {
      nodes.changes.appendChild(el('p', 'dialog-note',
        'This ' + noun + ' matches the study that is open — importing it would ' +
        'change nothing.'));
      return;
    }

    var list = el('ul', 'import-change-list');

    summary.added.forEach(function (number) {
      var item = el('li');
      item.appendChild(el('span', 'import-change-mark is-add mono', 'new'));
      item.appendChild(el('span', 'import-change-name mono', number));
      list.appendChild(item);
    });

    summary.removed.forEach(function (number) {
      var item = el('li');
      item.appendChild(el('span', 'import-change-mark is-del mono', 'gone'));
      item.appendChild(el('span', 'import-change-name mono', number));
      item.appendChild(el('span', 'import-change-detail',
        'not in the ' + noun + ', so importing removes it'));
      list.appendChild(item);
    });

    summary.changed.forEach(function (change) {
      var bits = [];
      if (change.fields.length) {
        bits.push(change.fields.map(labelFor).join(', '));
      }
      if (change.rowsChanged) bits.push(plural(change.rowsChanged, 'row') + ' changed');
      if (change.rowsAdded) bits.push(plural(change.rowsAdded, 'new row'));
      if (change.rowsRemoved) bits.push(plural(change.rowsRemoved, 'row') + ' removed');
      if (change.titles) bits.push('titles');
      if (change.footnotes) bits.push('footnotes');

      var item = el('li');
      item.appendChild(el('span', 'import-change-mark is-edit mono', 'edit'));
      item.appendChild(el('span', 'import-change-name mono', change.number));
      item.appendChild(el('span', 'import-change-detail', bits.join(' · ')));
      list.appendChild(item);
    });

    nodes.changes.appendChild(list);
  }

  /**
   * Show the summary and wait for a decision.
   *
   * @param {Object} options
   *   fileName   what the user picked, echoed back so a wrong file is obvious
   *   title      dialog heading (default "Import TLF Studio Excel file")
   *   noun       what the file is called in messages (default "workbook")
   *   result     the object TLFWorkbook.read returned
   *   summary    the object TLFWorkbook.diff returned, or null when the read
   *              failed before there was anything to compare
   *   describe   TLFWorkbook.describe
   *   labelFor   field key -> the label the editor uses for it
   * @return {Promise<boolean>} true to apply the import
   */
  function open(options) {
    build();

    var result = options.result;
    var summary = options.summary;
    var findings = result.findings;
    var errors = findings.errors();
    var counts = result.counts || { reports: 0, rows: 0, titles: 0, footnotes: 0 };
    var info = result.info || {};
    var noun = options.noun || 'workbook';
    nodes.title.textContent = options.title || 'Import TLF Studio Excel file';

    var exported = info.exported ? (', exported ' + info.exported) : '';
    nodes.source.textContent = options.fileName + exported +
      (info.study ? ' · study ' + info.study : '');
    if (options.mergeCount !== null && options.mergeCount !== undefined) {
      nodes.source.textContent += ' · Merging ' + options.mergeCount + ' TLFs into the open study (' +
        options.currentCount + '). TLFs not in this file are kept.';
    }

    renderStats([
      { value: counts.reports, label: 'TLFs found' },
      { value: counts.rows, label: 'row definitions found' },
      { value: counts.titles, label: 'titles found', hideWhenZero: true },
      { value: counts.footnotes, label: 'footnotes found', hideWhenZero: true },
      { value: summary ? summary.changed.length : 0, label: 'TLFs modified' },
      { value: summary ? summary.added.length : 0, label: 'TLFs added',
        hideWhenZero: true },
      { value: summary ? summary.removed.length : 0, label: 'TLFs removed',
        hideWhenZero: true, tone: 'warn' },
      { value: summary ? summary.rowsChanged : 0, label: 'rows modified' },
      { value: summary ? summary.rowsAdded : 0, label: 'new rows',
        hideWhenZero: true },
      { value: summary ? summary.rowsRemoved : 0, label: 'rows removed',
        hideWhenZero: true, tone: 'warn' },
      { value: errors.length, label: 'validation errors',
        tone: errors.length ? 'error' : null },
      { value: findings.warnings().length, label: 'warnings',
        tone: findings.warnings().length ? 'warn' : null }
    ]);

    renderFindings(findings, options.describe);
    if (summary) renderChanges(summary, options.labelFor || function (k) { return k; }, noun);

    /* Errors are a hard stop rather than a warning to click past: an import
       is a whole-study replacement, and half-valid metadata is worse than no
       import at all. */
    nodes.confirm.disabled = !!errors.length || !summary;
    nodes.confirm.textContent = errors.length ? 'Fix the ' + noun + ' first' : 'Import';
    nodes.review.hidden = !summary;
    nodes.changes.hidden = true;
    nodes.review.textContent = 'Review changes';

    return new Promise(function (resolve) {
      var settled = false;

      function finish(value) {
        if (settled) return;
        settled = true;
        nodes.review.onclick = null;
        nodes.cancel.onclick = null;
        nodes.form.onsubmit = null;
        dialog.removeEventListener('close', onClose);
        resolve(value);
      }

      function onClose() { finish(dialog.returnValue === 'import'); }

      nodes.review.onclick = function () {
        nodes.changes.hidden = !nodes.changes.hidden;
        nodes.review.textContent = nodes.changes.hidden
          ? 'Review changes' : 'Hide changes';
      };
      nodes.cancel.onclick = function () {
        dialog.returnValue = 'cancel';
        dialog.close();
      };
      nodes.form.onsubmit = function () { dialog.returnValue = 'import'; };

      dialog.addEventListener('close', onClose);
      dialog.returnValue = '';
      dialog.showModal();
    });
  }

  global.TLFImportReview = { open: open };
})(typeof window !== 'undefined' ? window : this);
