/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — version history
 *
 * Reads the same shape DoLoup's /api/git/history returns and presents it the
 * same way: newest first, numbered v1..vN from the oldest so a version's name
 * never changes, each row expandable to its author, timestamp, message and
 * added/removed line counts, with view, compare and restore on the row.
 *
 * Two versions can be ticked to compare them; ticking none and pressing
 * compare on a row diffs that version against the current file.
 *
 * Restore is deliberately not an undo. It commits the current state first,
 * then commits the old version on top, so the thing you restored away from is
 * still in the list afterwards.
 * ========================================================================= */
(function (global) {
  'use strict';

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  /** "3 minutes ago" — same thresholds DoLoup uses, so the two agree. */
  function relativeTime(value) {
    var date = new Date(value);
    if (isNaN(date.getTime())) return '';
    var minutes = Math.max(0, Math.round((Date.now() - date.getTime()) / 60000));
    if (minutes < 1) return 'just now';
    if (minutes < 60) return minutes + ' minute' + (minutes === 1 ? '' : 's') + ' ago';
    var hours = Math.round(minutes / 60);
    if (hours < 24) return hours + ' hour' + (hours === 1 ? '' : 's') + ' ago';
    var days = Math.round(hours / 24);
    if (days < 30) return days + ' day' + (days === 1 ? '' : 's') + ' ago';
    var months = Math.round(days / 30);
    if (months < 12) return months + ' month' + (months === 1 ? '' : 's') + ' ago';
    var years = Math.round(months / 12);
    return years + ' year' + (years === 1 ? '' : 's') + ' ago';
  }

  function absoluteTime(value) {
    var date = new Date(value);
    if (isNaN(date.getTime())) return String(value || '');
    return date.toLocaleString([], {
      year: 'numeric', month: 'short', day: '2-digit',
      hour: '2-digit', minute: '2-digit'
    });
  }

  /**
   * @param {Object} options
   *   list      element for the version list
   *   detail    element for the diff / content view
   *   status    element for the toolbar status line
   *   onRestore (commit) => Promise
   *   onView    (commit) => Promise resolving to text
   *   onDiff    (older, newer) => Promise resolving to a unified diff string
   */
  function HistoryView(options) {
    this.list = options.list;
    this.detail = options.detail;
    this.status = options.status;
    this.onRestore = options.onRestore || function () {};
    this.onView = options.onView || function () { return Promise.resolve(''); };
    this.onDiff = options.onDiff || function () { return Promise.resolve(''); };

    this.commits = [];
    this.expanded = {};
    this.selected = [];
    this.filter = '';
    this.available = false;
    this.message = '';
  }

  HistoryView.prototype.setData = function (commits, available, message) {
    this.commits = commits || [];
    this.available = !!available;
    this.message = message || '';
    this.selected = this.selected.filter(function (sha) {
      return this.commits.some(function (c) { return c.sha === sha; });
    }, this);
    this.render();
  };

  HistoryView.prototype.setFilter = function (value) {
    this.filter = String(value || '').trim().toLowerCase();
    this.render();
  };

  HistoryView.prototype.visible = function () {
    if (!this.filter) return this.commits;
    var needle = this.filter;
    return this.commits.filter(function (commit) {
      return [commit.versionId, commit.message, commit.authorName,
              commit.shortSha, commit.date]
        .join(' ').toLowerCase().indexOf(needle) !== -1;
    });
  };

  HistoryView.prototype.render = function () {
    var self = this;
    this.list.innerHTML = '';

    if (!this.available) {
      var note = el('div', 'history-empty');
      note.appendChild(el('p', null, this.message ||
        'Version history needs the TLF Studio server.'));
      note.appendChild(el('p', 'mono hint-cmd',
        'python tlf_studio.py'));
      this.list.appendChild(note);
      this.updateStatus();
      return;
    }

    var rows = this.visible();
    if (!rows.length) {
      this.list.appendChild(el('div', 'history-empty',
        this.commits.length ? 'No versions match this search.'
                            : 'No versions saved yet. Your first Save creates one.'));
      this.updateStatus();
      return;
    }

    rows.forEach(function (commit) {
      self.list.appendChild(self.buildRow(commit));
    });
    this.updateStatus();
  };

  HistoryView.prototype.buildRow = function (commit) {
    var self = this;
    var isOpen = !!this.expanded[commit.sha];
    var isSelected = this.selected.indexOf(commit.sha) !== -1;

    var row = el('div', 'version-row' +
      (commit.isCurrent ? ' is-current' : '') +
      (isOpen ? ' is-open' : '') +
      (isSelected ? ' is-selected' : ''));
    row.dataset.sha = commit.sha;

    var head = el('div', 'version-head');

    var tick = document.createElement('input');
    tick.type = 'checkbox';
    tick.className = 'version-tick';
    tick.checked = isSelected;
    tick.title = 'Select two versions to compare them';
    tick.setAttribute('aria-label', 'Select ' + (commit.versionId || 'version'));
    tick.addEventListener('click', function (event) {
      event.stopPropagation();
      self.toggleSelected(commit.sha);
    });
    head.appendChild(tick);

    head.appendChild(el('span', 'version-chevron', '▸'));
    head.appendChild(el('span', 'version-id mono', commit.versionId || '—'));
    if (commit.isCurrent) {
      head.appendChild(el('span', 'version-chip', 'current'));
    }
    head.appendChild(el('span', 'version-message', commit.message || '(no description)'));

    var stats = el('span', 'version-stats mono');
    stats.appendChild(el('span', 'added', '+' + (commit.added || 0)));
    stats.appendChild(el('span', 'removed', '−' + (commit.removed || 0)));
    head.appendChild(stats);

    var age = el('span', 'version-age', relativeTime(commit.date));
    age.title = absoluteTime(commit.date);
    head.appendChild(age);

    head.addEventListener('click', function () {
      self.expanded[commit.sha] = !self.expanded[commit.sha];
      self.render();
    });
    row.appendChild(head);

    var detail = el('div', 'version-detail');
    detail.appendChild(line('Saved', absoluteTime(commit.date)));
    detail.appendChild(line('Author',
      commit.authorName + (commit.authorEmail ? ' <' + commit.authorEmail + '>' : '')));
    detail.appendChild(line('Commit', commit.shortSha, true));
    detail.appendChild(line('Changes',
      '+' + (commit.added || 0) + ' / −' + (commit.removed || 0)));

    var actions = el('div', 'version-actions');
    actions.appendChild(button('View this version', function () {
      self.view(commit);
    }));
    actions.appendChild(button(
      commit.isCurrent ? 'Compare with previous' : 'Compare with current',
      function () { self.compareWithCurrent(commit); }));
    var restore = button('Restore', function () { self.onRestore(commit); });
    restore.classList.add('primary');
    restore.disabled = !!commit.isCurrent;
    if (commit.isCurrent) restore.title = 'This is already the current version';
    actions.appendChild(restore);
    detail.appendChild(actions);

    row.appendChild(detail);
    return row;
  };

  function line(label, value, mono) {
    var wrap = el('div', 'version-line');
    wrap.appendChild(el('span', 'k', label));
    wrap.appendChild(el('span', 'v' + (mono ? ' mono' : ''), value));
    return wrap;
  }

  function button(label, onClick) {
    var node = el('button', 'btn btn-xs', label);
    node.type = 'button';
    node.addEventListener('click', onClick);
    return node;
  }

  HistoryView.prototype.toggleSelected = function (sha) {
    var index = this.selected.indexOf(sha);
    if (index === -1) {
      this.selected.push(sha);
      // Two is the most a comparison can use; keep the newest pair ticked
      // rather than refusing the click.
      if (this.selected.length > 2) this.selected.shift();
    } else {
      this.selected.splice(index, 1);
    }
    this.render();
    if (this.selected.length === 2) this.compareSelected();
  };

  HistoryView.prototype.updateStatus = function () {
    if (!this.status) return;
    if (!this.available) {
      this.status.textContent = 'History unavailable';
      return;
    }
    var parts = [this.commits.length +
      (this.commits.length === 1 ? ' version' : ' versions')];
    if (this.selected.length === 1) parts.push('1 selected — tick a second to compare');
    if (this.selected.length === 2) parts.push('comparing 2 versions');
    this.status.textContent = parts.join(' · ');
  };

  // -- detail views --------------------------------------------------------

  HistoryView.prototype.view = function (commit) {
    var self = this;
    this.showDetail('Loading ' + (commit.versionId || '') + '…', '', 'loading');
    this.onView(commit).then(function (text) {
      self.showDetail(
        (commit.versionId || 'Version') + ' — the whole TLF Studio file as it ' +
        'was on ' + absoluteTime(commit.date),
        text, 'json');
    }).catch(function (error) {
      self.showDetail('Could not load that version', error.message, 'error');
    });
  };

  HistoryView.prototype.compareWithCurrent = function (commit) {
    var self = this;
    var older = commit.sha;
    var newer = '';
    if (commit.isCurrent) {
      var index = this.commits.indexOf(commit);
      var previous = this.commits[index + 1];
      if (!previous) {
        this.showDetail('Nothing to compare',
          'This is the only version so far.', 'note');
        return;
      }
      older = previous.sha;
      newer = commit.sha;
    }
    this.showDetail('Comparing…', '', 'loading');
    this.onDiff(older, newer).then(function (text) {
      self.showDetail(describeComparison(self, older, newer), text, 'diff');
    }).catch(function (error) {
      self.showDetail('Could not compare those versions', error.message, 'error');
    });
  };

  HistoryView.prototype.compareSelected = function () {
    var self = this;
    if (this.selected.length !== 2) return;
    // The list is newest-first, so the later index is the older version.
    var indexes = this.selected.map(function (sha) {
      return this.commits.findIndex(function (c) { return c.sha === sha; });
    }, this).sort(function (a, b) { return a - b; });
    var newer = this.commits[indexes[0]];
    var older = this.commits[indexes[1]];
    this.showDetail('Comparing…', '', 'loading');
    this.onDiff(older.sha, newer.sha).then(function (text) {
      self.showDetail(
        'Comparing ' + older.versionId + ' → ' + newer.versionId, text, 'diff');
    }).catch(function (error) {
      self.showDetail('Could not compare those versions', error.message, 'error');
    });
  };

  function describeComparison(view, older, newer) {
    var find = function (sha) {
      return view.commits.filter(function (c) { return c.sha === sha; })[0];
    };
    var a = find(older);
    var b = newer ? find(newer) : null;
    return 'Comparing ' + ((a && a.versionId) || older.slice(0, 7)) + ' → ' +
      (b ? b.versionId : 'current file');
  }

  HistoryView.prototype.showDetail = function (title, body, kind) {
    this.detail.innerHTML = '';
    var titleNode = el('div', 'detail-title' + (kind === 'loading' ? ' loading' : ''));
    if (kind === 'loading') {
      var spinner = el('span', 'status-spinner');
      spinner.setAttribute('aria-hidden', 'true');
      titleNode.appendChild(spinner);
    }
    titleNode.appendChild(document.createTextNode(title));
    this.detail.appendChild(titleNode);
    if (!body) return;

    if (kind === 'error' || kind === 'note') {
      this.detail.appendChild(el('p', 'detail-note' +
        (kind === 'error' ? ' err' : ''), body));
      return;
    }

    var view = el('div', 'code-view');
    var pre = el('pre', 'mono');
    if (kind === 'diff') {
      pre.appendChild(renderDiff(body));
    } else {
      pre.textContent = body;
    }
    view.appendChild(pre);
    this.detail.appendChild(view);
  };

  /** Colour a unified diff. Line-oriented, no attempt to parse hunks. */
  function renderDiff(text) {
    var fragment = document.createDocumentFragment();
    var lines = String(text || '').replace(/\s+$/, '').split('\n');
    if (!text.trim()) {
      return document.createTextNode('These two versions are identical.');
    }
    lines.forEach(function (line) {
      var cls = '';
      if (line.startsWith('+++') || line.startsWith('---')) cls = 'dl-file';
      else if (line.startsWith('@@')) cls = 'dl-hunk';
      else if (line.startsWith('+')) cls = 'dl-add';
      else if (line.startsWith('-')) cls = 'dl-del';
      else if (line.startsWith('diff ') || line.startsWith('index ')) cls = 'dl-meta';
      fragment.appendChild(el('span', cls || null, line));
      fragment.appendChild(document.createTextNode('\n'));
    });
    return fragment;
  }

  global.TLFHistory = HistoryView;
  global.TLFHistory.relativeTime = relativeTime;
  global.TLFHistory.absoluteTime = absoluteTime;
})(window);
