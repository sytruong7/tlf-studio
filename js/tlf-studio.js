/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — application
 *
 * Editing the metadata is the primary act. The layout follows from that:
 *
 *   left    a navigator over every report, searchable and groupable
 *   centre  the selected report, its fields in labelled containers, its rows
 *           in a grid, plus preview, generated SAS, version history and the
 *           file itself
 *   right   what you need while editing — the inspector for the selected row,
 *           the report summary, validation, and recent versions
 *
 * Saving writes the TLF Studio file to disk through the local server and
 * records a Git version with a description, the way DoLoup versions the files
 * it manages. Import and Export still exist, but they are for moving metadata
 * between machines, not for saving work — so they live with History and the
 * overflow menu rather than on the toolbar.
 *
 * When the server is not running everything still loads and edits; Save
 * downgrades to a download and says so. That path is a fallback, not the
 * design centre.
 * ========================================================================= */
(function (global) {
  'use strict';

  var V = global.TLFValidation;
  var Api = global.TLFApi;
  var Fields = global.TLFFields;
  var SciFormat = global.TLFSciFormat;

  /* Recorded on the File_Info sheet of an Excel export, so a workbook that
     turns up six months later says which TLF Studio produced it. */
  // Release version, date and repository: js/tlf-version.js (loaded first).
  var VERSION_INFO = window.TLF_VERSION || { version: 'unknown', released: '', repository: '' };

  var state = {
    metadata: null,
    schema: null,
    templates: null,
    projects: null,
    server: null,
    history: [],
    git: { available: false },
    selected: -1,
    selectedReports: {},
    selectedRowsByReport: {},
    tab: 'report',
    dirty: false,
    savedSnapshot: '',      // metadata as last written, for dirty + diffing
    baseSha: '',            // version the editor loaded, for conflict checks
    showNormalized: false,
    groupBy: 'shell',
    reportGroupState: {},   // collapsed field groups, report editor
    rowGroupState: {},      // …and the row inspector
    railCollapsed: {},      // collapsed groups in the navigator
    migrated: 0,            // program names lower-cased by the last load
    numberMigrated: 0,      // TLF numbers padded by the last load
    legacyMigrated: 0,      // report fields updated from legacy macro names
    gitSetup: null,         // startup Git check, from /api/state
    gitDismissed: false,    // user chose to carry on without Git
    gitPoll: null,          // bounded timer while an installer finishes
    loggingOut: false,
    protocol: '',
    userProfile: { configured: false, name: '', email: '' },
    currentSelection: null,
    restoreSelectionScrollPending: false,
    arsMappingWarnings: [],
    sasPanelExpanded: false,
    sasPanelCollapsed: false,
    historyPanelExpanded: false,
    downloadingJson: false,
    sasCache: {},
    programFolder: '',
    macroFolder: '',
    savingMacros: false,
    studies: null,
    folderFilter: null,
    workPathShown: '',
    runningPrograms: false,
    runningNow: {},
    runResults: {},
    afterSave: null,
    saveSubmitting: false,
    tocNoticeShown: false,
    tocNoticePending: false,
    saveConflictPending: false
  };

  var grid = null;
  var history = null;
  var dom = {};

  // -- tiny helpers --------------------------------------------------------

  function $(id) { return document.getElementById(id); }

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function clone(value) { return JSON.parse(JSON.stringify(value)); }

  /**
   * Program names are lower-case everywhere.
   *
   * The workbook stored them in mixed case (`t-TEAE-DBRW-SAF`) and that case
   * carried no meaning, but it is what generated filenames and SAS macro
   * names are derived from — and a file whose name differs from its metadata
   * only by case works on macOS and breaks on a case-sensitive filesystem.
   *
   * Only the program name. Dataset names, population flags, shell templates,
   * TLF numbers and anything inside a WHERE clause keep their case; those are
   * real SAS and clinical identifiers.
   */
  function normalizeProgramName(value) {
    return String(value || '').trim().toLowerCase();
  }

  /**
   * Lower-case every program name in a document.
   *
   * Returns how many it changed, so a load that had to migrate older metadata
   * can be surfaced as an unsaved change. Showing a lower-case name over a
   * file that still holds the upper-case one, and calling that "saved", is the
   * one outcome worth avoiding.
   */
  function normalizeProgramNamesInMetadata(metadata) {
    var changed = 0;
    ((metadata && metadata.reports) || []).forEach(function (report) {
      var normalized = normalizeProgramName(report.tab_program_name);
      if (normalized !== report.tab_program_name) changed++;
      report.tab_program_name = normalized;
    });
    return changed;
  }

  function normalizeTlfNumbersInMetadata(metadata) {
    var changed = 0;
    ((metadata && metadata.reports) || []).forEach(function (report) {
      var normalized = V.normalizeTlfNumber(report.tab_number);
      if (normalized !== report.tab_number) changed++;
      report.tab_number = normalized;
    });
    return changed;
  }

  function normalizeLegacyReportFields(metadata) {
    var changed = 0;
    ((metadata && metadata.reports) || []).forEach(function (report) {
      var breakVariable = V.normalizeBreakVariable(report.tab_breakvar);
      var spec = V.refreshAnalysisMacroNames(report.analysis_spec);
      if (breakVariable !== report.tab_breakvar) {
        report.tab_breakvar = breakVariable;
        changed++;
      }
      if (spec !== report.analysis_spec) {
        report.analysis_spec = spec;
        changed++;
      }
    });
    return changed;
  }

  function legacyMigrationMessage(count) {
    return count + ' report field' + (count === 1 ? ' was' : 's were') +
      ' updated from legacy jm_ names';
  }

  var activeProgress = null;

  // Keep the loading label and spinner in place; only update the number.
  function progressToast(label) {
    toast(label, 'loading');
    var labelNode = dom.toast.lastChild;
    var pct = document.createElement('span');
    pct.className = 'toast-pct';
    pct.setAttribute('aria-hidden', 'true');
    pct.textContent = '0%';
    dom.toast.appendChild(pct);
    dom.toast.classList.add('progress');
    var shown = 0;
    var target = 0;
    var timer = null;
    var hold = null;
    var stopped = false;
    var finishing = false;
    var finishPromise;
    var resolveFinish;
    var paintWaiters = [];

    function tick() {
      timer = null;
      if (stopped) return;
      shown += Math.max(1, Math.ceil((target - shown) / 4));
      shown = Math.min(shown, target);
      pct.textContent = shown + '%';
      paintWaiters = paintWaiters.filter(function (waiter) {
        if (shown >= waiter.target) { waiter.resolve(true); return false; }
        return true;
      });
      if (shown < target) timer = global.setTimeout(tick, 30);
      else if (finishing) hold = global.setTimeout(function () {
        hold = null;
        resolveFinish(true);
      }, 300);
    }
    function start() {
      if (timer === null && shown < target && !stopped) {
        timer = global.setTimeout(tick, 30);
      }
    }
    var controller = {
      set: function (fraction) {
        if (stopped || !isFinite(fraction)) return;
        var next = Math.max(0, Math.min(99, Math.floor(fraction * 100)));
        if (next <= target) return;
        target = next;
        start();
      },
      painted: function () {
        if (stopped) return Promise.resolve(false);
        if (shown >= target) return Promise.resolve(true);
        return new Promise(function (resolve) {
          paintWaiters.push({ target: target, resolve: resolve });
        });
      },
      finish: function () {
        if (finishPromise) return finishPromise;
        if (stopped) return Promise.resolve(false);
        finishing = true;
        target = 100;
        finishPromise = new Promise(function (resolve) { resolveFinish = resolve; });
        start();
        return finishPromise;
      },
      stop: function () {
        stopped = true;
        global.clearTimeout(timer);
        global.clearTimeout(hold);
        timer = hold = null;
        paintWaiters.forEach(function (waiter) { waiter.resolve(false); });
        paintWaiters = [];
        // Do not strand a caller if another toast replaces a completion hold.
        if (resolveFinish) resolveFinish(false);
      }
    };
    activeProgress = controller;
    return controller;
  }

  function toast(message, kind, action) {
    if (activeProgress) { activeProgress.stop(); activeProgress = null; }
    var node = dom.toast;
    node.textContent = '';
    node.className = 'toast' + (kind ? ' ' + kind : '');
    if (kind === 'loading' || kind === 'busy') {
      node.appendChild(statusSpinner());
    }
    node.appendChild(document.createTextNode(message));
    if (action) {
      var button = document.createElement('button');
      button.type = 'button';
      button.className = 'toast-action';
      button.textContent = action.label;
      button.addEventListener('click', function () {
        node.classList.remove('show');
        node.hidden = true;
        global.clearTimeout(toast._timer);
        action.run();
      });
      node.appendChild(button);
      node.classList.add('has-action');
    }
    node.hidden = false;
    void node.offsetWidth;              // reflow so the transition runs
    node.classList.add('show');
    global.clearTimeout(toast._timer);
    if (!action && (kind === 'loading' || kind === 'busy')) return;
    toast._timer = global.setTimeout(function () {
      node.classList.remove('show');
      global.setTimeout(function () { node.hidden = true; }, 220);
    }, action ? 12000 : (kind === 'err' ? 5200 : 2800));
  }

  function statusSpinner() {
    var spinner = document.createElement('span');
    spinner.className = 'status-spinner';
    spinner.setAttribute('aria-hidden', 'true');
    return spinner;
  }

  /* A loading toast only becomes visible if the browser gets to paint before
     synchronous work starts. Network-bound downloads yield on their own; the
     JSON card has to serialize the metadata file on the main thread. */
  function afterStatusPaint(work) {
    global.requestAnimationFrame(function () {
      global.setTimeout(work, 0);
    });
  }

  function setBusyStatus(node, message, className) {
    node.className = className || node.className;
    node.textContent = '';
    node.appendChild(statusSpinner());
    node.appendChild(document.createTextNode(message));
  }

  function download(filename, text, mime) {
    var blob = new Blob([text], { type: mime || 'application/json' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    global.setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
  }

  function base64ToBytes(value) {
    var binary = global.atob(value || '');
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return bytes;
  }

  function timestampForFilename(date) {
    date = date || new Date();
    function pad(value) { return String(value).padStart(2, '0'); }
    return String(date.getFullYear()) +
      pad(date.getMonth() + 1) +
      pad(date.getDate()) + '_' +
      pad(date.getHours()) +
      pad(date.getMinutes()) +
      pad(date.getSeconds());
  }

  function exportDateTime(date) {
    date = date || new Date();
    function pad(value) { return String(value).padStart(2, '0'); }
    return String(date.getFullYear()) +
      pad(date.getMonth() + 1) +
      pad(date.getDate()) + '_' +
      pad(date.getHours()) +
      pad(date.getMinutes());
  }

  function copyText(text) {
    if (global.navigator && global.navigator.clipboard &&
        global.navigator.clipboard.writeText) {
      return global.navigator.clipboard.writeText(text)
        .then(function () { return true; })
        .catch(function () { return legacyCopy(text); });
    }
    return Promise.resolve(legacyCopy(text));
  }

  function legacyCopy(text) {
    // execCommand is deprecated but is the only path that works over file://
    // in several browsers, which is one of the ways this tool gets opened.
    var area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.select();
    var ok = false;
    try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    document.body.removeChild(area);
    return ok;
  }

  /** The tail of a path — the full absolute path is noise in a sentence. */
  function shortPath(value) {
    var parts = String(value || '').split(/[\\/]/).filter(Boolean);
    return parts.slice(-2).join('/') || String(value || '');
  }

  function templateSpecs() {
    if (!state.templates) return [{ id: '' }];
    return state.templates.templates || [{ id: '' }];
  }

  function templateIds() {
    return templateSpecs().map(function (t) { return t.id; });
  }

  function reports() {
    return (state.metadata && state.metadata.reports) || [];
  }

  function validTab(tab) {
    return ['report', 'rows', 'analysis', 'preview', 'sas', 'history']
      .indexOf(tab) !== -1;
  }

  function savedSelectionIndex(selection) {
    var selected = (selection && selection.selected_tlf) || {};
    var number = V.normalizeTlfNumber(selected.tlf_number);
    var program = normalizeProgramName(selected.program_name);
    var list = reports();
    var found = -1;
    if (number && program) {
      list.some(function (report, index) {
        var match = V.normalizeTlfNumber(report.tab_number) === number &&
          normalizeProgramName(report.tab_program_name) === program;
        if (match) found = index;
        return match;
      });
      if (found !== -1) return found;
    }
    if (program) {
      list.some(function (report, index) {
        var match = normalizeProgramName(report.tab_program_name) === program;
        if (match) found = index;
        return match;
      });
      if (found !== -1) return found;
    }
    if (number) {
      list.some(function (report, index) {
        var match = V.normalizeTlfNumber(report.tab_number) === number;
        if (match) found = index;
        return match;
      });
    }
    return found;
  }

  function scrollSelectedReportToTop() {
    if (!dom.railTree || state.selected < 0) return;
    var selectedItem = dom.railTree.querySelector(
      '.rail-item[data-index="' + state.selected + '"]'
    );
    if (!selectedItem) return;
    var containerTop = dom.railTree.getBoundingClientRect().top;
    var itemTop = selectedItem.getBoundingClientRect().top;
    dom.railTree.scrollTop += itemTop - containerTop;
  }

  function scheduleSelectedReportScroll() {
    var frame = window.requestAnimationFrame || function (callback) {
      return window.setTimeout(callback, 0);
    };
    frame(function () {
      frame(scrollSelectedReportToTop);
    });
  }

  function prepareRestoredSelectionVisibility() {
    if (!state.restoreSelectionScrollPending || state.selected < 0) return;
    if (dom.reportFilter) dom.reportFilter.value = '';
    if (isCategoryView()) {
      state.groupBy = 'shell';
      if (dom.groupBy) dom.groupBy.value = state.groupBy;
    }
    var report = reports()[state.selected];
    if (!report) return;
    var key = groupKeyFor(report, reportStatus(report));
    if (key) state.railCollapsed[key] = false;
  }

  function currentReport() {
    var list = reports();
    return (state.selected >= 0 && state.selected < list.length)
      ? list[state.selected] : null;
  }

  function serialize() {
    return JSON.stringify(state.metadata);
  }

  function markDirty() {
    state.dirty = serialize() !== state.savedSnapshot;
    renderSaveState();
  }

  // -- change description (mirrors tlf_git.describe_changes) ---------------

  function describeChanges() {
    var before, after = state.metadata;
    try {
      before = JSON.parse(state.savedSnapshot || '{"reports":[]}');
    } catch (e) {
      before = { reports: [] };
    }
    var index = function (doc) {
      var out = {};
      ((doc && doc.reports) || []).forEach(function (r) {
        var key = V.text(r.tab_number) || V.text(r.tab_program_name);
        if (key) out[key] = r;
      });
      return out;
    };
    var a = index(before), b = index(after);
    var added = Object.keys(b).filter(function (k) { return !(k in a); });
    var removed = Object.keys(a).filter(function (k) { return !(k in b); });
    var changed = Object.keys(b).filter(function (k) {
      return (k in a) && JSON.stringify(a[k]) !== JSON.stringify(b[k]);
    });

    var lines = [];
    if (added.length) lines.push({ kind: 'add', text: 'Added ' + listing(added) });
    if (removed.length) lines.push({ kind: 'del', text: 'Removed ' + listing(removed) });
    changed.forEach(function (key) {
      var rowsBefore = (a[key].rows || []).length;
      var rowsAfter = (b[key].rows || []).length;
      var note = key;
      if (rowsBefore !== rowsAfter) {
        var delta = rowsAfter - rowsBefore;
        note += ' (' + (delta > 0 ? '+' : '') + delta + ' row' +
          (Math.abs(delta) === 1 ? '' : 's') + ')';
      }
      lines.push({ kind: 'edit', text: 'Edited ' + note });
    });

    var summary;
    if (!lines.length) summary = 'No changes';
    else {
      var parts = [];
      if (added.length) parts.push('added ' + listing(added));
      if (removed.length) parts.push('removed ' + listing(removed));
      if (changed.length) parts.push('edited ' + listing(changed));
      summary = parts.join('; ');
    }
    return { summary: summary.slice(0, 200), lines: lines };
  }

  function listing(keys, limit) {
    var max = limit || 2;
    var shown = keys.slice(0, max);
    var extra = keys.length - shown.length;
    return shown.join(', ') + (extra > 0 ? ' and ' + extra + ' more' : '');
  }

  // -- boot ----------------------------------------------------------------

  function boot() {
    Api.load().then(function (payload) {
      state.metadata = payload.metadata;
      state.schema = payload.schema;
      state.templates = payload.templates;
      state.projects = payload.projects;
      state.history = payload.history || [];
      state.git = payload.git || { available: false };
      state.gitSetup = payload.gitSetup || null;
      state.server = payload.server || null;
      state.studies = payload.studies || null;
      state.protocol = V.text(payload.protocol).trim();
      renderStudyNav();
      state.programFolder = (payload.server && payload.server.programFolder) || '';
      renderRunProgramsButton();
      state.userProfile = payload.userProfile || {
        configured: false,
        name: '',
        email: ''
      };
      state.currentSelection = payload.currentSelection || null;
      state.gitDismissed = Boolean(state.gitSetup &&
        state.gitSetup.continueWithoutGit);
      // Snapshot what is actually on disk first, then migrate, so older
      // metadata carrying upper-case program names shows up as an unsaved
      // change rather than as a silent difference from the file.
      state.savedSnapshot = serialize();
      state.migrated = normalizeProgramNamesInMetadata(state.metadata);
      state.numberMigrated = normalizeTlfNumbersInMetadata(state.metadata);
      state.legacyMigrated = normalizeLegacyReportFields(state.metadata);
      state.baseSha = (state.history[0] && state.history[0].sha) || '';
      start();
      if (Api.serverError) toast(serverErrorMessage(Api.serverError), 'err');
    }).catch(function (error) {
      dom.loadState.hidden = false;
      dom.appFrame.hidden = true;
      dom.loadState.innerHTML = '';
      dom.loadState.appendChild(el('span', null,
        'Could not load the TLF Studio file (' + (error.message || error) +
        '). Run "python tlf_studio.py" from the TLF_Studio folder.'));
    });
  }

  function start() {
    dom.loadState.hidden = true;
    dom.appFrame.hidden = false;

    // Shell template choices come from the templates file rather than being
    // duplicated in the schema, so adding a template is a one-file change.
    var shellField = fieldByKey('tab_shell_template');
    if (shellField) shellField.choices = templateIds();

    grid = new global.TLFGrid({
      head: dom.rowGridHead,
      body: dom.rowGridBody,
      fields: state.schema.row_fields,
      defaultCols: state.schema.row_default_columns,
      onChange: async function (rows, description, info) {
        var report = currentReport();
        if (!report) return;
        if (info && info.key === 'row_decimal') {
          var row = rows.find(function (item) { return item.order === info.order; });
          await offerDecimalToTable(report, row, info.before, info.value);
        }
        report.rows = rows;
        saveCurrentRowSelections();
        markDirty();
        renderAll();
      },
      onSelect: function () { renderInspector(); },
      onSelectionChange: function () {
        saveCurrentRowSelections();
        if (state.tab === 'preview') renderPreview();
      }
    });

    history = new global.TLFHistory({
      list: dom.historyList,
      detail: dom.historyDetail,
      status: dom.historyStatus,
      onRestore: restoreVersion,
      onView: function (commit) {
        return Api.version(commit.sha).then(function (payload) {
          return payload.content;
        });
      },
      onDiff: function (older, newer) {
        return Api.diff(older, newer).then(function (payload) {
          return payload.diff;
        });
      }
    });

    renderProjects();
    applyLabel();
    renderUserProfileMenu();
    renderMode();
    renderGitBanner();
    // Startup view: always open on the first TLF in the list, showing its
    // Preview, rather than restoring the last saved selection and tab.
    state.selected = reports().length ? 0 : -1;
    state.restoreSelectionScrollPending = false;
    state.tab = 'preview';
    prepareRestoredSelectionVisibility();
    markDirty();
    renderAll();
    switchTab(state.tab);
    refreshHistoryView();

    if (state.migrated || state.numberMigrated || state.legacyMigrated) {
      var messages = [];
      if (state.migrated) {
        messages.push(state.migrated + ' program name' +
          (state.migrated === 1 ? ' was' : 's were') + ' lower-cased');
      }
      if (state.numberMigrated) {
        messages.push(state.numberMigrated + ' TLF number' +
          (state.numberMigrated === 1 ? ' was' : 's were') + ' padded');
      }
      if (state.legacyMigrated) messages.push(legacyMigrationMessage(state.legacyMigrated));
      toast(messages.join('; ') + ' — Save to write that to the file');
    }
  }

  function fieldByKey(key) {
    var fields = (state.schema && state.schema.tab_fields) || [];
    return fields.filter(function (f) { return f.key === key; })[0];
  }

  // Where versions are being kept: 'git', 'files' (dated copies under
  // data/versions/ when Git cannot be used) or 'off' (no server at all).
  // Everything downstream asks this rather than asking about Git, because to
  // the person editing, "there is history" is the only distinction that
  // matters.
  function versionMode() {
    if (!Api.connected) return 'off';
    if (state.git && state.git.available) return 'git';
    if (state.git && state.git.storage === 'off') return 'off';
    return 'files';
  }

  function versionsOn() { return versionMode() !== 'off'; }

  // History ▸ Import and Export: say where Save writes, or that nothing is
  // saved in standalone mode. Edits never reach disk before Save.
  function renderSaveNote() {
    var note = dom.historySaveNote;
    if (!note) return;
    note.textContent = '';
    if (!Api.connected) {
      note.textContent = 'Standalone mode: nothing is saved. Use Download ' +
        'under TLF Studio JSON File above to keep your edits.';
      return;
    }
    var file = (state.server && state.server.metadataFile) ||
      (Api.server && Api.server.metadataFile);
    if (!file && state.server && state.server.workDir) {
      var sep = state.server.workDir.indexOf('\\') !== -1 ? '\\' : '/';
      file = state.server.workDir + sep + 'data' + sep + 'tlf_metadata.json';
    }
    note.appendChild(document.createTextNode('Your edits stay in this window until you '));
    note.appendChild(el('strong', null, 'Save'));
    note.appendChild(document.createTextNode('. Save writes '));
    var path = el('span', 'mono', file || 'the TLF Studio file in your work folder');
    path.id = 'filePathLabel';
    dom.filePathLabel = path;
    note.appendChild(path);
    note.appendChild(document.createTextNode(' and records a version.'));
  }

  function renderMode() {
    renderSaveNote();
    if (Api.connected) {
      var missingTemplates = state.server &&
        Number(state.server.templateCount || 0) === 0;
      if (missingTemplates) {
        dom.modeBanner.hidden = false;
        if (dom.modeBannerMark) dom.modeBannerMark.textContent = 'templates missing';
        dom.modeBannerText.textContent =
          'Hand-written templates were not found at ' +
          ((state.server && state.server.templateDir) || 'templates') +
          '; template-backed reports cannot be generated.';
      } else {
        dom.modeBanner.hidden = true;
        if (dom.modeBannerMark) dom.modeBannerMark.textContent = 'standalone';
      }
      dom.footState.textContent = 'saving to ' + shortPath(
        (Api.server && Api.server.metadataFile) || 'data/tlf_metadata.json');
      if (versionMode() === 'git') {
        dom.footState.textContent += ' · versions on';
      } else if (versionMode() === 'files') {
        dom.footState.textContent += ' · versions: local snapshots';
      } else {
        dom.footState.textContent += ' · versions off (' +
          ((state.git && state.git.error) || 'no Git') + ')';
      }
      return;
    }
    dom.modeBanner.hidden = false;
    if (dom.modeBannerMark) dom.modeBannerMark.textContent = 'standalone';
    dom.modeBannerText.textContent =
      'The TLF Studio server is not running, so edits cannot be written to ' +
      'disk and there is no version history. Save will download a copy ' +
      'instead. Start the server with: python tlf_studio.py';
    dom.footState.textContent = 'standalone — Save downloads a copy';
  }

  // -- Git setup ------------------------------------------------------------
  //
  // Missing Git is a setup problem, so it is said once at startup rather than
  // discovered at the moment somebody saves. Editing is never blocked by it.
  //
  // Nothing installs on its own: the server refuses to run an installer
  // without a request, and the only thing that makes that request is the
  // button below.

  /** How long to keep checking after starting an installer we cannot observe. */
  var POLL_INTERVAL_MS = 5000;
  var POLL_ATTEMPTS = 60;              // ~5 minutes

  function gitMissing() {
    if (!Api.connected) return false;   // standalone cannot see the machine
    if (state.gitSetup) return !!state.gitSetup.required;
    return state.git && state.git.installed === false;
  }

  function renderGitBanner() {
    if (!gitMissing() || state.gitDismissed) {
      dom.gitBanner.hidden = true;
      return;
    }
    var setup = state.gitSetup || {};
    var hint = setup.hint || {};

    setBanner('warn', 'versions: local snapshots',
      'Git is not available here, so every save keeps a dated copy in ' +
      'data/versions/ instead. History, compare and restore all work. ' +
      'Installing Git adds proper version control — shared history, ' +
      'branches, and the same file under your other tools.');

    dom.btnInstallGit.hidden = setup.canAttemptInstall === false;
    dom.btnInstallGit.disabled = false;
    dom.btnInstallGit.textContent = 'Install Git';
    dom.btnRecheckGit.hidden = true;
    dom.btnDismissGit.hidden = false;
    dom.btnDismissGit.textContent = 'Continue without Git';

    // With no package manager to drive, the steps are the whole answer.
    showSteps(setup.canAttemptInstall === false ? hint.steps : null);
  }

  function setBanner(kind, mark, text, busy) {
    dom.gitBanner.hidden = false;
    dom.gitBanner.className = 'banner banner-' + kind + (busy ? ' banner-busy' : '');
    dom.gitBannerMark.textContent = mark;
    dom.gitBannerText.textContent = '';
    if (busy) dom.gitBannerText.appendChild(statusSpinner());
    dom.gitBannerText.appendChild(document.createTextNode(text));
  }

  function showSteps(steps) {
    dom.gitBannerSteps.innerHTML = '';
    if (!steps || !steps.length) {
      dom.gitBannerSteps.hidden = true;
      return;
    }
    steps.forEach(function (step) {
      dom.gitBannerSteps.appendChild(el('li', null, step));
    });
    dom.gitBannerSteps.hidden = false;
  }

  function installGit() {
    dom.btnInstallGit.disabled = true;
    dom.btnInstallGit.textContent = 'Installing…';
    showSteps(null);
    var hint = (state.gitSetup && state.gitSetup.hint) || {};
    setBanner('warn', 'installing',
      'Installing Git with ' + (hint.method || 'the system installer') +
      '. This can take a minute.', true);

    Api.installGit()
      .then(function (payload) {
        applyGitState(payload);
        if (payload.ok) {
          gitInstalled();
          return;
        }
        // Not installed yet. On macOS this is the normal answer: Apple's
        // installer opened in its own window and we cannot see it finish.
        var install = payload.install || {};
        setBanner('warn', install.pending ? 'finishing' : 'action needed',
          install.message || 'Git could not be installed automatically.',
          !!install.pending);
        showSteps(install.manualSteps);
        dom.btnInstallGit.disabled = false;
        dom.btnInstallGit.textContent = 'Try again';
        dom.btnRecheckGit.hidden = false;
        if (install.pending) startGitPoll();
      })
      .catch(function (error) {
        setBanner('warn', 'install failed',
          'Could not install Git: ' + (error.message || error));
        showSteps(((state.gitSetup || {}).hint || {}).steps);
        dom.btnInstallGit.disabled = false;
        dom.btnInstallGit.textContent = 'Try again';
        dom.btnRecheckGit.hidden = false;
      });
  }

  function applyGitState(payload) {
    if (!payload) return;
    if (payload.git) state.git = payload.git;
    if (payload.gitSetup) {
      state.gitSetup = payload.gitSetup;
      state.gitDismissed = Boolean(payload.gitSetup.continueWithoutGit);
    }
    if (payload.history) state.history = payload.history;
  }

  function gitInstalled() {
    stopGitPoll();
    setBanner('ok', 'version history on',
      'Git installed. Version history is on.');
    dom.btnInstallGit.hidden = true;
    dom.btnRecheckGit.hidden = true;
    dom.btnDismissGit.textContent = 'Dismiss';
    showSteps(null);

    // Versioning is live from here, so the rest of the interface has to catch
    // up: the repository exists now where a moment ago it did not.
    reloadHistory();
    renderAll();
    toast('Git installed. Version history is on.');
    global.setTimeout(function () {
      if (!gitMissing()) dom.gitBanner.hidden = true;
    }, 6000);
  }

  /**
   * Keep checking after an installer we cannot observe.
   *
   * Bounded on purpose: a timer that runs forever because somebody cancelled
   * an installer half an hour ago is its own small bug.
   */
  function startGitPoll() {
    stopGitPoll();
    var attempts = 0;
    state.gitPoll = global.setInterval(function () {
      attempts++;
      if (attempts > POLL_ATTEMPTS) {
        stopGitPoll();
        setBanner('warn', 'still missing',
          'Git still has not appeared. Finish the installer, then press ' +
          'Check again.');
        return;
      }
      recheckGit(true);
    }, POLL_INTERVAL_MS);
  }

  function stopGitPoll() {
    if (state.gitPoll) {
      global.clearInterval(state.gitPoll);
      state.gitPoll = null;
    }
  }

  function recheckGit(quiet) {
    return Api.refreshState().then(function (payload) {
      applyGitState(payload);
      if (!gitMissing()) {
        gitInstalled();
        return true;
      }
      if (!quiet) {
        toast('Git is still not available', 'err');
      }
      return false;
    }).catch(function (error) {
      if (!quiet) toast('Could not check: ' + (error.message || error), 'err');
      return false;
    });
  }

  // -- report validation ---------------------------------------------------

  function reportStatus(report) {
    var numbers = reports().map(function (r) { return r.tab_number; });
    var issues = V.validateReport(report, numbers, templateSpecs(), reports().map(function (r) { return r.tab_program_name; }));
    return { issues: issues, summary: V.summarize(issues) };
  }

  function analysisStatus(report) {
    var spec = V.normalizeReport(report).analysis_spec || {};
    return V.summarizeAnalysisSpec(spec);
  }

  // -- left rail -----------------------------------------------------------

  function renderProjects() {
    // The visible project picker was removed from the nav; project data is
    // still loaded and kept in state, so this is a no-op when the control is
    // absent rather than a hard failure.
    var select = dom.projectSelect;
    if (!select) return;
    select.innerHTML = '';
    var list = (state.projects && state.projects.projects) || [];
    if (!list.length) list = [{ id: 'default', label: 'Default project' }];
    list.forEach(function (project) {
      var option = document.createElement('option');
      option.value = project.id;
      option.textContent = project.label || project.id;
      select.appendChild(option);
    });
    select.value = (state.projects && state.projects.active) || list[0].id;
    // Only one metadata file ships today; the selector is present so adding a
    // second study is a data change rather than a UI change.
    select.disabled = list.length < 2;
  }

  // Navigator group for reports whose Shell template field is empty.
  var NO_SHELL_GROUP = 'No shell template';

  function groupKeyFor(report, status) {
    if (isCategoryView()) return '';
    if (state.groupBy === 'none') return '';
    if (state.groupBy === 'shell') {
      return V.text(report.tab_shell_template) || NO_SHELL_GROUP;
    }
    if (state.groupBy === 'dataset') {
      var datasets = report.tab_datasets || [];
      return datasets.length ? datasets.join(' | ') : 'No dataset';
    }
    if (state.groupBy === 'state') {
      return { ok: 'Ready to generate', warning: 'With warnings',
               error: 'With errors' }[status.summary.status];
    }
    return '';
  }

  function isCategoryView() {
    return state.groupBy === 'tables' ||
           state.groupBy === 'listings' ||
           state.groupBy === 'figures';
  }

  function categoryEmptyMessage() {
    return {
      tables: 'No tables found.',
      listings: 'No listings found.',
      figures: 'No figures found.'
    }[state.groupBy] || '';
  }

  function reportCategory(report) {
    var program = normalizeProgramName(report.tab_program_name);
    var prefix = program.charAt(0);

    if (prefix === 't') return 'tables';
    if (prefix === 'l') return 'listings';
    if (prefix === 'f') return 'figures';

    return 'other';
  }

  function reportSelectionKey(report) {
    return normalizeProgramName(report && report.tab_program_name) ||
      V.text(report && report.tab_number);
  }

  function isReportChecked(report) {
    var key = reportSelectionKey(report);
    if (!key) return false;
    if (!Object.prototype.hasOwnProperty.call(state.selectedReports, key)) {
      return V.text(report.tab_study_status).trim().toLowerCase() !== 'not_applicable';
    }
    return state.selectedReports[key] === true;
  }

  function setReportChecked(report, checked) {
    var key = reportSelectionKey(report);
    if (!key) return;
    state.selectedReports[key] = checked === true;
    renderSelectControl();
  }

  function allReportsSelected() {
    var list = reports();
    return list.length > 0 && list.every(function (report) {
      return isReportChecked(report);
    });
  }

  function selectedReportCount() {
    return reports().filter(function (report) {
      return isReportChecked(report);
    }).length;
  }

  function setAllReportsChecked(checked) {
    state.selectedReports = {};
    reports().forEach(function (report) {
      var key = reportSelectionKey(report);
      if (key) state.selectedReports[key] = checked === true;
    });
    renderRail();
    renderSelectControl();
  }

  function renderSelectControl() {
    if (!dom.btnSelectAll) return;
    var total = reports().length;
    var count = selectedReportCount();
    var allSelected = total > 0 && count === total;

    dom.btnSelectAll.textContent = allSelected ? 'Deselect All' : 'Select All';
    dom.btnSelectAll.setAttribute('aria-pressed', allSelected ? 'true' : 'false');
    dom.btnSelectAll.title = allSelected ? 'Deselect all TLFs' : 'Select all TLFs';
  }

  function rowSelectionMapForReport(report) {
    var key = reportSelectionKey(report);
    if (!key) return {};
    var current = state.selectedRowsByReport[key] || {};
    var next = {};
    (report && report.rows || []).forEach(function (row) {
      var order = String(row.order);
      next[order] = Object.prototype.hasOwnProperty.call(current, order)
        ? current[order] === true
        : true;
    });
    state.selectedRowsByReport[key] = next;
    return next;
  }

  function saveCurrentRowSelections() {
    if (!grid || state.selected < 0) return;
    var report = reports()[state.selected];
    var key = reportSelectionKey(report);
    if (!key || !grid.getSelectionMap) return;
    state.selectedRowsByReport[key] = grid.getSelectionMap();
  }

  function renderRail() {
    var tree = dom.railTree;
    var filter = (dom.reportFilter.value || '').trim().toLowerCase();
    tree.innerHTML = '';

    var list = reports();
    var groups = [];
    var byKey = {};
    var shown = 0;
    var totalRows = 0;
    var totalIssues = 0;

    list.forEach(function (report, index) {
      var status = reportStatus(report);
      totalRows += (report.rows || []).length;
      totalIssues += status.summary.errors + status.summary.warnings;

      if (isCategoryView() && reportCategory(report) !== state.groupBy) {
        return;
      }

      var haystack = [report.tab_number, report.tab_program_name,
                      report.tab_shell_template,
                      (report.tab_datasets || []).join(' '),
                      (report.rows || []).map(function (r) {
                        return r.row_text + ' ' + r.row_var;
                      }).join(' ')].join(' ').toLowerCase();
      if (!reportInFolderFilter(sasFileName(report), state.folderFilter)) return;
      if (filter && haystack.indexOf(filter) === -1) return;
      shown++;

      var key = groupKeyFor(report, status);
      if (!(key in byKey)) {
        byKey[key] = { key: key, items: [] };
        groups.push(byKey[key]);
      }
      byKey[key].items.push({ report: report, index: index, status: status });
    });

    dom.statReports.textContent = String(list.length);
    dom.statRows.textContent = String(totalRows);
    dom.statIssues.textContent = String(totalIssues);
    renderSelectControl();

    if (!shown) {
      var categoryMessage = categoryEmptyMessage();
      var message = filter ? 'No reports match “' + filter + '”.'
        : (state.folderFilter
          ? 'No TLF programs from the metadata were found in ' + state.folderFilter.folder + '.'
          : categoryMessage || (list.length
            ? 'No reports match.'
            : 'No reports yet. Use “+ New”.'));
      tree.appendChild(el('div', 'rail-empty', message));
      return;
    }

    if (state.groupBy === 'shell' && byKey[NO_SHELL_GROUP]) {
      // Reports without a template go last, after the named shells.
      groups = groups.filter(function (group) { return group.key !== NO_SHELL_GROUP; })
        .concat([byKey[NO_SHELL_GROUP]]);
    }

    groups.forEach(function (group) {
      if (group.key) {
        var collapsed = !!state.railCollapsed[group.key];
        var head = el('button', 'rail-group' + (collapsed ? ' is-collapsed' : ''));
        head.type = 'button';
        if (state.groupBy === 'shell' && group.key === NO_SHELL_GROUP) {
          head.title = 'Reports whose Shell template field is empty';
        }
        head.appendChild(el('span', 'rail-group-chevron', '▾'));
        head.appendChild(el('span', 'rail-group-name', group.key));
        head.appendChild(el('span', 'rail-group-count mono',
          String(group.items.length)));
        head.addEventListener('click', function () {
          state.railCollapsed[group.key] = !state.railCollapsed[group.key];
          renderRail();
        });
        tree.appendChild(head);
        if (collapsed) return;
      }
      group.items.forEach(function (entry) {
        tree.appendChild(buildRailItem(entry));
      });
    });

    if (state.restoreSelectionScrollPending) {
      state.restoreSelectionScrollPending = false;
      scheduleSelectedReportScroll();
    }
  }

  function playCompletionSound(ok) {
    try {
      // Load once even if the settings dialog has not been opened this session.
      if (!state.runSettings) {
        Api.runSettings().then(function (payload) {
          state.runSettings = payload.settings || {};
          playCompletionSound(ok);
        }).catch(function () {});
        return;
      }
      if (state.runSettings.completionSound === false) return;
      var Audio = global.AudioContext || global.webkitAudioContext;
      if (!Audio) return;
      var audio = playCompletionSound.context || (playCompletionSound.context = new Audio());
      function play() {
        try {
          function tone(start, duration, frequency) {
            var oscillator = audio.createOscillator();
            var gain = audio.createGain();
            oscillator.type = 'sine';
            oscillator.frequency.setValueAtTime(frequency, start);
            gain.gain.setValueAtTime(0, start);
            gain.gain.linearRampToValueAtTime(0.12, start + 0.01);
            gain.gain.linearRampToValueAtTime(0, start + duration);
            oscillator.connect(gain);
            gain.connect(audio.destination);
            oscillator.onended = function () { oscillator.disconnect(); gain.disconnect(); };
            oscillator.start(start);
            oscillator.stop(start + duration);
          }
          var start = audio.currentTime;
          tone(start, ok ? 0.18 : 0.15, ok ? 880 : 440);
          if (!ok) tone(start + 0.23, 0.15, 440);
        } catch (error) {} // Audio is optional; never interrupt completion handling.
      }
      if (audio.state === 'suspended') audio.resume().then(play).catch(function () {});
      else play();
    } catch (error) {} // Unsupported or blocked audio stays silent.
  }

  function buildRailItem(entry) {
    var item = el('div', 'rail-item' +
      (entry.index === state.selected ? ' is-selected' : ''));
    item.setAttribute('role', 'button');
    item.tabIndex = 0;
    item.dataset.index = entry.index;
    item.dataset.program = sasFileName(entry.report);

    var dot = el('span', 'rail-dot ' + entry.status.summary.status);
    dot.title = entry.status.summary.status === 'ok' ? 'Ready to generate'
      : entry.status.summary.errors + ' error(s), ' +
        entry.status.summary.warnings + ' warning(s)';
    var checkbox = document.createElement('input');
    checkbox.type = 'checkbox';
    checkbox.className = 'rail-check';
    checkbox.checked = isReportChecked(entry.report);
    checkbox.setAttribute('aria-label', 'Select ' +
      (entry.report.tab_program_name || entry.report.tab_number || 'report'));
    checkbox.addEventListener('click', function (event) {
      event.stopPropagation();
    });
    checkbox.addEventListener('change', function (event) {
      event.stopPropagation();
      setReportChecked(entry.report, checkbox.checked);
      if (entry.index !== state.selected) {
        selectReport(entry.index);
        var current = dom.railTree.querySelector('.rail-item[data-index="' + entry.index + '"] .rail-check');
        if (current) current.focus();
      }
    });
    item.appendChild(checkbox);
    item.appendChild(dot);

    var body = el('span', 'rail-item-body');
    body.appendChild(el('span', 'rail-number mono',
      entry.report.tab_number || '(no number)'));
    body.appendChild(el('span', 'rail-program mono',
      entry.report.tab_program_name || '—'));
    item.appendChild(body);
    if (state.runningNow[item.dataset.program]) {
      var marker = el('span', 'rail-running');
      marker.setAttribute('role', 'status');
      marker.appendChild(statusSpinner());
      marker.appendChild(document.createTextNode('Running...'));
      item.appendChild(marker);
    }
    if (V.text(entry.report.tab_study_status).trim().toLowerCase() === 'not_applicable') {
      var badge = el('span', 'rail-rows mono', 'N/A');
      badge.title = V.text(entry.report.tab_study_status_reason);
      item.appendChild(badge);
    }

    var run = state.runResults[sasFileName(entry.report)];
    if (!state.runningNow[item.dataset.program] && run && run.issues) {
      var counts = el('span', 'rail-counts mono');
      var countLabel = run.issues.errors + ' errors, ' + run.issues.warnings + ' warnings';
      counts.setAttribute('aria-label', countLabel);
      counts.title = run.issues.errors + ' errors · ' + run.issues.warnings +
        ' warnings · ' + (run.log || '');
      ['errors', 'warnings'].forEach(function (kind, index) {
        if (index) counts.appendChild(el('span', 'rail-count-sep', '|'));
        var value = run.issues[kind];
        var count = el('span', 'rail-count' + (value === 0 ? ' is-zero' : ''));
        var dot = el('span', 'rail-count-dot ' + (index ? 'is-warning' : 'is-error'));
        dot.setAttribute('aria-hidden', 'true');
        count.appendChild(dot);
        count.appendChild(document.createTextNode(String(value)));
        counts.appendChild(count);
      });
      item.appendChild(counts);
    } else if (!state.runningNow[item.dataset.program] && run && (run.status === 'missing' || run.status === 'ambiguous')) {
      item.appendChild(el('span', 'rail-rows mono', run.status));
    }

    item.appendChild(el('span', 'rail-rows mono',
      String((entry.report.rows || []).length)));

    item.addEventListener('click', function () {
      selectReport(entry.index);
      if (global.matchMedia && global.matchMedia('(max-width: 1080px)').matches) {
        closeRail();
      }
    });
    item.addEventListener('keydown', function (event) {
      if (event.target !== item) return;
      if (event.key !== 'Enter' && event.key !== ' ') return;
      event.preventDefault();
      selectReport(entry.index);
    });
    return item;
  }

  function updateRailRunning() {
    Array.prototype.forEach.call(dom.railTree.querySelectorAll('.rail-item[data-program]'), function (item) {
      var active = !!state.runningNow[item.dataset.program];
      var marker = item.querySelector('.rail-running');
      if (active && !marker) {
        marker = el('span', 'rail-running');
        marker.setAttribute('role', 'status');
        marker.appendChild(statusSpinner());
        marker.appendChild(document.createTextNode('Running...'));
        var body = item.querySelector('.rail-item-body');
        item.insertBefore(marker, body.nextSibling);
      } else if (!active && marker) {
        item.removeChild(marker);
      }
      var counts = item.querySelector('.rail-counts');
      if (counts && active) counts.hidden = true;
      else if (counts && !state.runningPrograms) counts.hidden = false;
    });
  }

  // -- centre: report editor -----------------------------------------------

  function joinProgramPath(folder, fileName) {
    var separator = folder.indexOf('\\') !== -1 ? '\\' : '/';
    return folder.replace(/[\\/]+$/, '') + separator + fileName;
  }

  function folderFromPathInput(value) {
    var folder = value.trim().replace(/[\\/]+$/, '');
    if (/\.sas$/i.test(folder)) {
      var slash = Math.max(folder.lastIndexOf('/'), folder.lastIndexOf('\\'));
      folder = slash < 0 ? '' : folder.slice(0, slash + 1);
      folder = folder.replace(/[\\/]+$/, '');
    }
    // Preserve absolute roots after removing a filename or trailing separator.
    if (!folder && /^[\\/]/.test(value.trim())) return value.trim().charAt(0);
    if (/^[a-z]:$/i.test(folder)) return folder + '\\';
    return folder;
  }

  function reportInFolderFilter(fileName, filter) {
    return filter === null || Object.prototype.hasOwnProperty.call(
      filter.names, fileName.toLowerCase());
  }

  function renderWorkHead() {
    var report = currentReport();
    var folder = runFolder() || 'generated';
    state.workPathShown = report ? joinProgramPath(folder, sasFileName(report)) : '';
    dom.workPath.value = state.workPathShown;
    dom.workPath.title = state.workPathShown;
    dom.workPath.readOnly = !Api.connected;
    dom.workPath.placeholder = report ? '' : 'No report selected';
    if (!report) {
      dom.workTitle.textContent = '—';
      dom.workMeta.innerHTML = '';
      dom.btnDuplicateReport.disabled = true;
      dom.btnDeleteReport.disabled = true;
      return;
    }
    dom.btnDuplicateReport.disabled = false;
    dom.btnDeleteReport.disabled = false;

    var n = V.normalizeReport(report);
    var status = reportStatus(report);
    dom.workTitle.textContent = report.tab_number || '(no TLF number)';

    dom.workMeta.innerHTML = '';
    dom.workMeta.appendChild(el('span', 'chip mono',
      report.tab_program_name || 'no program name'));
    dom.workMeta.appendChild(el('span', 'chip mono',
      (n.tab_datasets || []).join(' | ') || 'no datasets'));
    dom.workMeta.appendChild(el('span', 'chip mono',
      (n.rows || []).length + ' rows'));
    var pill = el('span', 'pill pill-' + status.summary.status,
      status.summary.status === 'ok' ? 'ready'
        : (status.summary.status === 'error'
            ? status.summary.errors + ' error' + (status.summary.errors > 1 ? 's' : '')
            : status.summary.warnings + ' warning' + (status.summary.warnings > 1 ? 's' : '')));
    dom.workMeta.appendChild(pill);
    var analysis = analysisStatus(report);
    var analysisCount = analysis.errors + analysis.review;
    dom.workMeta.appendChild(el('span',
      'pill ' + (analysis.status === 'complete' ? 'pill-ok' : 'pill-warning'),
      analysis.status === 'complete'
        ? 'analytically complete'
        : analysisCount + ' analysis spec' + (analysisCount === 1 ? '' : 's') +
          ' required'));
  }

  function commitWorkPath() {
    var value = dom.workPath.value.trim();
    if (!Api.connected || value === state.workPathShown) return;
    if (!value) {
      state.folderFilter = null;
      renderRail();
      renderWorkHead();
      return;
    }
    return Api.programFolderFiles(folderFromPathInput(value)).then(function (payload) {
      var names = Object.create(null);
      payload.files.forEach(function (name) { names[name.toLowerCase()] = true; });
      state.folderFilter = { folder: payload.folder, names: names };
      state.programFolder = payload.folder;
      renderRunProgramsButton();
      var report = currentReport();
      if (report && !reportInFolderFilter(sasFileName(report), state.folderFilter)) {
        var first = reports().findIndex(function (item) {
          return reportInFolderFilter(sasFileName(item), state.folderFilter);
        });
        if (first !== -1) {
          selectReport(first);
          return;
        }
      }
      renderRail();
      renderWorkHead();
    }).catch(function (error) {
      toast('Could not read folder: ' + error.message, 'err');
      dom.workPath.value = state.workPathShown;
    });
  }

  function renderRtfButton() {
    var report = currentReport();
    var run = report && state.runResults[sasFileName(report)];
    dom.reportRtfBar.hidden = !(Api.connected && run && run.rtf);
    dom.btnDownloadRtf.title = run && run.rtf ? run.rtf : '';
  }

  function downloadReportRtf() {
    var report = currentReport();
    if (!report || dom.btnDownloadRtf.disabled) return;
    var name = sasFileName(report);
    var run = state.runResults[name];
    dom.btnDownloadRtf.disabled = true;
    Api.downloadRtf(name, run && run.folder).then(function (result) {
      download(result.fileName, base64ToBytes(result.content), 'application/rtf');
    }).catch(function (error) {
      toast('Could not download output: ' + (error.message || error), 'err');
    }).finally(function () {
      dom.btnDownloadRtf.disabled = false;
    });
  }

  function renderReportFields() {
    renderRtfButton();
    var report = currentReport();
    if (!report) {
      dom.reportFields.innerHTML = '';
      dom.reportFields.appendChild(el('div', 'rail-empty',
        'Pick a report on the left, or create one with “+ New”.'));
      return;
    }
    var status = reportStatus(report);
    Fields.render({
      host: dom.reportFields,
      fields: state.schema.tab_fields,
      groups: state.schema.field_groups || {},
      record: report,
      effectiveRecord: V.normalizeReport(report),
      issues: status.issues.filter(function (i) {
        return i.row === null || i.row === undefined;
      }),
      openState: state.reportGroupState,
      onChange: function (key, value, field, problem) {
        if (problem === 'not-a-number') {
          toast(field.label + ' must be a number', 'err');
          return;
        }
        report[key] = key === 'tab_program_name'
          ? normalizeProgramName(value)
          : (key === 'tab_number' ? V.normalizeTlfNumber(value) : value);
        if (key === 'tab_breakvar') report[key] = V.normalizeBreakVariable(value);
        markDirty();
        renderAll();
      }
    });
    if (!report.tab_shell_template && V.inferredTemplate) {
      var suggestion = V.inferredTemplate(V.normalizeReport(report));
      if (suggestion.id) {
        var hint = el('div', 'field-hint',
          'Suggested Shell Template: ' + suggestion.id +
          ' (' + suggestion.reason + ') ');
        var apply = document.createElement('button');
        apply.type = 'button';
        apply.textContent = 'Apply';
        apply.addEventListener('click', function () {
          report.tab_shell_template = suggestion.id;
          markDirty();
          renderAll();
        });
        hint.appendChild(apply);
        dom.reportFields.appendChild(hint);
      }
    }

    /* Titles go above Identification: the title is one of the first things
       anyone writes for a new TLF, and it is what the report is recognised by.
       Footnotes stay at the bottom, where they sit on the printed page. */
    renderLineList(report, 'titles', state.schema.title_fields || [],
      'Titles', 'title_text', status, 'top');
    renderLineList(report, 'footnotes', state.schema.footnote_fields || [],
      'Footnotes', 'footnote_text', status, 'bottom');
  }

  /**
   * The editor for titles and footnotes.
   *
   * They are ordered lists of one-line records, which is neither a scalar
   * field (what Fields.render draws) nor big enough to deserve the row grid.
   * So: one line per entry, the text field taking the room and the small
   * controlled values beside it, with the same up/down/remove verbs the rows
   * toolbar uses. Order is position in the list — moving a line is what
   * renumbering means here.
   *
   * `where` is 'top' or 'bottom' — the schema-driven groups are already in the
   * host by the time this runs, so a card that belongs above them has to be
   * inserted rather than appended.
   */
  function renderLineList(report, key, fields, heading, textKey, status, where) {
    if (!fields.length) return;

    var records = asList(report[key]);
    var open = state.reportGroupState[key] !== false;

    var section = el('section', 'fgroup' + (open ? ' is-open' : ''));
    section.dataset.listGroup = key;
    var head = el('button', 'fgroup-head');
    head.type = 'button';
    head.setAttribute('aria-expanded', open ? 'true' : 'false');
    head.appendChild(el('span', 'fgroup-chevron', '▸'));
    head.appendChild(el('span', 'fgroup-title', heading));
    head.appendChild(el('span', 'fgroup-count mono',
      records.length ? String(records.length) : ''));
    head.addEventListener('click', function () {
      state.reportGroupState[key] = !open;
      renderReportFields();
    });
    section.appendChild(head);

    var body = el('div', 'fgroup-body');

    if (!records.length) {
      body.appendChild(el('p', 'line-empty',
        'None — this report takes its ' + heading.toLowerCase() +
        ' from the study TOC.'));
    }

    records.forEach(function (record, index) {
      var line = el('div', 'line-row');
      line.dataset.list = key;
      line.dataset.index = index;
      line.appendChild(el('span', 'line-order mono', String(index + 1)));

      fields.forEach(function (field) {
        var isText = field.key === textKey;
        var control;

        if (field.choices && field.choices.length) {
          control = el('select', 'line-select mono');
          field.choices.forEach(function (choice) {
            var option = el('option', null, choice);
            option.value = choice;
            control.appendChild(option);
          });
          control.value = V.text(record[field.key]) || field.default ||
                          field.choices[0];
        } else {
          control = el('input', 'line-input' + (isText ? ' is-text' : ''));
          control.type = 'text';
          control.value = record[field.key] === undefined
            ? '' : String(record[field.key]);
          if (field.placeholder) control.placeholder = field.placeholder;
        }

        control.dataset.lineField = field.key;
        if (isText) control.dataset.field = field.key;
        control.setAttribute('aria-label', field.label + ', ' +
          heading.toLowerCase().replace(/s$/, '') + ' ' + (index + 1));
        control.addEventListener('change', function () {
          var value = this.value.trim();
          if (value === '') delete record[field.key];
          else record[field.key] = value;
          markDirty();
          renderAll();
        });
        line.appendChild(control);
      });

      var move = function (label, title, delta) {
        var button = el('button', 'btn btn-xs', label);
        button.type = 'button';
        button.title = title;
        button.disabled = (delta < 0 && index === 0) ||
                          (delta > 0 && index === records.length - 1);
        button.addEventListener('click', function () {
          var target = index + delta;
          records.splice(target, 0, records.splice(index, 1)[0]);
          renumber(records);
          markDirty();
          renderAll();
        });
        return button;
      };
      line.appendChild(move('↑', 'Move up', -1));
      line.appendChild(move('↓', 'Move down', 1));

      var remove = el('button', 'btn btn-xs btn-danger', '×');
      remove.type = 'button';
      remove.title = 'Remove this line';
      remove.addEventListener('click', function () {
        records.splice(index, 1);
        renumber(records);
        if (!records.length) delete report[key];
        markDirty();
        renderAll();
      });
      line.appendChild(remove);

      body.appendChild(line);
    });

    var issues = status.issues.filter(function (issue) {
      return issue.field && issue.field.indexOf(fields[0].key.split('_')[0]) === 0;
    });
    issues.forEach(function (issue) {
      body.appendChild(el('p', 'line-issue', issue.message));
    });

    var add = el('button', 'btn btn-xs', '+ ' + heading.replace(/s$/, ''));
    add.type = 'button';
    add.addEventListener('click', function () {
      var record = { order: records.length + 1 };
      fields.forEach(function (field) {
        if (field.default) record[field.key] = field.default;
      });
      records.push(record);
      report[key] = records;
      state.reportGroupState[key] = true;
      markDirty();
      renderAll();
    });
    body.appendChild(add);

    section.appendChild(body);
    if (where === 'top') {
      dom.reportFields.insertBefore(section, dom.reportFields.firstChild);
    } else {
      dom.reportFields.appendChild(section);
    }
  }

  function renumber(records) {
    records.forEach(function (record, index) { record.order = index + 1; });
  }

  // -- centre: rows + inspector --------------------------------------------

  function similarDecimalRows(report, row, before) {
    var summary = V.text(row.row_summary).toLowerCase();
    var blank = V.isBlank(before);
    var decimal = V.toInt(before);
    return (report.rows || []).filter(function (item) {
      return item !== row && V.text(item.row_summary).toLowerCase() === summary &&
        (blank ? V.isBlank(item.row_decimal)
               : decimal !== null && V.toInt(item.row_decimal) === decimal);
    });
  }

  function offerDecimalToTable(report, row, before, value) {
    var matches = similarDecimalRows(report, row, before);
    if (!matches.length) return Promise.resolve();

    var summary = V.text(row.row_summary).toLowerCase();
    var kind = summary === 'summ' ? 'summary ' : (summary === 'count' ? 'count ' : '');
    var previous = V.isBlank(before)
      ? 'blank (default ' + V.rowDecimalPlaces({row_summary: summary}) + ')'
      : String(before);
    var next = V.isBlank(value) ? 'blank' : String(value);
    var body = 'Change Decimal places from ' + previous + ' to ' + next +
      ' on the ' + matches.length + ' other ' + kind + 'row' +
      (matches.length === 1 ? '' : 's') + ' in ' + (V.text(report.tab_number) || 'this table') +
      ' that ' + (matches.length === 1 ? 'has' : 'have') + ' the same value?';
    return confirmDialog('Apply to the whole table?', body, 'Apply to all', [
      { value: 'cell', label: 'This cell only' }
    ]).then(function (choice) {
      if (choice === 'ok') matches.forEach(function (item) { item.row_decimal = value; });
    });
  }

  function renderInspector() {
    var report = currentReport();
    var showInspector = state.tab === 'rows' && report && grid &&
      grid.selected !== null;
    dom.inspectorCard.hidden = !showInspector;
    if (!showInspector) return;

    var row = (report.rows || []).filter(function (r) {
      return r.order === grid.selected;
    })[0];
    if (!row) {
      dom.inspectorCard.hidden = true;
      return;
    }

    var status = reportStatus(report);
    dom.inspectorBadge.textContent = 'row ' + row.order + ' of ' +
      (report.rows || []).length;

    Fields.render({
      host: dom.inspectorFields,
      fields: state.schema.row_fields,
      groups: rowGroups(),
      record: row,
      effectiveRecord: V.normalizeReport(report).rows.filter(function (item) {
        return item.order === row.order;
      })[0],
      rows: report.rows || [],
      issues: status.issues.filter(function (i) { return i.row === row.order; }),
      openState: state.rowGroupState,
      compact: true,
      onChange: async function (key, value, field, problem) {
        if (problem === 'not-a-number') {
          toast(field.label + ' must be a number', 'err');
          return;
        }
        var before = row[key];
        if (key === 'row_decimal' && (String(before) === String(value) ||
            (V.isBlank(before) && V.isBlank(value)))) return;

        row[key] = value;
        if (key === 'row_decimal') await offerDecimalToTable(report, row, before, value);
        markDirty();
        renderAll();
      }
    });
  }

  function rowGroups() {
    var all = state.schema.field_groups || {};
    var used = {decimals: all.decimals || 'Decimal places'};
    (state.schema.row_fields || []).forEach(function (f) {
      var key = f.group || 'structure';
      if (all[key]) used[key] = all[key];
    });
    return used;
  }

  // -- centre: analysis specification --------------------------------------

  function renderAnalysisSpec() {
    var host = dom.analysisSpecView;
    if (!host) return;
    host.innerHTML = '';
    var report = currentReport();
    if (!report) {
      host.appendChild(el('div', 'rail-empty',
        'Pick a report to view its analysis specification.'));
      return;
    }

    var spec = V.normalizeReport(report).analysis_spec || {};
    var summary = V.summarizeAnalysisSpec(spec);
    var total = summary.errors + summary.review;
    var status = el('div', 'analysis-status');
    status.appendChild(el('strong', null,
      summary.status === 'complete'
        ? 'Language Independent: Complete'
        : 'Language Independent: Incomplete'));
    status.appendChild(el('span', 'spec-count',
      total ? total + ' metadata-review finding' + (total === 1 ? '' : 's')
            : 'No review findings'));
    status.appendChild(el('span',
      'pill ' + (summary.status === 'complete' ? 'pill-ok' : 'pill-warning'),
      summary.status === 'complete'
        ? 'cross-language validated'
        : 'not cross-language validated'));
    host.appendChild(status);

    appendSpecSection(host, 'Display Rules', spec.display_rules ? [spec.display_rules] : [],
      function (item) {
        return 'count decimals ' + item.count_decimals +
          ' · percent decimals ' + item.percent_decimals +
          ' · zero ' + item.zero_display;
      });

    if (summary.findings && summary.findings.length) {
      appendSpecSection(host, 'Review Findings', summary.findings,
        function (item) {
          return item.severity + ' · ' + item.rule + ' · ' + item.message;
        });
    }

    appendSpecSection(host, 'Inputs', asList(spec.inputs), function (item) {
      return item.dataset + ' as ' + item.alias;
    });
    appendSpecSection(host, 'Population', spec.population ? [spec.population] : [],
      function (item) {
        return (item.dataset || '—') + ' · subject ' +
          (item.subject_identifier || '—') + filterSuffix(item.filter);
      });
    appendSpecSection(host, 'Treatment', spec.treatment ? [spec.treatment] : [],
      function (item) {
        var levels = asList(item.levels).length;
        return (item.numeric_variable || 'TRTN') + ' / ' +
          (item.label_variable || 'TRT') + ' · ' + levels +
          ' explicit level' + (levels === 1 ? '' : 's') +
          (item.total && item.total.include ? ' · total ' + item.total.label : '');
      });
    appendSpecSection(host, 'Preprocessing', asList(spec.preprocessing), function (item) {
      return (item.sequence || '') + ' ' + item.operation + ' ' +
        (item.dataset || '') + filterSuffix(item.filter);
    });
    appendSpecSection(host, 'Derived Variables', asList(spec.derived_variables),
      function (item) {
        return (item.dataset || 'TARGET') + '.' + item.variable + ' · ' +
          item.operation + (item.original_expression
            ? ' · ' + item.original_expression : '');
      });
    appendSpecSection(host, 'Denominators', asList(spec.denominators), function (item) {
      return item.id + ' · ' + item.dataset + ' · ' +
        (item.distinct ? 'distinct ' : '') + item.count_variable +
        ' by ' + (item.group_by || []).join(', ') + filterSuffix(item.filter);
    });
    appendSpecSection(host, 'Analyses', asList(spec.analyses), function (item) {
      var count = item.count || {};
      return item.id + ' · ' + item.type + ' · ' + item.dataset + ' · ' +
        (item.group_variable || '—') + ' · ' + count.unit + ' ' +
        count.variable + filterSuffix(item.filter);
    });
    appendSpecSection(host, 'Grouping', spec.grouping ? [spec.grouping] : [],
      function (item) {
        return 'BY ' + ((item.by_variables || []).join(', ') || 'none') +
          ' · subgroups ' + ((item.subgroup_variables || []).join(', ') || 'none');
      });
    appendSpecSection(host, 'Ordering', spec.ordering || [], function (item) {
      return item.variable + ' · ' + item.method;
    });
    appendSpecSection(host, 'Missing Rules', spec.missing_rules ? [spec.missing_rules] : [],
      function (item) {
        return (item.include ? 'include' : 'exclude') + ' missing · label ' +
          (item.label || 'Missing') + ' · sort ' + (item.sort_position || 'last');
      });
    appendSpecSection(host, 'Statistical Method', spec.statistical_methods || [],
      function (item) {
        return item.analysis_id + ' · ' + item.method;
      });
    appendSpecSection(host, 'Output Mapping',
      spec.output_mapping ? [spec.output_mapping] : [],
      function (item) { return asList(item.rows).length + ' mapped rows'; });
    appendStructuredSpecEditors(host, report, spec);
    appendSpecEditor(host, report, spec);
  }

  // Unique ids for the Analysis Spec controls, one set per render.
  var specRenderCount = 0;

  function appendStructuredSpecEditors(host, report, spec) {
    var section = el('section', 'spec-section');
    var head = el('div', 'spec-head');
    head.appendChild(el('h2', null, 'Derived variables and custom code'));
    section.appendChild(head);
    var body = el('div', 'spec-body');
    var derived = asList(spec.derived_variables);
    function save() {
      report.analysis_spec = spec;
      markDirty();
    }
    var DERIVED_COLUMNS = [
      { key: 'dataset', heading: 'Dataset', example: 'ADSL',
        help: 'Dataset the variable is derived in' },
      { key: 'variable', heading: 'Variable', example: 'AGEGR1',
        help: 'Name of the derived variable' },
      { key: 'operation', heading: 'Operation', example: '',
        help: 'How the variable is derived' },
      { key: 'original_expression', heading: 'Original expression', example: '',
        help: 'The derivation as written in the source program or metadata; ' +
          'changing it clears the SAS statement so it is regenerated' },
      { key: 'sas_statement', heading: 'SAS statement', example: '',
        help: 'Generated from the original expression; clear it to regenerate' }
    ];
    specRenderCount += 1;
    var idBase = 'spec' + specRenderCount;
    if (derived.length) {
      var table = el('table', 'spec-derived-table');
      var thead = el('thead');
      var headRow = el('tr');
      DERIVED_COLUMNS.forEach(function (column) {
        var th = el('th', null, column.heading);
        th.scope = 'col';
        headRow.appendChild(th);
      });
      var sourceHead = el('th', null, 'Source');
      sourceHead.scope = 'col';
      headRow.appendChild(sourceHead);
      var deleteHead = el('th');
      deleteHead.appendChild(el('span', 'sr-only', 'Delete'));
      headRow.appendChild(deleteHead);
      thead.appendChild(headRow);
      table.appendChild(thead);
      var tbody = el('tbody');
      derived.forEach(function (item, index) {
        var row = el('tr');
        DERIVED_COLUMNS.forEach(function (column) {
          var cell = el('td');
          var input = el('input', 'mono');
          input.value = item[column.key] || '';
          if (column.example) input.placeholder = column.example;
          input.title = column.help;
          input.setAttribute('aria-label',
            column.heading + ' for derived variable ' + (index + 1));
          input.addEventListener('change', function () {
            item[column.key] = input.value;
            if (column.key === 'original_expression') item.sas_statement = '';
            save();
          });
          cell.appendChild(input);
          row.appendChild(cell);
        });
        var provenance = item.provenance || {};
        row.appendChild(el('td', 'spec-count',
          (provenance.source_program || 'metadata') +
          (provenance.source_line ? ' L' + provenance.source_line : '')));
        var removeCell = el('td');
        var remove = el('button', 'btn btn-xs', 'Delete');
        remove.type = 'button';
        remove.setAttribute('aria-label', 'Delete derived variable ' + (index + 1));
        remove.addEventListener('click', function () {
          derived.splice(index, 1);
          save();
          renderAnalysisSpec();
        });
        removeCell.appendChild(remove);
        row.appendChild(removeCell);
        tbody.appendChild(row);
      });
      table.appendChild(tbody);
      var wrap = el('div', 'spec-derived-wrap');
      wrap.appendChild(table);
      body.appendChild(wrap);
    }
    asList(spec.preprocessing).forEach(function (item, index) {
      if (['custom', 'record_expansion'].indexOf(item.operation) === -1) return;
      var editorId = idBase + 'Code' + index;
      var label = el('label', null, item.operation + ' · ' + item.dataset);
      label.htmlFor = editorId;
      body.appendChild(label);
      var editor = el('textarea', 'spec-editor mono');
      editor.id = editorId;
      editor.value = Array.isArray(item.sas_code)
        ? item.sas_code.join('\n') : (item.sas_code || '');
      editor.addEventListener('change', function () {
        item.sas_code = editor.value.split('\n');
        save();
      });
      body.appendChild(editor);
    });
    var refresh = el('button', 'btn btn-xs', 'Refresh from template');
    refresh.type = 'button';
    refresh.addEventListener('click', function () {
      if (!Api.connected) {
        toast('Connect to the local server to refresh from a template.');
        return;
      }
      Api.refreshSpec(report.tab_program_name).then(function (result) {
        var preview = el('div', 'spec-body');
        preview.appendChild(el('p', null,
          'Changed sections: ' + (result.changed_sections.join(', ') || 'none')));
        preview.appendChild(el('pre', 'spec-json mono',
          JSON.stringify(result.analysis_spec, null, 2)));
        var accept = el('button', 'btn btn-xs', 'Accept refreshed spec');
        var reject = el('button', 'btn btn-xs', 'Reject');
        accept.type = reject.type = 'button';
        accept.addEventListener('click', function () {
          report.analysis_spec = result.analysis_spec;
          markDirty();
          renderAnalysisSpec();
        });
        reject.addEventListener('click', function () { preview.remove(); });
        preview.appendChild(accept);
        preview.appendChild(reject);
        section.appendChild(preview);
      }).catch(function (error) { toast(error.message, 'err'); });
    });
    body.appendChild(refresh);
    section.appendChild(body);
    host.appendChild(section);
  }

  function appendSpecSection(host, title, items, renderer) {
    var section = el('section', 'spec-section');
    section.dataset.specSection = title;
    var head = el('div', 'spec-head');
    head.appendChild(el('h2', null, title));
    head.appendChild(el('span', 'spec-count', String(items.length)));
    var sasSections = ['Inputs', 'Preprocessing', 'Derived Variables'];
    var sources = {
      'Population': 'Tab_Pop', 'Treatment': 'Tab_TrtN / Tab_Trt / Tab_Total_Trt',
      'Denominators': 'Row_BIGN_Where', 'Analyses': 'Row_Parameters',
      'Grouping': 'Tab_By_Var / Row_Byvar', 'Ordering': 'Tab_Sort_Ord',
      'Missing Rules': 'Row_Parameters', 'Display Rules': 'Row_Parameters',
      'Statistical Method': 'Row_Summary', 'Output Mapping': 'Row_Parameters'
    };
    if (sasSections.indexOf(title) !== -1) {
      head.appendChild(el('span', 'spec-count', 'Drives SAS'));
    } else if (sources[title]) {
      var badge = el('span', 'spec-count', 'Informational — SAS uses report/row fields');
      badge.title = 'Generated SAS uses ' + sources[title];
      head.appendChild(badge);
    }
    section.appendChild(head);
    var body = el('div', 'spec-body');
    if (!items.length) {
      body.appendChild(el('div', 'spec-empty', 'No entries defined.'));
    } else if (items.length <= 8) {
      var list = el('ul', 'spec-list');
      items.forEach(function (item) {
        var li = el('li', null, renderer(item));
        if (item && (item.id || item.analysis_id)) {
          li.dataset.specId = item.id || item.analysis_id;
        }
        list.appendChild(li);
      });
      body.appendChild(list);
    } else if (title === 'Review Findings') {
      body.appendChild(el('pre', 'spec-json mono',
        JSON.stringify(items, null, 2)));
    } else {
      items.forEach(function (item) {
        var block = el('div', 'spec-item');
        if (item && (item.id || item.analysis_id)) {
          block.dataset.specId = item.id || item.analysis_id;
        }
        block.appendChild(el('pre', 'spec-json mono', JSON.stringify(item, null, 2)));
        body.appendChild(block);
      });
    }
    section.appendChild(body);
    host.appendChild(section);
  }

  function filterSuffix(filter) {
    if (!filter) return '';
    return ' · filter ' + (filter.original_sas || JSON.stringify(filter));
  }

  function appendSpecEditor(host, report, spec) {
    var section = el('section', 'spec-section');
    var head = el('div', 'spec-head');
    specRenderCount += 1;
    var headingId = 'specJsonHeading' + specRenderCount;
    var messageId = 'specJsonMessage' + specRenderCount;
    var heading = el('h2', null, 'Canonical JSON');
    heading.id = headingId;
    head.appendChild(heading);
    head.appendChild(el('span', 'spec-count', 'editable'));
    section.appendChild(head);
    var body = el('div', 'spec-body');
    var editor = el('textarea', 'spec-editor mono');
    editor.setAttribute('aria-labelledby', headingId);
    editor.setAttribute('aria-describedby', messageId);
    editor.value = JSON.stringify(spec, null, 2);
    body.appendChild(editor);
    var actions = el('div', 'spec-actions');
    var apply = el('button', 'btn btn-xs', 'Apply');
    var message = el('span', 'spec-message', '');
    message.id = messageId;
    message.setAttribute('role', 'status');
    apply.type = 'button';
    apply.addEventListener('click', function () {
      try {
        var next = JSON.parse(editor.value);
        if (!next || typeof next !== 'object' || Array.isArray(next)) {
          throw new Error('Analysis spec must be a JSON object.');
        }
        ['inputs', 'preprocessing', 'derived_variables', 'analyses',
          'denominators', 'treatment.levels', 'output_mapping.rows'].forEach(function (path) {
          var parts = path.split('.');
          var parent = parts.length === 1 ? next : next[parts[0]];
          var field = parts[parts.length - 1];
          if (parent && Object.prototype.hasOwnProperty.call(parent, field) &&
              !Array.isArray(parent[field])) {
            throw new Error(path + ' must be a list.');
          }
        });
        next.schema_version = next.schema_version || '2.0';
        var rebuiltReport = clone(report);
        delete rebuiltReport.analysis_spec;
        var rebuilt = V.normalizeReport(rebuiltReport).analysis_spec || {};
        var ignored = ['population', 'treatment', 'denominators', 'analyses',
          'grouping', 'ordering', 'missing_rules', 'display_rules',
          'statistical_methods', 'output_mapping'].filter(function (key) {
          return JSON.stringify(next[key]) !== JSON.stringify(rebuilt[key]);
        });
        report.analysis_spec = V.refreshAnalysisMacroNames(next);
        markDirty();
        message.className = 'spec-message ok';
        message.textContent = 'Applied';
        renderAll();
        switchTab('analysis');
        if (ignored.length) {
          toast('Changes to ' + ignored.join(', ') +
            ' are stored but do not affect generated SAS.');
        }
      } catch (error) {
        message.className = 'spec-message err';
        message.textContent = error.message || String(error);
      }
    });
    actions.appendChild(apply);
    actions.appendChild(message);
    body.appendChild(actions);
    section.appendChild(body);
    host.appendChild(section);
  }

  // -- centre: preview ------------------------------------------------------

  function renderPreview() {
    var table = dom.shellPreview;
    table.innerHTML = '';
    dom.previewTitles.innerHTML = '';
    dom.previewFootnotes.innerHTML = '';
    var report = currentReport();
    if (!report) return;

    var n = V.normalizeReport(report);
    hideMeta();
    previewReport = n;
    var previewPage = dom.shellPreview.closest('.preview-page');
    if (previewPage) previewPage.style.paddingBottom = '';
    var columns = previewColumns(n);
    var rowCount = n.rows.length;
    // Normalization sorts and renumbers rows. Keep the stored order for popup
    // labels and grid targets, and use the same pairing for row selection.
    var orderedRows = (report.rows || []).slice().sort(function (a, b) {
      var ao = V.toInt(a.order), bo = V.toInt(b.order);
      return (ao === null ? 1e6 : ao) - (bo === null ? 1e6 : bo);
    });
    n.rows.forEach(function (row, index) {
      var order = orderedRows[index].order;
      row._sourceOrder = order == null ? row.order : order;
    });
    // When there is no saved spec, normalizeReport builds its provenance
    // from normalized positions rather than from stored orders.
    n._usesStoredAnalysisOrder = Boolean(report.analysis_spec);
    if (grid && grid.isRowSelected) {
      n.rows = n.rows.filter(function (row, index) {
        return grid.isRowSelected(orderedRows[index]);
      });
    }
    renderPreviewMatter(n);

    var thead = el('thead');
    if (n.tab_span_header) {
      var spanRow = el('tr');
      spanRow.appendChild(el('th', 'first-col span-head', ''));
      var spanTh = el('th', 'span-head');
      SciFormat.render(spanTh, n.tab_span_header);
      spanTh.colSpan = columns.length;
      attachMeta(spanTh, reportMeta(n, ['tab_span_header']));
      spanRow.appendChild(spanTh);
      thead.appendChild(spanRow);
    }
    var headRow = el('tr');
    var boxTh = el('th', 'first-col');
    SciFormat.render(boxTh, (n.tab_box || []).join('\n') || ' ');
    attachMeta(boxTh, boxMeta(n));
    headRow.appendChild(boxTh);
    columns.forEach(function (col, index) {
      var th = el('th');
      SciFormat.render(th, col);
      attachMeta(th, columnMeta(n, isTotalColumn(n, columns, index)));
      headRow.appendChild(th);
    });
    thead.appendChild(headRow);
    table.appendChild(thead);

    var tbody = el('tbody');
    table.appendChild(tbody);
    if (!n.rows.length) {
      var empty = el('tr');
      var message = rowCount
        ? 'No rows selected for preview. Select at least one row in the Rows tab.'
        : 'No rows to preview.';
      var td = el('td', 'rail-empty', message);
      td.colSpan = columns.length + 1;
      empty.appendChild(td);
      tbody.appendChild(empty);
    }

    var lastBlock = null;
    n.rows.forEach(function (row) {
      try {
        var rendered = document.createDocumentFragment();
        var isLabel = row.row_label_line === 'Y' || !row.row_var;
        if (isLabel && row.row_text) {
          rendered.appendChild(previewRow(row, columns, row.row_text, 0, true,
                                       row.row_block !== lastBlock));
        }
        if (row.row_var) {
          var indent = row.row_indent || 0;
          if (isLabel) indent += 2;
          var label = row.row_text && !isLabel
            ? row.row_text
            : (row.row_fmt ? '<' + row.row_fmt + ' categories>'
                           : (row.row_byvar ? '<' + row.row_byvar + ' values>'
                                            : row.row_var));
          rendered.appendChild(previewRow(row, columns, label, indent, false,
                                       !isLabel && row.row_block !== lastBlock));
          if (row.row_summary === 'summ') {
            var decimals = V.rowDecimalPlaces(row);
            var average = mockDigits(decimals + 1);
            var bound = mockDigits(decimals);
            [
              ['n', 'xx'],
              ['Mean (SD)', average + ' (' + mockDigits(decimals + 2) + ')'],
              ['Median', average],
              ['Q1, Q3', average + ', ' + average],
              ['Min, Max', bound + ', ' + bound]
            ].forEach(function (stat) {
              rendered.appendChild(previewRow(row, columns, stat[0], indent + 2, false,
                                           false, stat[1]));
            });
          }
        }
        tbody.appendChild(rendered);
        lastBlock = row.row_block;
      } catch (error) {
        var detail = error && error.message ? error.message : String(error);
        var message = 'Row ' + row.order + ' could not be previewed: ' + detail;
        var failed = el('tr');
        var cell = el('td', 'rail-empty', message);
        cell.colSpan = columns.length + 1;
        failed.appendChild(cell);
        tbody.appendChild(failed);
        console.error(message, error);
      }
    });
  }

  /**
   * The title and footnote lines around the shell.
   *
   * These are the normalised titles and footnotes — the same records the
   * Report tab edits, already sorted into their stored order — so the preview
   * follows an edit without anything being copied or saved first.
   *
   * What is drawn is exactly what the generator would emit: the lines defined
   * on this report, in order, honouring their alignment. Nothing is invented.
   * In particular the TLF number is not prepended, because the generator does
   * not prepend it either — a preview that showed a line SAS will not print
   * would be worse than no preview. A report with no titles of its own takes
   * them from the study TOC, which TLF Studio cannot see, and the placeholder
   * says so rather than showing an empty gap.
   */
  function renderPreviewMatter(n) {
    var titles = n.titles || [];
    var footnotes = n.footnotes || [];

    if (!titles.length) {
      var noTitles = el('div', 'preview-none',
        'No titles on this report — the study TOC supplies them.');
      attachMeta(noTitles, [metaEntry('report', 'titles', '(none)',
        { list: 'titles' })]);
      dom.previewTitles.appendChild(noTitles);
    }
    titles.forEach(function (title, index) {
      var line = el('div',
        'preview-title is-' + (title.title_align || 'center') +
        (title.title_type === 'subtitle' ? ' is-subtitle' : ''));
      SciFormat.render(line, title.title_text || ' ');
      attachMeta(line, titleMeta(n, title, index));
      dom.previewTitles.appendChild(line);
    });

    if (!footnotes.length) {
      var noFootnotes = el('div', 'preview-none',
        'No footnotes on this report — the study TOC supplies them.');
      attachMeta(noFootnotes, [metaEntry('report', 'footnotes', '(none)',
        { list: 'footnotes' })]);
      dom.previewFootnotes.appendChild(noFootnotes);
    }
    footnotes.forEach(function (footnote, index) {
      var line = el('div', 'preview-footnote');
      SciFormat.render(line, footnote.footnote_text || ' ');
      attachMeta(line, [metaEntry('report', 'footnote_text',
        footnote.footnote_text, { list: 'footnotes', index: index,
          label: 'footnotes[' + (index + 1) + '].footnote_text' })]);
      dom.previewFootnotes.appendChild(line);
    });
  }

  function previewColumns(n) {
    var columns = ['Treatment 1', 'Treatment 2'];
    if (n.tab_total_trt === 'Y') columns.push(n.tab_total_trtlab || 'Total');
    return columns;
  }

  function mockDigits(decimals) {
    return decimals > 0 ? 'xx.' + 'x'.repeat(Math.min(32, decimals)) : 'xx';
  }

  function previewRow(row, columns, label, indent, isLabelRow, blockStart, statMock) {
    var isStat = Boolean(statMock);
    var tr = el('tr');
    if (isLabelRow) tr.classList.add('label-row');
    if (blockStart) tr.classList.add('block-start');

    var td = el('td');
    indent = Math.max(0, Number(indent) || 0);
    if (indent) {
      td.appendChild(document.createTextNode(
        String.fromCharCode(160).repeat(indent)));
    }
    var labelSpan = el('span', isStat ? 'stat' : null);
    SciFormat.render(labelSpan, label);
    td.appendChild(labelSpan);
    attachMeta(td, rowLabelMeta(row, isLabelRow, isStat));
    tr.appendChild(td);

    columns.forEach(function (col, index) {
      var cell = el('td', 'cell');
      if (isLabelRow) cell.textContent = '';
      else if (row.row_total_only === 'Y' && index !== columns.length - 1) {
        cell.textContent = '';
      } else if (row.row_summary === 'summ') {
        cell.textContent = statMock || '';
      } else {
        cell.textContent = row.row_pct === 'N' ? 'xx' : 'xx (' + mockDigits(V.rowDecimalPlaces(row)) + ')';
      }
      if (cell.textContent) {
        attachMeta(cell, cellMeta(row, isStat,
          previewReport && isTotalColumn(previewReport, columns, index)));
      }
      tr.appendChild(cell);
    });
    return tr;
  }

  // -- preview: metadata popups ---------------------------------------------
  /*
   * Hovering (or focusing) any preview element that comes from metadata shows
   * the fields that drive it. Each field has a View button that opens the tab
   * that owns it (Report, Rows or Analysis Spec) and highlights it there.
   *
   * A preview node carries its entries on node._meta. An entry is
   *   { tab: 'report'|'rows'|'analysis', field, value, label?,
   *     list?, index?        Report titles/footnotes line
   *     order?               Rows: the row's `order`
   *     section?, specId?    Analysis Spec: section heading and item id }
   */
  var previewReport = null;
  var metaPop = null;
  var metaHideTimer = null;
  var metaShowTimer = null;
  var metaPending = null;          // item waiting to replace the open popup
  var metaPointerWatched = false;
  var metaAnchor = null;      // the preview node the popup belongs to
  var metaScrolling = false;  // true while showMeta scrolls to make room
  var META_TAB_LABEL = { report: 'Report', rows: 'Rows', analysis: 'Analysis Spec' };

  function metaEntry(tab, field, value, extra) {
    var entry = { tab: tab, field: field, value: value };
    Object.keys(extra || {}).forEach(function (key) { entry[key] = extra[key]; });
    return entry;
  }

  function metaFilled(value) {
    return !(value === undefined || value === null || value === '' ||
             (Array.isArray(value) && !value.length));
  }

  function metaText(value) {
    if (!metaFilled(value)) return '—';
    if (Array.isArray(value)) return value.map(metaText).join('\n');
    if (typeof value === 'object') {
      var text = JSON.stringify(value);
      return text.length > 200 ? text.slice(0, 197) + '…' : text;
    }
    return String(value);
  }

  /** Report-tab entries for `keys`; `always` keys are listed even when blank. */
  function reportMeta(n, keys, always) {
    return keys.filter(function (key) {
      return metaFilled(n[key]) || (always || []).indexOf(key) !== -1;
    }).map(function (key) { return metaEntry('report', key, n[key]); });
  }

  function asList(value) { return Array.isArray(value) ? value : []; }

  function specOf(n) { return (n && n.analysis_spec) || {}; }

  function specEntry(section, specId, label, value) {
    return metaEntry('analysis', label, value,
      { section: section, specId: specId || '', label: label });
  }

  function analysesForRow(row) {
    var analyses = asList(specOf(previewReport).analyses);
    var order = previewReport._usesStoredAnalysisOrder ? row._sourceOrder : row.order;
    var hits = analyses.filter(function (item) {
      var prov = item && item.provenance || {};
      return String(prov.row_order) === String(order);
    });
    if (hits.length) return hits;
    return analyses.filter(function (item) {
      return item && item.display && row.row_text &&
        item.display.row_text === row.row_text;
    });
  }

  function analysisEntry(item) {
    var count = item.count || {};
    var summary = [item.type, count.unit && (count.unit + ' ' + count.variable),
      'by ' + (item.group_by || []).join(', '),
      item.filter && item.filter.original_sas].filter(Boolean).join(' · ');
    return specEntry('Analyses', item.id, 'analyses[' + item.id + ']', summary);
  }

  function isTotalColumn(n, columns, index) {
    return n.tab_total_trt === 'Y' && index === columns.length - 1;
  }

  function titleMeta(n, title, index) {
    var where = { list: 'titles', index: index };
    var list = [
      metaEntry('report', 'title_text', title.title_text, Object.assign(
        { label: 'titles[' + (index + 1) + '].title_text' }, where)),
      metaEntry('report', 'title_align', title.title_align || 'center',
        Object.assign({ label: 'titles[' + (index + 1) + '].title_align' }, where))
    ];
    // A population line ("(Safety Analysis Set)") is plain text, but the
    // population it names is defined by Tab_Pop.
    if (/analysis set|population/i.test(title.title_text || '')) {
      list = list.concat(reportMeta(n, ['tab_pop']));
      var spec = specOf(n);
      if (spec.population) {
        list.push(specEntry('Population', '', 'population',
          (spec.population.filter || {}).original_sas || spec.population));
      }
    }
    return list;
  }

  function boxMeta(n) {
    var keys = ['tab_box', 'tab_firstcol_nchar'];
    if (/\[E\]/.test((n.tab_box || []).join(' '))) keys.push('tab_event_count_yn');
    return reportMeta(n, keys, ['tab_box']);
  }

  function columnMeta(n, isTotal) {
    var list = isTotal
      ? reportMeta(n, ['tab_total_trt', 'tab_total_trtlab'], ['tab_total_trt', 'tab_total_trtlab'])
      : reportMeta(n, ['tab_trtn', 'tab_trt', 'tab_cellwidth'], ['tab_trtn', 'tab_trt']);
    var treatment = specOf(n).treatment;
    if (treatment) {
      list.push(specEntry('Treatment', '', isTotal ? 'treatment.total' : 'treatment.levels',
        isTotal ? treatment.total
                : asList(treatment.levels).map(function (level) {
                    return level.value + ' = ' + level.label;
                  }).join(', ')));
    }
    return list;
  }

  var ROW_LABEL_FIELDS = ['row_text', 'row_var', 'row_fmt', 'row_byvar',
    'row_where', 'row_count_var', 'row_block', 'row_indent', 'row_label_line'];

  function rowEntry(row, field) {
    var value = row[field];
    if (field === 'row_decimal') {
      value = value == null ? V.rowDecimalPlaces(row) + ' (default)' : value;
    }
    return metaEntry('rows', field, value,
      { order: row._sourceOrder, label: 'row ' + row._sourceOrder + ' · ' + field });
  }

  function rowLabelMeta(row, isLabelRow, isStat) {
    if (isStat) return [rowEntry(row, 'row_summary')];
    var list = ROW_LABEL_FIELDS.filter(function (field) {
      return metaFilled(row[field]) || field === 'row_text';
    }).map(function (field) { return rowEntry(row, field); });
    var n = previewReport || {};
    if (n.tab_ae_maxvar && row.row_where &&
        row.row_where.toLowerCase().indexOf(String(n.tab_ae_maxvar).toLowerCase()) !== -1) {
      list = list.concat(reportMeta(n, ['tab_ae_maxvar']));
    }
    if (!isLabelRow) list = list.concat(analysesForRow(row).map(analysisEntry));
    return list;
  }

  function cellMeta(row, isStat, isTotal) {
    var list = ['row_decimal', 'row_summary', 'row_pct', 'row_count_var', 'row_bign_where']
      .map(function (field) { return rowEntry(row, field); });
    var n = previewReport || {};
    if (String(row.row_count_var || '').toLowerCase() === 'evnt' ||
        n.tab_event_count_yn === 'Y') {
      list = list.concat(reportMeta(n, ['tab_event_count_yn']));
    }
    if (isTotal) list = list.concat(reportMeta(n, ['tab_total_trt']));
    var spec = specOf(n);
    analysesForRow(row).forEach(function (item) {
      if (item.denominator_id) {
        var den = asList(spec.denominators).filter(function (d) {
          return d && d.id === item.denominator_id;
        })[0];
        list.push(specEntry('Denominators', item.denominator_id,
          'denominators[' + item.denominator_id + ']',
          den ? (den.filter || {}).original_sas || den : item.denominator_id));
      }
      var mapping = asList((spec.output_mapping || {}).rows).filter(function (m) {
        return m && m.analysis_id === item.id;
      })[0];
      if (mapping && mapping.display_expression) {
        list.push(specEntry('Output Mapping', '', 'output_mapping[' + item.id + ']',
          mapping.display_expression.template || mapping.display_expression));
      }
    });
    if (spec.display_rules) {
      list.push(specEntry('Display Rules', '', 'display_rules',
        'count decimals ' + spec.display_rules.count_decimals +
        ' · percent decimals ' + spec.display_rules.percent_decimals));
    }
    return list;
  }

  function attachMeta(node, entries) {
    if (!node || !entries || !entries.length) return;
    node._meta = entries;
    node.classList.add('has-meta');
    node.tabIndex = 0;
    node.setAttribute('aria-haspopup', 'dialog');
    node.setAttribute('aria-controls', ensureMetaPop().id);
    node.setAttribute('aria-expanded', 'false');
    if (!metaPointerWatched) {
      metaPointerWatched = true;
      document.addEventListener('mousemove', onMetaPointer, true);
      document.documentElement.addEventListener('mouseleave', scheduleHideMeta);
    }
    node.addEventListener('focus', function () { showMeta(node); });
    node.addEventListener('blur', scheduleHideMeta);
    node.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') {
        hideMeta();
      } else if (event.key === 'Enter' || event.key === 'ArrowDown') {
        event.preventDefault();
        showMeta(node);
        metaPop.querySelector('.meta-view').focus();
      }
    });
  }

  /*
   * One pointer handler instead of per-node mouseenter/mouseleave, because
   * the pane can scroll under a resting pointer (placeMeta makes room), and
   * enter/leave events then go missing. Rules:
   *  - over the popup or its own item: keep it;
   *  - over another item: show at once if nothing is open, otherwise switch
   *    only after the pointer rests there 350ms (so crossing cells on the way
   *    to the popup does not replace it);
   *  - anywhere else: close after 250ms.
   */
  function onMetaPointer(event) {
    if (metaScrolling) return;
    var target = event.target;
    var open = metaPop && !metaPop.hidden;
    var node = target && target.closest ? target.closest('.has-meta') : null;
    if (node && !node._meta) node = null;
    if (open && (metaPop.contains(target) || node === metaAnchor)) {
      cancelMetaTimers();
      return;
    }
    if (node) {
      global.clearTimeout(metaHideTimer);
      metaHideTimer = null;
      if (!open) {
        showMeta(node);
      } else if (metaPending !== node) {
        global.clearTimeout(metaShowTimer);
        metaPending = node;
        metaShowTimer = global.setTimeout(function () {
          metaPending = null;
          showMeta(node);
        }, 350);
      }
      return;
    }
    global.clearTimeout(metaShowTimer);
    metaPending = null;
    if (open && !metaHideTimer) scheduleHideMeta();
  }

  function cancelMetaTimers() {
    global.clearTimeout(metaHideTimer);
    global.clearTimeout(metaShowTimer);
    metaHideTimer = null;
    metaPending = null;
  }

  function ensureMetaPop() {
    if (metaPop) return metaPop;
    metaPop = el('div', 'meta-pop');
    metaPop.id = 'previewMetaPop';
    metaPop.setAttribute('role', 'dialog');
    metaPop.setAttribute('aria-modal', 'false');
    metaPop.hidden = true;
    metaPop.addEventListener('focusin', cancelMetaTimers);
    metaPop.addEventListener('focusout', scheduleHideMeta);
    metaPop.addEventListener('keydown', function (event) {
      var views = metaPop.querySelectorAll('.meta-view');
      var index = Array.prototype.indexOf.call(views, event.target);
      if (event.key === 'Escape' || (event.key === 'Tab' &&
          index === (event.shiftKey ? 0 : views.length - 1))) {
        event.preventDefault();
        // Focus first so the anchor's focus handler doesn't reopen the popup.
        if (metaAnchor) metaAnchor.focus({ preventScroll: true });
        hideMeta();
      } else if (index !== -1 && (event.key === 'ArrowUp' || event.key === 'ArrowDown')) {
        event.preventDefault();
        var next = index + (event.key === 'ArrowDown' ? 1 : -1);
        views[Math.max(0, Math.min(next, views.length - 1))].focus();
      }
    });
    document.body.appendChild(metaPop);
    // Scrolling the page moves the anchor away; scrolling inside the popup
    // itself (a long list) must not close it.
    global.addEventListener('scroll', function (event) {
      if (!metaScrolling && !metaPop.contains(event.target)) hideMeta();
    }, true);
    global.addEventListener('resize', function () {
      if (!metaScrolling) hideMeta();
    });
    return metaPop;
  }

  function showMeta(node) {
    cancelMetaTimers();
    var pop = ensureMetaPop();
    if (metaAnchor === node && !pop.hidden) return;
    pop.innerHTML = '';
    node._meta.forEach(function (entry) {
      var line = el('div', 'meta-line');
      var view = el('button', 'btn btn-xs meta-view', 'View');
      view.type = 'button';
      view.title = 'Open the ' + (META_TAB_LABEL[entry.tab] || entry.tab) +
        ' tab at ' + (entry.label || entry.field);
      view.addEventListener('click', function () {
        hideMeta();
        jumpToMeta(entry);
      });
      line.appendChild(view);
      line.appendChild(el('span', 'meta-tab', META_TAB_LABEL[entry.tab] || entry.tab));
      line.appendChild(el('span', 'meta-field mono', entry.label || entry.field));
      line.appendChild(el('span', 'meta-value mono', metaText(entry.value)));
      pop.appendChild(line);
    });
    if (metaAnchor && metaAnchor !== node) {
      metaAnchor.classList.remove('is-meta-anchor');
      metaAnchor.setAttribute('aria-expanded', 'false');
    }
    metaAnchor = node;
    node.classList.add('is-meta-anchor');
    node.setAttribute('aria-expanded', 'true');
    pop.setAttribute('aria-label', 'Metadata for ' + (node._meta[0].label || node._meta[0].field));
    pop.style.maxHeight = '';
    pop.hidden = false;
    placeMeta(node, pop);
  }

  /*
   * The popup sits below the hovered item and to its right, so the item and
   * the shell above it stay visible. If there is not enough room below, the
   * scrolling pane is moved up (never past the item itself) to make room;
   * whatever still does not fit scrolls inside the popup.
   */
  function placeMeta(node, pop) {
    var margin = 8;
    var rect = node.getBoundingClientRect();
    var need = rect.bottom + 4 + pop.offsetHeight - (global.innerHeight - margin);
    if (need > 0) {
      var scroller = scrollParent(node);
      var isPage = scroller === document.scrollingElement ||
        scroller === document.documentElement;
      // Keep the hovered item, and some of the shell above it, in view; the
      // page scroller also sits under the fixed top bar.
      var floor = isPage ? 0 : scroller.getBoundingClientRect().top;
      var room = Math.max(0, rect.top - floor - (isPage ? 140 : 48));
      var by = Math.min(need, room);
      // Near the end of the page there is nothing left to scroll, so add
      // room under the preview (kept until the preview is redrawn).
      var spare = scroller.scrollHeight - scroller.clientHeight - scroller.scrollTop;
      var page = node.closest('.preview-page');
      if (by > spare && page) {
        page.style.paddingBottom = (parseFloat(page.style.paddingBottom) || 0) +
          Math.ceil(by - spare) + 'px';
        spare = scroller.scrollHeight - scroller.clientHeight - scroller.scrollTop;
        by = Math.min(by, spare);
      }
      if (by > 0) {
        metaScrolling = true;
        // Jump, not glide: the popup is placed from the item's new position,
        // and a smooth scroll (scroll-behavior in the CSS) would still be moving.
        var behavior = scroller.style.scrollBehavior;
        scroller.style.scrollBehavior = 'auto';
        scroller.scrollTop += by;
        scroller.style.scrollBehavior = behavior;
        // Only the scroll event this causes is ignored: browsers fire it
        // before the next animation frame.
        global.requestAnimationFrame(function () {
          global.requestAnimationFrame(function () { metaScrolling = false; });
        });
        rect = node.getBoundingClientRect();
      }
    }
    var top = rect.bottom + 4;
    var width = pop.offsetWidth;
    // Start at the item's right edge (overlapping it slightly, so the pointer
    // can move straight in) and keep the whole popup on screen.
    var left = Math.min(Math.max(rect.left, rect.right - 24),
                        global.innerWidth - width - margin);
    pop.style.left = Math.max(margin, left) + 'px';
    pop.style.top = top + 'px';
    var spare = global.innerHeight - margin - top;
    if (pop.offsetHeight > spare) pop.style.maxHeight = Math.max(120, spare) + 'px';
  }

  function scrollParent(node) {
    for (var cur = node.parentElement; cur && cur !== document.body;
         cur = cur.parentElement) {
      // .table-scroll only scrolls sideways (its overflow-y reads 'auto').
      if (cur.classList.contains('table-scroll')) continue;
      var overflow = global.getComputedStyle(cur).overflowY;
      // The editor pane may not overflow yet; it still is the scroller,
      // and the spacer added below makes it scrollable.
      if (overflow === 'auto' || overflow === 'scroll') return cur;
    }
    return document.scrollingElement || document.documentElement;
  }

  function scheduleHideMeta() {
    global.clearTimeout(metaHideTimer);
    metaHideTimer = global.setTimeout(hideMeta, 250);
  }

  function hideMeta() {
    cancelMetaTimers();
    if (metaAnchor) {
      metaAnchor.classList.remove('is-meta-anchor');
      metaAnchor.setAttribute('aria-expanded', 'false');
    }
    metaAnchor = null;
    if (metaPop) metaPop.hidden = true;
  }

  /** Open the tab that owns `entry` and highlight the field there. */
  function jumpToMeta(entry) {
    switchTab(entry.tab);
    var target = entry.tab === 'report' ? reportTarget(entry)
      : entry.tab === 'rows' ? rowTarget(entry)
        : specTarget(entry);
    if (target) {
      flashMeta(target);
      if (entry.tab === 'analysis') {
        target.tabIndex = -1;
        target.addEventListener('blur', function () {
          target.removeAttribute('tabindex');
        }, { once: true });
        target.focus({ preventScroll: true });
      } else if (target.matches('input, textarea, select')) {
        focusMetaControl(target);
      }
    } else {
      toast((entry.label || entry.field) + ' is not shown on the ' +
            (META_TAB_LABEL[entry.tab] || entry.tab) + ' tab');
    }
  }

  function focusMetaControl(control) {
    control.focus({ preventScroll: true });
    if (typeof control.selectionStart === 'number') {
      var end = control.value.length;
      control.setSelectionRange(end, end);
      control.scrollLeft = control.scrollWidth;
    }
  }

  function reportTarget(entry) {
    if (entry.list) {
      if (state.reportGroupState[entry.list] === false) {
        state.reportGroupState[entry.list] = true;
        renderReportFields();
      }
      var line = entry.index === undefined ? null : dom.reportFields.querySelector(
        '.line-row[data-list="' + entry.list + '"][data-index="' + entry.index + '"]');
      if (line) return line.querySelector('[data-line-field="' + entry.field + '"]') || line;
      var list = dom.reportFields.querySelector(
        '[data-list-group="' + entry.list + '"]');
      if (list && entry.index === undefined) {
        var button = list.querySelector('.fgroup-body > button') || list.querySelector('.fgroup-head');
        if (button) button.focus({ preventScroll: true });
      }
      return list;
    }
    var control = dom.reportFields.querySelector('[data-field="' + entry.field + '"]');
    if (!control) return null;
    var group = control.closest('.fgroup');
    if (group && !group.classList.contains('is-open')) {
      group.querySelector('.fgroup-head').click();
      control = dom.reportFields.querySelector('[data-field="' + entry.field + '"]');
    }
    if (control.focus) control.focus({ preventScroll: true });
    return control.closest('.field') || control;
  }

  function rowTarget(entry) {
    function find() {
      return dom.rowGridBody.querySelector('tr[data-order="' + entry.order + '"]');
    }
    if (!find() && dom.rowFilter.value) {
      dom.rowFilter.value = '';
      grid.setFilter('');
    }
    grid.select(entry.order);
    renderInspector();
    var tr = find();
    if (!tr) return null;
    var control = tr.querySelector('[data-field="' + entry.field + '"]');
    if (!control && !dom.showAllColumns.checked) {
      dom.showAllColumns.checked = true;
      grid.setShowAll(true);
      tr = find();
      control = tr && tr.querySelector('[data-field="' + entry.field + '"]');
    }
    if (!control) return tr;
    flashMeta(tr);
    if (control.focus) control.focus({ preventScroll: true });
    return control.closest('td') || control;
  }

  function specTarget(entry) {
    var section = dom.analysisSpecView.querySelector(
      '[data-spec-section="' + entry.section + '"]');
    if (!section) return null;
    var item = entry.specId && section.querySelector(
      '[data-spec-id="' + entry.specId + '"]');
    return item || section;
  }

  function flashMeta(target) {
    target.scrollIntoView({ block: 'center', behavior: 'smooth' });
    target.classList.remove('meta-flash');
    void target.offsetWidth;
    target.classList.add('meta-flash');
    global.setTimeout(function () { target.classList.remove('meta-flash'); }, 4000);
  }

  // -- centre: generated SAS ------------------------------------------------

  /** Mirrors file_name() in python/tlf_generate_sas.py — keep the two in step. */
  function sasFileName(report) {
    var stem = normalizeProgramName(
      V.text(report.tab_program_name).replace(/\.sas$/i, ''));
    if (!stem) stem = normalizeProgramName(V.text(report.tab_number)) || 'tlf_report';
    return stem.replace(/[^a-z0-9_.\-]/g, '_') + '.sas';
  }

  function renderSas(forceReload) {
    var report = currentReport();
    if (!report) return;
    var name = sasFileName(report);
    dom.sasPath.textContent = 'generated/' + name;

    if (!forceReload && state.sasCache[name] !== undefined) {
      showSas(report, state.sasCache[name]);
      return;
    }
    setBusyStatus(dom.sasStatus, 'Loading generated/' + name + '…',
      'strip-status busy');
    Api.sas(name).then(function (payload) {
      state.sasCache[name] = payload.content;
      showSas(report, payload.content);
    }).catch(function () {
      state.sasCache[name] = null;
      showSas(report, null);
    });
  }

  function showSas(report, text) {
    var status = reportStatus(report);
    dom.sasCode.innerHTML = '';
    if (dom.sasPanel) {
      dom.sasPanel.classList.toggle('is-collapsed', state.sasPanelCollapsed);
    }

    if (text === null) {
      if (dom.sasCodeView) dom.sasCodeView.classList.remove('is-mega-lines');
      dom.sasStatus.className = 'strip-status warn';
      dom.sasStatus.textContent = Api.connected
        ? 'Not generated yet — press “Generate this report”.'
        : 'Nothing generated for this report yet, and the server is not ' +
          'running to generate it.';
      renderSasPanelControls();
      return;
    }
    var lineCount = text.split('\n').length;
    if (dom.sasCodeView) {
      dom.sasCodeView.style.setProperty('--sas-line-digits',
        String(Math.max(1, String(lineCount).length)));
      dom.sasCodeView.classList.toggle('is-mega-lines',
        lineCount > 1000000);
    }
    if (!status.summary.canGenerate) {
      dom.sasStatus.className = 'strip-status err';
      dom.sasStatus.textContent = 'This metadata has ' + status.summary.errors +
        ' error(s), so the file below is out of date until they are fixed and ' +
        'it is regenerated.';
    } else if (status.summary.warnings) {
      dom.sasStatus.className = 'strip-status warn';
      dom.sasStatus.textContent = status.summary.warnings +
        ' warning(s) — generated, but read the notes in the program header.';
    } else {
      dom.sasStatus.className = 'strip-status';
      dom.sasStatus.textContent = lineCount.toLocaleString() + ' lines.';
    }
    dom.sasCode.appendChild(highlightSas(text));
    renderSasPanelControls();
  }

  function iconSvg(name) {
    var icons = {
      expand: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 3H3v5"/><path d="M3 3l7 7"/><path d="M16 3h5v5"/><path d="M21 3l-7 7"/><path d="M8 21H3v-5"/><path d="M3 21l7-7"/><path d="M16 21h5v-5"/><path d="M21 21l-7-7"/></svg>',
      restore: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M10 3v7H3"/><path d="M3 10l7-7"/><path d="M14 3v7h7"/><path d="M21 10l-7-7"/><path d="M10 21v-7H3"/><path d="M3 14l7 7"/><path d="M14 21v-7h7"/><path d="M21 14l-7 7"/></svg>',
      fullscreen: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 3H3v5"/><path d="M16 3h5v5"/><path d="M21 16v5h-5"/><path d="M8 21H3v-5"/></svg>',
      exitFullscreen: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 3v6H3"/><path d="M15 3v6h6"/><path d="M21 15h-6v6"/><path d="M3 15h6v6"/></svg>',
      collapse: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 15l6-6 6 6"/></svg>',
      open: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>'
    };
    return icons[name] || '';
  }

  function setIconButton(button, label, pressed, icon) {
    if (!button) return;
    button.innerHTML = iconSvg(icon);
    button.setAttribute('aria-label', label);
    button.setAttribute('title', label);
    button.setAttribute('aria-pressed', pressed ? 'true' : 'false');
  }

  function renderSasPanelControls() {
    setIconButton(dom.btnExpandSasPanel,
      state.sasPanelExpanded ? 'Restore panel' : 'Expand panel',
      state.sasPanelExpanded,
      state.sasPanelExpanded ? 'restore' : 'expand');
    var inFullscreen = !!(document.fullscreenElement &&
      document.fullscreenElement === dom.sasPanel);
    setIconButton(dom.btnFullscreenSasPanel,
      inFullscreen ? 'Exit fullscreen' : 'Enter fullscreen',
      inFullscreen,
      inFullscreen ? 'exitFullscreen' : 'fullscreen');
    setIconButton(dom.btnCollapseSasPanel,
      state.sasPanelCollapsed ? 'Restore viewer' : 'Collapse viewer',
      state.sasPanelCollapsed,
      state.sasPanelCollapsed ? 'open' : 'collapse');
  }

  function renderHistoryPanelControls() {
    setIconButton(dom.btnExpandHistoryPanel,
      state.historyPanelExpanded ? 'Restore panel' : 'Expand panel',
      state.historyPanelExpanded,
      state.historyPanelExpanded ? 'restore' : 'expand');
    var inFullscreen = !!(document.fullscreenElement &&
      document.fullscreenElement === dom.historyPanel);
    setIconButton(dom.btnFullscreenHistoryPanel,
      inFullscreen ? 'Exit fullscreen' : 'Enter fullscreen',
      inFullscreen,
      inFullscreen ? 'exitFullscreen' : 'fullscreen');
  }

  function preserveSasScroll(callback) {
    var viewer = dom.sasCodeView;
    var left = viewer ? viewer.scrollLeft : 0;
    var top = viewer ? viewer.scrollTop : 0;
    callback();
    if (!viewer) return;
    global.requestAnimationFrame(function () {
      viewer.scrollLeft = left;
      viewer.scrollTop = top;
    });
  }

  function preserveHistoryScroll(callback) {
    var list = dom.historyList;
    var detail = dom.historyDetail;
    var listTop = list ? list.scrollTop : 0;
    var detailTop = detail ? detail.scrollTop : 0;
    callback();
    global.requestAnimationFrame(function () {
      if (list) list.scrollTop = listTop;
      if (detail) detail.scrollTop = detailTop;
    });
  }

  function openHistoryPanel() {
    if (!dom.historyPanel) return;
    dom.historyPanel.classList.add('is-open');
    var head = dom.historyPanel.querySelector('.fgroup-head');
    if (head) head.setAttribute('aria-expanded', 'true');
  }

  function setSasPanelExpanded(expanded) {
    if (expanded && state.historyPanelExpanded) setHistoryPanelExpanded(false);
    preserveSasScroll(function () {
      state.sasPanelExpanded = !!expanded;
      document.body.classList.toggle('sas-panel-expanded',
        state.sasPanelExpanded);
      renderSasPanelControls();
    });
  }

  function toggleSasPanelExpanded() {
    setSasPanelExpanded(!state.sasPanelExpanded);
  }

  function setHistoryPanelExpanded(expanded) {
    if (expanded && state.sasPanelExpanded) setSasPanelExpanded(false);
    preserveHistoryScroll(function () {
      state.historyPanelExpanded = !!expanded;
      if (state.historyPanelExpanded) openHistoryPanel();
      document.body.classList.toggle('history-panel-expanded',
        state.historyPanelExpanded);
      renderHistoryPanelControls();
    });
  }

  function toggleHistoryPanelExpanded() {
    setHistoryPanelExpanded(!state.historyPanelExpanded);
  }

  function toggleSasPanelCollapsed() {
    preserveSasScroll(function () {
      state.sasPanelCollapsed = !state.sasPanelCollapsed;
      dom.sasPanel.classList.toggle('is-collapsed', state.sasPanelCollapsed);
      renderSasPanelControls();
    });
  }

  function toggleSasPanelFullscreen() {
    if (!dom.sasPanel || !dom.sasPanel.requestFullscreen) {
      toast('Fullscreen is not available in this browser.', 'err');
      return;
    }
    if (document.fullscreenElement === dom.sasPanel) {
      document.exitFullscreen();
      return;
    }
    dom.sasPanel.requestFullscreen().then(renderSasPanelControls)
      .catch(function (error) {
        toast('Could not enter fullscreen: ' + (error.message || error), 'err');
      });
  }

  function toggleHistoryPanelFullscreen() {
    if (!dom.historyPanel || !dom.historyPanel.requestFullscreen) {
      toast('Fullscreen is not available in this browser.', 'err');
      return;
    }
    if (document.fullscreenElement === dom.historyPanel) {
      document.exitFullscreen();
      return;
    }
    openHistoryPanel();
    dom.historyPanel.requestFullscreen().then(renderHistoryPanelControls)
      .catch(function (error) {
        toast('Could not enter fullscreen: ' + (error.message || error), 'err');
      });
  }

  function rawSasForReport(report) {
    if (!report) return Promise.resolve(null);
    var name = sasFileName(report);
    var cached = state.sasCache[name];
    if (typeof cached === 'string') {
      return Promise.resolve({ name: name, text: cached });
    }
    if (cached === null || !Api.connected) {
      return Promise.resolve({ name: name, text: '' });
    }
    return Api.sas(name).then(function (payload) {
      var text = (payload && payload.content) || '';
      state.sasCache[name] = text;
      return { name: name, text: text };
    });
  }

  /**
   * Line numbers plus enough colour to navigate: comments, macro tokens and
   * quoted strings. Not a SAS parser — it runs per line and never spans one.
   */
  function highlightSas(text) {
    var fragment = document.createDocumentFragment();
    text.replace(/\s+$/, '').split('\n').forEach(function (line, index) {
      fragment.appendChild(el('span', 'ln', String(index + 1)));
      var trimmed = line.trim();
      if (trimmed.charAt(0) === '*' || trimmed.indexOf('/*') === 0 ||
          trimmed.indexOf('*/') === 0) {
        fragment.appendChild(el('span', 'cmt', line));
      } else {
        var pattern = /(%[A-Za-z_][A-Za-z0-9_]*|&[A-Za-z_][A-Za-z0-9_.]*|'[^']*'|"[^"]*")/g;
        var last = 0, match;
        while ((match = pattern.exec(line)) !== null) {
          if (match.index > last) {
            fragment.appendChild(
              document.createTextNode(line.slice(last, match.index)));
          }
          var token = match[0];
          var cls = (token.charAt(0) === "'" || token.charAt(0) === '"')
            ? 'str' : 'mcr';
          fragment.appendChild(el('span', cls, token));
          last = match.index + token.length;
        }
        if (last < line.length) {
          fragment.appendChild(document.createTextNode(line.slice(last)));
        }
      }
      fragment.appendChild(document.createTextNode('\n'));
    });
    return fragment;
  }

  /**
   * Line numbers plus VS Code-style JSON token classes. Like highlightSas(),
   * this runs per line and never spans one; JSON.stringify escapes embedded
   * newlines as \n, so a rendered string cannot spill across lines.
   */
  function highlightJson(text) {
    var fragment = document.createDocumentFragment();
    text.split('\n').forEach(function (line, index) {
      fragment.appendChild(el('span', 'ln', String(index + 1)));
      var pattern =
        /("(?:[^"\\]|\\.)*")(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b/g;
      var last = 0, match;
      while ((match = pattern.exec(line)) !== null) {
        if (match.index > last) {
          fragment.appendChild(
            document.createTextNode(line.slice(last, match.index)));
        }
        if (match[1] !== undefined) {
          if (match[2] !== undefined) {
            fragment.appendChild(el('span', 'jk', match[1]));
            fragment.appendChild(document.createTextNode(match[2]));
          } else {
            fragment.appendChild(el('span', 'js', match[1]));
          }
        } else if (match[3] !== undefined) {
          fragment.appendChild(el('span', 'jn', match[3]));
        } else {
          fragment.appendChild(el('span', 'jb', match[4]));
        }
        last = match.index + match[0].length;
      }
      if (last < line.length) {
        fragment.appendChild(document.createTextNode(line.slice(last)));
      }
      fragment.appendChild(document.createTextNode('\n'));
    });
    return fragment;
  }

  // -- centre: the file itself ---------------------------------------------

  function renderJson() {
    var report = currentReport();
    if (!report) {
      dom.jsonCode.textContent = '';
      dom.jsonCode.dataset.rawJson = '';
      return;
    }
    var payload = state.showNormalized ? V.normalizeReport(report) : report;
    var text = JSON.stringify(payload, null, 2);
    dom.jsonCode.textContent = '';
    dom.jsonCode.dataset.rawJson = text;
    dom.jsonCode.appendChild(highlightJson(text));
    dom.jsonScope.textContent = state.showNormalized
      ? 'selected report, with defaults applied'
      : 'selected report, as stored';
    dom.btnNormalized.setAttribute('aria-pressed',
      state.showNormalized ? 'true' : 'false');
    dom.btnNormalized.classList.toggle('btn-dark', state.showNormalized);
    renderArsWarningButton();
  }

  function renderArsWarningButton() {
    if (!dom.btnViewArsWarnings) return;
    var count = (state.arsMappingWarnings || []).length;
    dom.btnViewArsWarnings.hidden = !count;
    dom.btnViewArsWarnings.textContent = count
      ? 'View Mapping Warnings (' + count + ')'
      : 'View Mapping Warnings';
  }

  function warningValue(warning, key) {
    return warning && warning[key] ? String(warning[key]) : '';
  }

  function openArsWarningsDialog() {
    if (!dom.arsWarningsDialog || !dom.arsWarningsList) return;
    dom.arsWarningsList.innerHTML = '';
    var warnings = state.arsMappingWarnings || [];
    if (!warnings.length) {
      dom.arsWarningsList.appendChild(el('div', 'dialog-note',
        'No mapping warnings are available.'));
    }
    warnings.forEach(function (warning) {
      var card = el('div', 'ars-warning');
      var title = warningValue(warning, 'tlfNumber') ||
        warningValue(warning, 'programName') || 'TLF';
      card.appendChild(el('div', 'ars-warning-title', title));
      [
        ['Program', warningValue(warning, 'programName')],
        ['Field', warningValue(warning, 'field')],
        ['Reason', warningValue(warning, 'reason')],
        ['Value', warningValue(warning, 'value')],
        ['Saved As', warningValue(warning, 'parameter')]
      ].forEach(function (pair) {
        if (!pair[1]) return;
        var line = el('div', 'ars-warning-line');
        line.appendChild(el('span', 'k', pair[0]));
        line.appendChild(el('span', null, pair[1]));
        card.appendChild(line);
      });
      dom.arsWarningsList.appendChild(card);
    });
    dom.arsWarningsDialog.showModal();
  }

  // -- right rail -----------------------------------------------------------

  function renderContext() {
    var report = currentReport();
    dom.summaryLines.innerHTML = '';
    dom.issueList.innerHTML = '';

    if (!report) {
      dom.summaryBadge.className = 'ctx-badge';
      dom.summaryBadge.textContent = 'no report';
      dom.issueBadge.textContent = '—';
      dom.issueList.appendChild(el('li', 'issue-empty', 'Nothing to check yet.'));
      renderMiniVersions();
      return;
    }

    var n = V.normalizeReport(report);
    var status = reportStatus(report);
    var s = status.summary;

    dom.summaryBadge.className = 'ctx-badge ' + s.status;
    dom.summaryBadge.textContent = s.status === 'ok' ? 'ready to generate'
      : (s.status === 'error'
          ? s.errors + ' error' + (s.errors > 1 ? 's' : '')
          : s.warnings + ' warning' + (s.warnings > 1 ? 's' : ''));

    var counts = n.rows.reduce(function (acc, row) {
      if (row.row_summary === 'count') acc.count++;
      else if (row.row_summary === 'summ') acc.summ++;
      if (!row.row_var) acc.labels++;
      return acc;
    }, { count: 0, summ: 0, labels: 0 });

    addLine('Program', report.tab_program_name || '—', true);
    addLine('Shell', n.tab_shell_template || 'generic', true);
    addLine('Datasets', (n.tab_datasets || []).join(' | ') || '—', true);
    addLine('Rows', n.rows.length + ' (' + counts.count + ' count, ' +
      counts.summ + ' summ, ' + counts.labels + ' label)');
    addLine('Denoms', n.denominators.length
      ? n.denominators.map(function (d) {
          return 'bign' + d.nbign_ord + ': ' + d.where;
        }).join('\n')
      : 'none', true);
    addLine('Page size', String(n.tab_page_size) +
      (V.toInt(report.tab_page_size) === null ? ' (default)' : ''));
    addLine('First col', String(n.tab_firstcol_nchar) +
      (V.toInt(report.tab_firstcol_nchar) === null ? ' (default)' : ''));
    addLine('Total col', n.tab_total_trt === 'Y'
      ? (n.tab_total_trtlab || 'Total') : 'none');
    var analysis = analysisStatus(report);
    addLine('Language', analysis.status === 'complete'
      ? 'Analytically complete'
      : (analysis.errors + analysis.review) + ' analysis specification' +
        ((analysis.errors + analysis.review) === 1 ? '' : 's') + ' required');

    dom.issueBadge.textContent = status.issues.length
      ? s.errors + 'e / ' + s.warnings + 'w' : 'clean';
    if (!status.issues.length) {
      dom.issueList.appendChild(el('li', 'issue-empty',
        'No problems found. Ready to generate.'));
    } else {
      status.issues.forEach(function (issue) {
        dom.issueList.appendChild(buildIssue(issue));
      });
    }
    renderMiniVersions();
  }

  function buildIssue(issue) {
    var li = el('li', issue.severity === V.ERROR ? 'err' : 'warn');
    li.appendChild(document.createTextNode(issue.message));
    var where = [];
    if (issue.row !== null && issue.row !== undefined) where.push('row ' + issue.row);
    if (issue.field) where.push(issue.field);
    where.push(issue.rule);
    li.appendChild(el('span', 'where', where.join(' · ')));

    if (issue.row !== null && issue.row !== undefined) {
      li.classList.add('clickable');
      li.title = 'Jump to row ' + issue.row;
      li.addEventListener('click', function () {
        switchTab('rows');
        grid.select(issue.row);
        renderInspector();
        var control = dom.rowGridBody.querySelector(
          'tr[data-order="' + issue.row + '"] [data-field]');
        if (control) control.focus();
      });
    } else if (issue.field) {
      li.classList.add('clickable');
      li.title = 'Jump to ' + issue.field;
      li.addEventListener('click', function () {
        if (issue.field.indexOf('analysis_spec') === 0) {
          switchTab('analysis');
          global.setTimeout(function () {
            var editor = dom.analysisSpecView &&
              dom.analysisSpecView.querySelector('.spec-editor');
            if (editor) editor.focus();
          }, 0);
          return;
        }
        switchTab('report');
        var control = dom.reportFields.querySelector(
          '[data-field="' + issue.field + '"]');
        if (control) {
          var group = control.closest('.fgroup');
          if (group && !group.classList.contains('is-open')) {
            group.querySelector('.fgroup-head').click();
          }
          control.focus();
          control.scrollIntoView({ block: 'center', behavior: 'smooth' });
        }
      });
    }
    return li;
  }

  function addLine(key, value, mono) {
    var wrap = el('div');
    wrap.appendChild(el('dt', null, key));
    var dd = el('dd', (mono ? 'mono' : '') +
      (value === '—' || value === 'none' ? ' none' : ''), value);
    dd.style.whiteSpace = 'pre-line';
    wrap.appendChild(dd);
    dom.summaryLines.appendChild(wrap);
  }

  function renderMiniVersions() {
    var host = dom.miniVersions;
    host.innerHTML = '';
    dom.versionBadge.textContent = versionsOn()
      ? String(state.history.length) : 'off';

    if (!versionsOn()) {
      host.appendChild(el('li', 'issue-empty',
        Api.connected ? ((state.git && state.git.error) ||
                         'Versions are not available here.')
                      : 'Start the server to record versions.'));
      dom.btnOpenHistory.disabled = false;
      return;
    }
    if (!state.history.length) {
      host.appendChild(el('li', 'issue-empty',
        'No versions yet. Your first Save creates one.'));
      return;
    }
    state.history.slice(0, 4).forEach(function (commit) {
      var li = el('li');
      li.appendChild(el('span', 'mv-id mono', commit.versionId));
      li.appendChild(el('span', 'mv-msg', commit.message));
      li.appendChild(el('span', 'mv-age mono',
        global.TLFHistory.relativeTime(commit.date)));
      li.addEventListener('click', function () { switchTab('history'); });
      host.appendChild(li);
    });
  }

  function renderSaveState() {
    var node = dom.saveState;
    if (!Api.connected) {
      node.className = 'save-state mono offline';
      node.textContent = state.dirty ? 'unsaved · standalone' : 'standalone';
      return;
    }
    if (state.dirty) {
      node.className = 'save-state mono dirty';
      node.textContent = 'unsaved changes';
    } else {
      node.className = 'save-state mono clean';
      node.textContent = state.history.length
        ? 'saved · ' + state.history[0].versionId : 'saved';
    }
  }

  // -- orchestration --------------------------------------------------------

  function renderAll() {
    renderRail();
    renderWorkHead();
    renderReportFields();

    var report = currentReport();
    if (report) {
      var status = reportStatus(report);
      grid.setData(report.rows || [], status.issues, report);
      if (grid.setSelectionMap) {
        grid.setSelectionMap(rowSelectionMapForReport(report));
      }
    } else {
      grid.setData([], []);
    }

    if (state.tab === 'preview') renderPreview();
    if (state.tab === 'analysis') renderAnalysisSpec();
    if (state.tab === 'history') {
      refreshHistoryView();
      renderJson();
    }
    if (state.tab === 'sas') renderSas(false);
    renderInspector();
    renderContext();
    renderSaveState();
  }

  function selectReport(index) {
    saveCurrentRowSelections();
    state.selected = index;
    state.sasCache = {};
    if (grid) grid.selected = null;
    renderAll();
  }

  function switchTab(tab) {
    if (state.sasPanelExpanded && tab !== 'sas') setSasPanelExpanded(false);
    if (state.historyPanelExpanded && tab !== 'history') {
      setHistoryPanelExpanded(false);
    }
    state.tab = tab;
    Array.prototype.forEach.call(dom.editorTabs.querySelectorAll('.seg-btn'),
      function (button) {
        var on = button.dataset.tab === tab;
        button.classList.toggle('is-on', on);
        button.setAttribute('aria-selected', on ? 'true' : 'false');
        button.tabIndex = on ? 0 : -1;
      });
    Array.prototype.forEach.call(document.querySelectorAll('.tab-panel'),
      function (panel) {
        panel.classList.toggle('is-on', panel.dataset.panel === tab);
    });
    if (tab === 'preview') renderPreview();
    if (tab === 'analysis') renderAnalysisSpec();
    if (tab === 'sas') renderSas(false);
    if (tab === 'history') {
      refreshHistoryView();
      renderJson();
    }
    renderInspector();
  }

  // -- saving ---------------------------------------------------------------

  function openSaveDialog() {
    var change = describeChanges();

    if (!Api.connected) {
      exportCopy();
      return;
    }
    if (!state.dirty) {
      toast('Nothing to save — no changes since the last version');
      return;
    }

    dom.saveDescription.value = change.summary === 'No changes' ? '' : change.summary;
    dom.saveTarget.textContent = 'Writes ' + shortPath(
      (Api.server && Api.server.metadataFile) || 'data/tlf_metadata.json') +
      (versionMode() === 'git'
        ? ' and records a version as ' + state.git.author.name + '.'
        : versionMode() === 'files'
          ? ' and keeps a dated copy in data/versions/, because Git is not ' +
            'available here.'
          : '. No version will be recorded.');
    if (state.afterSave && state.afterSave.programCount) {
      dom.saveTarget.textContent += ' Then generates ' +
        state.afterSave.programCount + ' ' +
        (state.afterSave.programCount === 1 ? 'program' : 'programs') +
        ' into ' + state.afterSave.folder + '.';
    }

    dom.saveChanges.innerHTML = '';
    change.lines.slice(0, 8).forEach(function (line) {
      dom.saveChanges.appendChild(el('div', 'change-line ' + line.kind, line.text));
    });
    if (change.lines.length > 8) {
      dom.saveChanges.appendChild(el('div', 'change-line',
        'and ' + (change.lines.length - 8) + ' more'));
    }

    var totals = totalIssues();
    dom.saveWarn.hidden = totals.errors === 0;
    if (totals.errors) {
      dom.saveWarn.textContent = totals.errors + ' validation error(s) across ' +
        'the file. Saving is fine — generation is what needs them fixed.';
    }

    dom.saveDialog.showModal();
    dom.saveDescription.focus();
  }

  function totalIssues() {
    var numbers = reports().map(function (r) { return r.tab_number; });
    var errors = 0, warnings = 0;
    reports().forEach(function (report) {
      var summary = V.summarize(
        V.validateReport(report, numbers, templateSpecs(), reports().map(function (r) { return r.tab_program_name; })));
      errors += summary.errors;
      warnings += summary.warnings;
    });
    Api.logStart('validate-all', 'validate all reports', {
      reports: reports().length
    }).then(function (id) {
      Api.logEnd(id, true, {
        reports: reports().length,
        errors: errors,
        warnings: warnings
      });
    });
    return { errors: errors, warnings: warnings };
  }

  function tocLinesChangedSinceSave() {
    var before;
    try { before = JSON.parse(state.savedSnapshot || '{"reports":[]}'); }
    catch (error) { before = { reports: [] }; }
    function lines(doc) {
      return JSON.stringify((doc.reports || []).map(function (report) {
        return [report.tab_program_name, report.titles || [], report.footnotes || []];
      }));
    }
    return lines(before) !== lines(state.metadata);
  }

  function withTocNotice(message) {
    if (!state.tocNoticePending || state.tocNoticeShown) return message;
    state.tocNoticePending = false;
    state.tocNoticeShown = true;
    return (message ? message + ' ' : '') +
      'Titles print from the study TOC. Refresh the TOC used by SAS so the RTF shows this change.';
  }

  function performSave(force) {
    var tocChanged = tocLinesChangedSinceSave();
    var description = (dom.saveDescription.value || '').trim();
    dom.saveConfirm.disabled = true;
    state.saveConflictPending = false;
    return Api.save(state.metadata, description, state.baseSha, force)
      .then(function (payload) {
        if (payload.conflict) {
          state.saveConflictPending = true;
          handleConflict(payload);
          return false;
        }
        state.savedSnapshot = serialize();
        state.dirty = false;
        state.history = payload.history || state.history;
        state.baseSha = payload.sha || state.baseSha;
        if (payload.storage && state.git) state.git.storage = payload.storage;
        renderAll();
        refreshHistoryView();
        if (payload.committed || payload.versioned) {
          toast('Saved as ' +
            ((state.history[0] && state.history[0].versionId) || 'a new version'));
        } else if (payload.gitError && payload.storage !== 'files') {
          // The startup banner is where this is explained properly; at save
          // time it only needs to say what did and did not happen.
          toast('Saved to disk. Version history is off because Git is not ' +
            'installed.');
          renderGitBanner();
        } else {
          toast('Saved — the file was already up to date');
        }
        if (tocChanged && !state.tocNoticeShown) {
          state.tocNoticePending = true;
          if (!state.afterSave) toast(withTocNotice(''));
        }
        return true;
      })
      .catch(function (error) {
        toast('Could not save: ' + (error.message || error), 'err');
        return false;
      })
      .then(function (saved) {
        dom.saveConfirm.disabled = false;
        return saved;
      });
  }

  function handleConflict(payload) {
    confirmDialog(
      'This file changed on disk',
      'Something else has saved the TLF Studio file since you opened it — ' +
      'another tab, an import, or a Git operation. Saving now will replace ' +
      'that version with yours. Your version becomes the newest one and ' +
      'theirs stays in history, so nothing is lost either way.',
      'Overwrite with mine'
    ).then(function (ok) {
      if (ok) {
        performSave(true).then(finishSaveContinuation);
      } else {
        state.afterSave = null;
      }
      state.saveConflictPending = false;
    });
  }

  function finishSaveContinuation(saved) {
    var next = state.afterSave;
    if (!state.saveConflictPending) state.afterSave = null;
    state.saveSubmitting = false;
    if (saved && next && typeof next.run === 'function') next.run();
  }

  function runFolder() {
    if (!Api.connected) return '';
    return state.programFolder || (state.server && state.server.generatedDir) || '';
  }

  function renderRunProgramsButton() {
    dom.btnRunPrograms.hidden = !runFolder();
    dom.btnRunPrograms.disabled = !!state.runningPrograms;
    if (!state.runningPrograms) dom.btnRunPrograms.textContent = 'Run Programs';
  }

  function setRunningPrograms(names) {
    var next = {};
    (names || []).forEach(function (name) { next[name] = true; });
    var previous = Object.keys(state.runningNow).sort();
    if (JSON.stringify(previous) === JSON.stringify(Object.keys(next).sort())) return;
    state.runningNow = next;
    updateRailRunning();
  }

  function runCheckedPrograms() {
    if (state.runningPrograms) return;
    var active = document.activeElement;
    if (active && typeof active.blur === 'function') active.blur();
    var folder = runFolder();
    if (!folder) {
      toast('Save programs to a folder while connected before running them.', 'err');
      return;
    }
    var programs = checkedSasPrograms();
    var open = currentReport();
    var openSkipped = open && !isReportChecked(open) ? open : null;
    if (!programs.length) {
      toast(open ? 'Check ' + open.tab_number + ' in the list to run it.' :
        'Select at least one TLF before running programs.', 'err');
      return;
    }
    if (isUncPath(folder)) {
      toast('Could not run programs: The program folder uses a network UNC path. Use a mapped drive path, such as C:\\StudyData.',
        'err', {label: 'Browse', run: browseProgramFolder});
      return;
    }
    if (state.dirty) {
      state.afterSave = {folder: folder, programCount: programs.length, run: startRun};
      openSaveDialog();
      return;
    }
    startRun();

    function startRun() {
      if (state.runningPrograms) return;
      state.runningPrograms = true;
      renderRunProgramsButton();
      var runProgress = global.TLFRunProgress;
      var tracker = runProgress.create(programs.length);
      function progress(done, total, label, running, estimates, finished) {
        setRunningPrograms(running || []);
        var percent = runProgress.update(tracker, done, running || [], estimates || {}, Date.now());
        // The runner can finish its last program while the server is still finalizing the job.
        if (!finished) percent = Math.min(percent, runProgress.MAX);
        var message = 'Running ' + (label || '…') + ' ' + percent + '%...';
        dom.btnRunPrograms.textContent = message;
        dom.runProgramsStatus.textContent = message;
      }
      progress(0, programs.length, '');
      Api.runPrograms(folder, programs, progress, {
        regenerate: true, protocolNumber: protocolNumber()
      }).then(function (payload) {
        var counts = payload.counts || {};
        var notGenerated = counts.not_generated || 0;
        var failures = (counts.error || 0) + (counts.missing || 0) + (counts.ambiguous || 0) + notGenerated;
        var files = payload.files || [];
        files.forEach(function (file) {
          state.runResults[file.fileName] = {
            status: file.status, issues: file.issues, log: file.log, rtf: file.rtf,
            folder: payload.folder || folder
          };
        });
        renderRail();
        renderRtfButton();
        state.sasCache = {};
        renderSas(true);
        var first = files.find(function (file) { return file.status === 'not_generated'; }) ||
          files.find(function (file) { return file.status !== 'ok'; });
        var message = 'Ran ' + (files.length - notGenerated) + ' programs: ' + (counts.ok || 0) + ' OK, ' +
          failures + ' error' + (failures === 1 ? '' : 's');
        if (first) message += '. First failure: ' + first.fileName +
          ' (' + (first.error || 'see ' + first.log) + ')';
        if (openSkipped) message += ' ' + openSkipped.tab_number + ' (' + sasFileName(openSkipped) +
          ') is open but not checked, so it was not run.';
        dom.runProgramsStatus.textContent = message + (payload.script ? ' Script: ' + payload.script : '');
        toast(message, failures ? 'err' : undefined);
        playCompletionSound(failures === 0);
      }).catch(function (error) {
        var message = 'Could not run programs: ' + (error.message || error);
        dom.runProgramsStatus.textContent = message;
        toast(message, 'err', message.indexOf('UNC path') !== -1
          ? {label: 'Browse', run: browseProgramFolder} : undefined);
        playCompletionSound(false);
      }).finally(function () {
        state.runningPrograms = false;
        setRunningPrograms([]);
        renderRunProgramsButton();
      });
    }
  }

  function browseProgramFolder() {
    function applyFolder(folder) {
      if (!folder) return;
      if (isUncPath(folder)) {
        dom.uncPathValue.textContent = folder;
        dom.uncPathDialog.showModal();
        return;
      }
      dom.workPath.value = folder;
      return commitWorkPath();
    }
    return Api.pickFolder('').then(function (payload) {
      if (payload && payload.cancelled) {
        toast('No folder selected');
        return;
      }
      if (payload && payload.busy) {
        toast('A folder dialog is already open', 'err');
        return;
      }
      if (payload && payload.unavailable) {
        return openFolderPathDialog(state.programFolder).then(applyFolder);
      }
      if (payload && payload.path) return applyFolder(payload.path);
    }).catch(function (error) {
      toast('Could not choose a folder: ' + (error.message || error), 'err');
    });
  }

  function checkedSasPrograms() {
    var names = {};
    reports().forEach(function (report) {
      if (isReportChecked(report)) names[sasFileName(report)] = true;
    });
    return Object.keys(names);
  }

  function saveToFolder() {
    if (!Api.connected) {
      exportCopy();
      return;
    }
    var programs = checkedSasPrograms();
    if (!programs.length) {
      toast('Select at least one TLF before saving SAS programs.', 'err');
      return;
    }
    return openStudyDialog().then(function (study) {
      if (!study) return;
      writeLabel(study.name);
      continueSaveToFolder(study.folder, programs, study.name);
    }).catch(function (error) {
      toast('Could not save study programs: ' + (error.message || error), 'err');
    });
  }

  function isUncPath(value) {
    var path = String(value || '').trim().replace(/\//g, '\\');
    if (path.slice(0, 2) !== '\\\\') return false;
    if (path.slice(0, 4) === '\\\\?\\' || path.slice(0, 4) === '\\\\.\\') {
      return path.slice(4, 8).toUpperCase() === 'UNC\\';
    }
    return true;
  }

  function continueSaveToFolder(folder, programs, study) {
    if (!folder) return;
    if (isUncPath(folder)) {
      dom.uncPathValue.textContent = folder;
      dom.uncPathDialog.showModal();
      return;
    }
    if (state.dirty) {
      state.afterSave = {
        folder: folder,
        programCount: programs.length,
        run: function () { runGenerateToFolder(folder, programs, study); }
      };
      openSaveDialog();
      return;
    }
    runGenerateToFolder(folder, programs, study);
  }

  function openFolderPathDialog(folder) {
    return new Promise(function (resolve) {
      var dialog = dom.folderPathDialog;
      var form = dom.folderPathForm;
      var input = dom.folderPathInput;
      input.value = folder || '';
      dialog.returnValue = '';
      function cleanup(value) {
        form.removeEventListener('submit', submit);
        dialog.removeEventListener('close', close);
        resolve(value || '');
      }
      function submit(event) {
        event.preventDefault();
        dialog.close('use');
      }
      function close() {
        cleanup(dialog.returnValue === 'use' ? input.value.trim() : '');
      }
      form.addEventListener('submit', submit);
      dialog.addEventListener('close', close);
      dialog.showModal();
      input.focus();
      input.select();
    });
  }

  function openStudyDialog() {
    return new Promise(function (resolve) {
      var dialog = dom.studyDialog;
      var form = dom.studyForm;
      var nameInput = dom.studyNameInput;
      var pathInput = dom.studyPathInput;
      var result = null;
      var active = true;
      nameInput.value = protocolNumber();
      pathInput.value = state.programFolder || '';
      dialog.returnValue = '';
      function submit(event) {
        event.preventDefault();
        var name = nameInput.value.trim();
        var folder = pathInput.value.trim();
        if (!name || !folder) return;
        result = {name: name, folder: folder};
        dialog.close('save');
      }
      function close() {
        active = false;
        dom.studyBrowse.disabled = false;
        form.removeEventListener('submit', submit);
        dialog.removeEventListener('close', close);
        dom.studyBrowse.removeEventListener('click', browse);
        resolve(dialog.returnValue === 'save' ? result : null);
      }
      function browse() {
        var initialPath = pathInput.value.trim();
        dom.studyBrowse.disabled = true;
        Api.pickFolder(initialPath).then(function (payload) {
          if (!active || !dialog.open || !payload || payload.cancelled) return;
          if (payload.unavailable || payload.busy) {
            return openFolderPathDialog(initialPath).then(function (folder) {
              if (folder && active && dialog.open) {
                pathInput.value = folder;
                pathInput.focus();
              }
            });
          }
          if (payload.path) pathInput.value = payload.path;
        }).catch(function (error) {
          if (active) toast('Could not choose a folder: ' + (error.message || error), 'err');
        }).finally(function () {
          if (active) dom.studyBrowse.disabled = false;
        });
      }
      form.addEventListener('submit', submit);
      dialog.addEventListener('close', close);
      dom.studyBrowse.addEventListener('click', browse);
      dialog.showModal();
      nameInput.focus();
      nameInput.select();
    });
  }

  function openMacroDialog() {
    return new Promise(function (resolve) {
      var dialog = dom.macroDialog;
      var form = dom.macroForm;
      var pathInput = dom.macroPathInput;
      var browseButton = dom.macroBrowse;
      var active = true;
      pathInput.value = state.macroFolder;
      dialog.returnValue = '';

      function submit(event) {
        event.preventDefault();
        if (pathInput.value.trim()) dialog.close('save');
      }
      function close() {
        active = false;
        browseButton.disabled = false;
        form.removeEventListener('submit', submit);
        dialog.removeEventListener('close', close);
        browseButton.removeEventListener('click', browse);
        resolve(dialog.returnValue === 'save' ? pathInput.value.trim() : '');
      }
      function browse() {
        var initialPath = pathInput.value.trim();
        browseButton.disabled = true;
        Api.pickFolder(initialPath).then(function (payload) {
          if (!active || !dialog.open || !payload || payload.cancelled) return '';
          if (payload.unavailable || payload.busy) return openFolderPathDialog(initialPath);
          return payload.path;
        }).then(function (folder) {
          if (folder && active && dialog.open) {
            pathInput.value = folder;
            pathInput.focus();
          }
        }).catch(function (error) {
          if (active) toast('Could not choose a folder: ' + (error.message || error), 'err');
        }).finally(function () {
          if (active) browseButton.disabled = false;
        });
      }

      form.addEventListener('submit', submit);
      dialog.addEventListener('close', close);
      browseButton.addEventListener('click', browse);
      dialog.showModal();
      pathInput.focus();
      pathInput.select();
    });
  }

  function saveMacros() {
    if (!Api.connected) {
      toast('Connect to the local server to save SAS macros.', 'err');
      return;
    }
    if (state.savingMacros) {
      toast('SAS macros are still being saved.', 'busy');
      return;
    }
    state.savingMacros = true;
    var progress;
    return openMacroDialog().then(function (folder) {
      if (!folder) return;
      state.macroFolder = folder;
      if (isUncPath(folder)) {
        dom.uncPathValue.textContent = folder;
        dom.uncPathDialog.showModal();
        return;
      }
      progress = progressToast('Saving SAS Macros...');
      return Api.saveMacros(folder, function (done, total) {
        progress.set(total ? done / total : 0);
      }).then(function (payload) {
        return progress.finish().then(function () {
          var counts = payload.counts;
          var message = 'Saved ' + (counts.created + counts.replaced) +
            ' SAS macros to ' + payload.folder;
          if (counts.failed) {
            var failed = payload.files.filter(function (file) {
              return file.status === 'failed';
            }).map(function (file) { return file.fileName; });
            message += '. Could not save ' + failed.join(', ') + '.';
          }
          message += ' (' + counts.created + ' new' +
            (counts.replaced ? ', ' + counts.replaced + ' replaced' : '') + ')';
          toast(message, counts.failed ? 'err' : '');
        });
      });
    }).catch(function (error) {
      if (progress) progress.stop();
      toast('Could not save SAS macros: ' + (error.message || error), 'err');
    }).finally(function () {
      state.savingMacros = false;
    });
  }

  function countsSummary(counts) {
    counts = counts || {};
    return (counts.created || 0) + ' new, ' +
      (counts.updated || 0) + ' updated, ' +
      (counts.unchanged || 0) + ' unchanged, ' +
      (counts.ambiguous || 0) + ' ambiguous, ' +
      (counts.failed || 0) + ' failed, ' +
      (counts.stale || 0) + ' stale' +
      (counts.removed > 0 ? ', ' + counts.removed + ' stale stubs removed' : '') +
      (counts.archived > 0 ? ', ' + counts.archived + ' archived' : '');
  }

  function savedSummary(counts) {
    var summary = ((counts.created || 0) + (counts.updated || 0) +
      (counts.unchanged || 0)) + ' saved';
    ['failed', 'ambiguous', 'stale', 'archived'].forEach(function (status) {
      if (counts[status]) summary += ', ' + counts[status] + ' ' + status;
    });
    return summary;
  }

  function statusLabel(status) {
    var labels = {
      created: 'Created', updated: 'Updated', unchanged: 'Unchanged',
      ambiguous: 'Ambiguous', failed: 'Failed', stale: 'Stale',
      not_applicable: 'Not applicable', removed: 'Removed', archived: 'Archived'
    };
    return labels[status] || (status ? status.charAt(0).toUpperCase() + status.slice(1) : 'Unknown');
  }

  var STATUS_INFO = {
    created: {
      meaning: 'A new SAS program was written at the selected folder root.',
      causes: ['No file with this name was found in the folder scan. Hidden, archived and symlinked folders are excluded.'],
      fix: 'No action is needed. The program is ready for review and execution.'
    },
    updated: {
      meaning: 'The existing program was replaced with newly generated SAS.',
      causes: ['Exactly one matching file existed and its content differed. Its previous version was archived before replacement; its location, casing and line endings were preserved.'],
      fix: 'Review the new program. The previous version is available at the archive path below.'
    },
    unchanged: {
      meaning: 'The existing program already matched the generated SAS byte for byte.',
      causes: ['The file was not rewritten, its modified date was kept, and no archive copy was created.'],
      fix: 'No action is needed.'
    },
    ambiguous: {
      meaning: 'Multiple files matched this program name, so nothing was written for it.',
      causes: ['TLF Studio found more than one matching copy and did not choose between them.'],
      fix: 'Keep one copy in the selected folder tree, then Save again. Review all matching paths below.'
    },
    failed: {
      meaning: 'TLF Studio could not generate, write, remove or archive this file.',
      causes: ['The report may be missing or have metadata validation errors.',
        'Generation or a required support program may be unavailable.',
        'The target may be outside the folder, locked or inaccessible. The error details below identify the failure.'],
      fix: 'Resolve the exact error below, check metadata and required templates or file permissions, then Save again.'
    },
    stale: {
      meaning: 'A program for a Not applicable report remains in the selected folder.',
      causes: ['The file is not an untouched TLF Studio placeholder, or its name is shared with an active report or support program. It was left in place.'],
      fix: 'Review the file before moving it yourself, or reactivate the report if it is needed.'
    },
    removed: {
      meaning: 'An untouched TLF Studio placeholder for a Not applicable report was deleted.',
      causes: ['The report is Not applicable and the file matched the Studio placeholder format.'],
      fix: 'No action is needed unless the report should be active. Reactivate it and Save again if required.'
    },
    not_applicable: {
      meaning: 'No program was generated because this report is Not applicable for the study.',
      causes: ['The saved metadata marks this report as Not applicable. Its study reason is shown below when available.'],
      fix: 'Leave this status if correct, or update the report study status and Save again.'
    },
    archived: {
      meaning: 'The program was moved into the selected folder’s archive directory.',
      causes: ['Its opening header identifies it as a TLF Studio program, but its report no longer exists in metadata.'],
      fix: 'No action is needed. Review the archived copy below if the deleted report is still required.'
    }
  };

  function statusInfo(file) {
    file = file || {};
    var info = Object.prototype.hasOwnProperty.call(STATUS_INFO, file.status)
      ? STATUS_INFO[file.status] : {
        meaning: 'This file has a status that is not recognized by this version of TLF Studio.',
        causes: ['The result may come from a different server version.'],
        fix: 'Review the file details and server log before trying Save again.'
      };
    var details = [];
    function add(label, values) {
      values = (Array.isArray(values) ? values : [values]).filter(function (value) {
        return value !== undefined && value !== null && String(value).trim() !== '';
      }).map(function (value) { return String(value); });
      if (values.length) details.push({label: label, values: values});
    }
    add('Program', file.fileName);
    add('Path', file.relativePath);
    add('Matching paths', file.matches);
    add('Archive path', file.archivedPath);
    add('Study reason', file.detail);
    add('Errors', file.errors);
    add('Warnings', file.warnings);
    return {
      label: (file.kind === 'support' ? 'Support program — ' : '') + statusLabel(file.status),
      meaning: info.meaning, causes: info.causes.slice(), fix: info.fix, details: details
    };
  }

  function openStatusInfoDialog(file) {
    var info = statusInfo(file);
    dom.statusInfoTitle.textContent = 'Program status: ' + info.label;
    dom.statusInfoMeaning.textContent = info.meaning;
    dom.statusInfoCauses.textContent = '';
    info.causes.forEach(function (cause) {
      dom.statusInfoCauses.appendChild(el('li', '', cause));
    });
    dom.statusInfoFix.textContent = info.fix;
    dom.statusInfoDetails.textContent = '';
    info.details.forEach(function (detail) {
      dom.statusInfoDetails.appendChild(el('h3', '', detail.label));
      detail.values.forEach(function (value) {
        dom.statusInfoDetails.appendChild(el('p', '', value));
      });
    });
    dom.statusInfoDialog.showModal();
  }

  function tocSaveLine(entry) {
    var line;
    if (entry.status === 'updated') {
      line = 'TOC updated: ' + (entry.changedRows || 0) + ' rows in ' + entry.path;
    } else if (entry.status === 'unchanged') {
      line = 'TOC already up to date: ' + entry.path;
    } else if (entry.status === 'not_found') {
      line = 'TOC not found: ' + entry.message;
    } else {
      line = 'TOC not updated: ' + entry.message + ' (' + entry.path + ')';
    }
    if ((entry.status === 'updated' || entry.status === 'unchanged') && entry.message) {
      line += '. ' + entry.message;
    }
    if ((entry.missing || []).length) {
      line += (/\.$/.test(line) ? ' ' : '. ') + 'Not in the TOC: ' + entry.missing.join(', ');
    }
    return line;
  }

  function runGenerateToFolder(folder, programs, study) {
    var progress = progressToast('Generating and Saving Programs...');
    Api.generateToFolder(folder, programs, study || protocolNumber(), function (done, total) {
      progress.set(total ? done / total : 0);
    }, study)
      .then(function (payload) {
        return progress.finish().then(function () {
          state.programFolder = payload.folder || folder;
          state.studies = payload.studies;
          renderStudyNav();
          renderRunProgramsButton();
          state.sasCache = {};
          renderSas(true);
          openSaveProgramsDialog(payload);
          var counts = payload.counts || {};
          var attention = (counts.failed || 0) + (counts.ambiguous || 0) + (counts.stale || 0);
          var changed = (counts.created || 0) + (counts.updated || 0) +
            (counts.unchanged || 0);
          var message = attention
            ? 'Saved programs to ' + state.programFolder + '; ' + attention +
              ' need attention (' + countsSummary(counts) + ')'
            : 'Saved ' + changed + ' programs to ' + state.programFolder +
              ' (' + countsSummary(counts) + ')';
          var toc = payload.toc || [];
          if (toc.length) {
            var tocComplete = toc.every(function (entry) {
              return entry.status === 'updated' || entry.status === 'unchanged';
            });
            if (tocComplete) state.tocNoticePending = false;
            if (!tocComplete || toc.some(function (entry) { return (entry.missing || []).length; })) {
              attention++;
              message += '. TOC needs attention (e.g., ..\\..\\utilities\\TLF_TOC.xlsx). See the Save Programs dialog for details.';
            } else {
              var tocRows = toc.reduce(function (total, entry) { return total + (entry.changedRows || 0); }, 0);
              message += tocRows ? '. TOC updated (' + tocRows + ' rows).' : '. TOC already up to date.';
            }
          }
          toast(withTocNotice(message), attention ? 'err' : '');
          playCompletionSound(attention === 0);
        });
      })
      .catch(function (error) {
        progress.stop();
        toast(withTocNotice('Could not save programs: ' + (error.message || error)), 'err');
        playCompletionSound(false);
      });
  }

  function openSaveProgramsDialog(payload) {
    var counts = (payload && payload.counts) || {};
    dom.saveProgramsTarget.textContent = 'Target folder: ' +
      ((payload && payload.folder) || '');
    dom.saveProgramsCounts.textContent = savedSummary(counts);
    dom.saveProgramsList.innerHTML = '';
    ((payload && payload.files) || []).forEach(function (file) {
      var row = el('div', 'change-line program-result-row');
      row.appendChild(el('span', 'program-path',
        file.fileName || file.relativePath || '(unknown)'));
      var pill = el('button', 'status-badge ' + file.status, statusLabel(file.status));
      pill.type = 'button';
      pill.setAttribute('aria-haspopup', 'dialog');
      pill.title = 'What does ' + statusLabel(file.status) + ' mean?';
      pill.addEventListener('click', function () { openStatusInfoDialog(file); });
      row.appendChild(pill);
      if (file.archivedPath) {
        row.appendChild(document.createTextNode(' → archived to ' + file.archivedPath));
      }
      dom.saveProgramsList.appendChild(row);
    });
    ((payload && payload.toc) || []).forEach(function (entry) {
      dom.saveProgramsList.appendChild(el('div', 'change-line', tocSaveLine(entry)));
    });
    dom.saveProgramsDialog.showModal();
  }

  /* Export and import both come in two flavours. Excel is the one the menu
     leads with, because bulk-editing forty rows of a shell is what a
     spreadsheet is for; JSON stays because it is the format on disk and the
     one to reach for when something needs to be diffed or hand-fixed. */

  function exportPayload() {
    var payload = clone(state.metadata);
    payload.version = 2;
    payload.analysis_spec_version = '2.0';
    delete payload._import_warnings;
    (payload.reports || []).forEach(function (report) {
      report.tab_number = V.normalizeTlfNumber(report.tab_number);
      if (!report.analysis_spec) {
        report.analysis_spec = V.normalizeReport(report).analysis_spec;
      }
      (report.rows || []).forEach(function (row, index) { row.order = index + 1; });
      (report.titles || []).forEach(function (t, index) { t.order = index + 1; });
      (report.footnotes || []).forEach(function (f, i) { f.order = i + 1; });
    });
    return payload;
  }

  function selectedMetadataExportPayload() {
    var payload = exportPayload();
    payload.reports = (payload.reports || []).filter(function (report) {
      return isReportChecked(report);
    });
    return payload;
  }

  function selectedReportsPayload() {
    return selectedMetadataExportPayload();
  }

  function exportedName(extension) {
    var study = V.text(state.metadata && state.metadata.project_id);
    var base = 'tlf_metadata' + (study && study !== 'default' ? '_' + study : '');
    return base + '.' + extension;
  }

  /* The JSON card's Download is a normal export, so it carries a timestamp.
     exportedName() stays plain because exportCopy() feeds standalone Save. */
  function exportedTimestampedName(extension) {
    var study = V.text(state.metadata && state.metadata.project_id);
    var base = 'tlf_metadata' + (study && study !== 'default' ? '_' + study : '');
    return base + '_' + exportDateTime() + '.' + extension;
  }

  /* Exporting is not saving, but in standalone mode Save is a download too, so
     a JSON export there is the file the user is expected to keep — and leaving
     the editor marked dirty afterwards would be a lie. Excel is never the file
     on disk, so it never clears the dirty flag. */
  function exportCopy() {
    download(exportedName('json'),
      JSON.stringify(exportPayload(), null, 2) + '\n');
    if (!Api.connected) {
      state.savedSnapshot = serialize();
      state.dirty = false;
      renderSaveState();
      toast('Downloaded a copy — put it in data/ to keep it');
    } else {
      toast('Exported a copy of the TLF Studio file');
    }
  }

  function downloadLatestJson() {
    if (state.downloadingJson) return;
    state.downloadingJson = true;
    toast('Preparing TLF Studio JSON...', 'loading');

    afterStatusPaint(function () {
      Api.logStart('export-json', 'export TLF Studio JSON', {
        reports: reports().length
      }).then(function (logId) {
        try {
          var payload = exportPayload();
          var name = exportedTimestampedName('json');
          var text = JSON.stringify(payload, null, 2) + '\n';
          download(name, text, 'application/json');
          Api.logEnd(logId, true, {
            reports: (payload.reports || []).length,
            bytes: text.length
          });
          toast('Downloaded ' + name);
        } catch (error) {
          Api.logEnd(logId, false, {}, [error.message || error]);
          toast('Could not build the TLF Studio JSON file: ' +
            (error.message || error), 'err');
        } finally {
          state.downloadingJson = false;
        }
      });
    });
  }

  function exportWorkbook() {
    if (!global.TLFWorkbook) {
      toast('The Excel module did not load, so this study cannot be exported ' +
        'as a workbook.', 'err');
      return;
    }
    try {
      var payload = selectedMetadataExportPayload();
      if (!(payload.reports || []).length) {
        toast('Select at least one TLF before exporting TLF Metadata.', 'err');
        return;
      }
      var bytes = TLFWorkbook.write(payload, state.schema, {
        appVersion: VERSION_INFO.version,
        exportScope: reports().every(isReportChecked) ? 'all' : 'selected'
      });
      download('tlf_metadata_' + exportDateTime() + '.xlsx', bytes,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      toast('Exported ' + payload.reports.length +
        ' selected TLFs as an Excel workbook');
    } catch (error) {
      toast('Could not build the workbook: ' + (error.message || error), 'err');
    }
  }

  function exportArsJson() {
    if (!global.TLFArs || !global.TLFArs.convert) {
      toast('The CDISC ARS exporter did not load.', 'err');
      return;
    }
    saveCurrentRowSelections();
    var payload = exportPayload();
    var project = protocolNumber() || V.text(payload.project_id).trim();
    var result;
    try {
      result = global.TLFArs.convert(payload, {
        project: project,
        appVersion: VERSION_INFO.version
      });
      state.arsMappingWarnings = result.warnings || [];
      renderArsWarningButton();
    } catch (error) {
      toast('Could not export CDISC ARS JSON: ' +
        (error.message || error), 'err');
      return;
    }
    fetch(global.TLFArs.schemaPath, { cache: 'no-store' })
      .then(function (response) {
        if (!response.ok) {
          throw new Error('Could not load ' + global.TLFArs.schemaPath);
        }
        return response.json();
      })
      .then(function (schema) {
        var errors = global.TLFArs.validate(result.object, schema);
        if (errors.length) {
          toast('CDISC ARS export failed schema validation. ' +
            errors.length + ' schema error' +
            (errors.length === 1 ? '' : 's') + ': ' +
            errors.slice(0, 2).map(function (issue) {
              return issue.path + ' ' + issue.message;
            }).join('; '), 'err');
          return;
        }
        download(global.TLFArs.fileName(project),
          JSON.stringify(result.object, null, 2) + '\n',
          'application/json');
        toast('CDISC ARS JSON validation passed. ' +
          ((payload.reports || []).length) +
          ' Outputs exported. 0 schema errors.' +
          (state.arsMappingWarnings.length
            ? ' ' + state.arsMappingWarnings.length + ' mapping warnings.'
            : ''));
      })
      .catch(function (error) {
        toast('Could not export CDISC ARS JSON: ' +
        (error.message || error), 'err');
      });
  }

  function tocExportPayload() {
    saveCurrentRowSelections();
    var payload = exportPayload();
    var selected = [];
    (payload.reports || []).forEach(function (report) {
      if (isCategoryView() && reportCategory(report) !== state.groupBy) return;
      if (!isReportChecked(report)) return;
      var reportCopy = clone(report);
      var rowSelections = rowSelectionMapForReport(report);
      reportCopy.rows = (reportCopy.rows || []).filter(function (row) {
        return rowSelections[String(row.order)] === true;
      });
      if (reportCategory(report) === 'figures' ||
          (reportCopy.rows || []).length) {
        selected.push(reportCopy);
      }
    });
    payload.reports = selected;
    return payload;
  }

  function shellsExportPayload() {
    return tocExportPayload();
  }

  function downloadSasPrograms() {
    var selected = reports().filter(function (report) {
      return isReportChecked(report);
    });
    if (!selected.length) {
      toast('Select at least one TLF before downloading SAS programs.', 'err');
      return;
    }
    if (!requireProtocol('downloading SAS programs')) return;

    if (!global.fflate || !global.fflate.zipSync || !global.fflate.strToU8) {
      toast('The ZIP module did not load, so SAS programs cannot be downloaded.',
        'err');
      return;
    }

    var supportPrograms = [
      'm_tlf_pre.sas',
      'rk_ds_post.sas',
      'rk_ds_post_lab.sas'
    ];
    var names = {};
    selected.forEach(function (report) {
      names[sasFileName(report)] = true;
    });
    var files = Object.keys(names);
    if (!files.length) {
      toast('No generated SAS programs are available to download.', 'err');
      return;
    }

    var progress = progressToast('Preparing SAS programs…');
    Api.logStart('download-programs', 'download selected SAS programs', {
      programs: files.length
    }).then(function (logId) {
      return Api.programsBundle(files, protocolNumber(), function (done, total) {
        progress.set(0.9 * (total ? done / total : 0));
      }).then(function (payload) {
        return finishSasZipFromBundle(payload, files, logId, supportPrograms, progress);
      }).catch(function (error) {
        if (error && error.status === 404 && !error.jobPoll) {
          return downloadSasProgramsLegacy(files, logId, supportPrograms, progress);
        }
        Api.logEnd(logId, false, { programs: files.length },
          [error.message || error]);
        progress.stop();
        toast('Unable to create SAS Programs ZIP. ' +
          sasFailureMessage(error), 'err');
      });
    }).catch(function (error) {
      progress.stop();
      toast('Unable to create SAS Programs ZIP. ' + sasFailureMessage(error), 'err');
    });
  }

  function sasLogSuffix() {
    var logFile = state.server && state.server.logFile;
    return logFile ? ' — see ' + logFile : '';
  }

  function sasFailureMessage(failure) {
    if (!failure) return 'The server did not return a reason.' + sasLogSuffix();
    if (failure.reason === 'missing_file') {
      return (failure.error || failure.fileName + ' has not been generated.') +
        sasLogSuffix();
    }
    return (failure.error || failure.message || String(failure)) + sasLogSuffix();
  }

  function finishSasZipFromBundle(payload, requestedFiles, logId, supportPrograms, progress) {
    var zipInput = {};
    var dependencies = { 'm_tlf_pre.sas': true };
    var count = 0;
    var failed = (payload && payload.failed) || [];
    progress.set(0.9);

    ((payload && payload.files) || []).forEach(function (entry) {
      if (!entry || !entry.fileName || !entry.content) return;
      zipInput[entry.fileName] = global.fflate.strToU8(entry.content);
      scanZipDependencies(entry.content, dependencies);
      count++;
    });
    ((payload && payload.support) || []).forEach(function (entry) {
      if (!entry || !entry.fileName || !entry.content) return;
      zipInput[entry.fileName] = global.fflate.strToU8(entry.content);
      scanZipDependencies(entry.content, dependencies);
    });
    var supportPromise = ((payload && payload.support) ? Promise.resolve()
      : loadSupportDependencies(zipInput, dependencies, supportPrograms));

    return supportPromise.then(function () {
      if (!count) {
        var first = failed[0] || { error: 'No SAS programs were returned.' };
        Api.logEnd(logId, false, {
          programs: requestedFiles.length, missing: requestedFiles.length
        }, failed.map(function (item) {
          return item.fileName + ': ' + (item.reason || item.error || 'failed');
        }));
        progress.stop();
        toast('Unable to create SAS Programs ZIP. ' + sasFailureMessage(first), 'err');
        return;
      }
      progress.set(0.95);
      // Let the target reach the screen before synchronous compression.
      return progress.painted().then(function (ready) {
        if (!ready) return false;
        return new Promise(function (resolve) {
          afterStatusPaint(function () {
            try {
              var bytes = global.fflate.zipSync(zipInput);
              download('tlf_pgms_' + exportDateTime() + '.zip', bytes, 'application/zip');
              Api.logEnd(logId, failed.length === 0, {
                programs: count, missing: failed.length, bytes: bytes.length || 0
              }, failed.map(function (item) {
                return item.fileName + ': ' + (item.reason || item.error || 'failed');
              }));
              progress.set(0.99);
              resolve(true);
            } catch (error) {
              Api.logEnd(logId, false, { programs: count, missing: failed.length },
                [error.message || error]);
              progress.stop();
              toast('Could not build the SAS ZIP: ' + (error.message || error), 'err');
              resolve(false);
            }
          });
        });
      }).then(function (downloaded) {
        if (!downloaded) return;
        return progress.finish().then(function (completed) {
          if (!completed) return;
          if (failed.length) {
            toast('Downloaded ' + count + ' of ' + requestedFiles.length +
              ' programs. ' + failed.length + ' could not be generated: ' +
              failed.map(function (item) { return item.fileName; }).join(', ') +
              sasLogSuffix(), 'warn');
          } else {
            toast('Downloaded ' + count + ' selected SAS ' +
              (count === 1 ? 'program' : 'programs') + ' as a ZIP');
          }
        });
      });
    }).catch(function (error) {
      Api.logEnd(logId, false, { programs: count, missing: failed.length },
        [error.message || error]);
      progress.stop();
      toast('Unable to create SAS Programs ZIP. ' + (error.message || error), 'err');
    });
  }

  function downloadSasProgramsLegacy(files, logId, supportPrograms, progress) {
    var completed = 0;
    return Promise.all(files.map(function (name) {
      return Api.sas(name).then(function (payload) {
        if (!payload || !payload.content || payload.generated === false) {
          return { name: name, missing: true,
            reason: payload && payload.reason || 'missing_file' };
        }
        return { name: name, content: payload.content };
      }).catch(function (error) {
        return { name: name, missing: true, reason: error.reason || 'request_failed',
          error: error.message || String(error) };
      }).then(function (entry) {
        completed++;
        progress.set(0.9 * completed / files.length);
        return entry;
      });
    })).then(function (results) {
      var missing = results.filter(function (entry) { return !entry || entry.missing; });
      if (missing.length) {
        var names = missing.map(function (entry) { return entry && entry.name || '(unknown)'; });
        var first = missing[0] || {};
        Api.logEnd(logId, false, { programs: files.length, missing: missing.length }, names);
        progress.stop();
        toast('Unable to create SAS Programs ZIP. ' + sasFailureMessage({
          fileName: first.name, reason: first.reason,
          error: first.error || names.join(', ')
        }), 'err');
        return;
      }
      return finishSasZipFromBundle({ files: results.map(function (entry) {
        return { fileName: entry.name, content: entry.content };
      }), failed: [] }, files, logId, supportPrograms, progress);
    }).catch(function (error) {
      Api.logEnd(logId, false, { programs: files.length }, [error.message || error]);
      progress.stop();
      toast('Could not build the SAS ZIP: ' + (error.message || error), 'err');
    });
  }

  function scanZipDependencies(content, dependencies) {
    var source = String(content || '').toLowerCase();
    if (source.indexOf('rk_ds_post.sas') !== -1) {
      dependencies['rk_ds_post.sas'] = true;
    }
    if (source.indexOf('rk_ds_post_lab.sas') !== -1) {
      dependencies['rk_ds_post_lab.sas'] = true;
    }
  }

  function loadSupportDependencies(zipInput, dependencies, supportPrograms) {
    var requiredSupport = supportPrograms.filter(function (name) {
      return dependencies[name] && !zipInput[name];
    });
    if (!requiredSupport.length) return Promise.resolve();
    return Promise.all(requiredSupport.map(function (name) {
      return Api.supportSas(name).then(function (payload) {
        if (!payload || !payload.content) {
          throw new Error('Required support program ' + name +
            ' was not found.');
        }
        return {
          name: name,
          content: payload.content,
          bytes: global.fflate.strToU8(payload.content)
        };
      }).catch(function () {
        throw new Error('Required support program ' + name +
          ' was not found.');
      });
    })).then(function (supportResults) {
      supportResults.forEach(function (entry) {
        if (!zipInput[entry.name]) zipInput[entry.name] = entry.bytes;
        scanZipDependencies(entry.content, dependencies);
      });
      return loadSupportDependencies(zipInput, dependencies, supportPrograms);
    });
  }

  function downloadToc(all) {
    var selected = reports().filter(function (report) {
      return isReportChecked(report);
    });
    if (!all && !selected.length) {
      toast('Select at least one TLF before downloading the TOC.', 'err');
      return;
    }

    var payload = all ? exportPayload() : tocExportPayload();
    if (!(payload.reports || []).length) {
      toast('No selected TLFs are available to include in the TOC.', 'err');
      return;
    }

    toast('Preparing TOC…', 'loading');
    Api.downloadToc({ metadata: payload })
      .then(function (result) {
        if (!result || !result.content) {
          throw new Error('The TOC workbook was not returned.');
        }
        var fileName = result.fileName || 'TLF_TOC.xlsx';
        var bytes = base64ToBytes(result.content);
        download(fileName, bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
        toast('Downloaded ' + fileName + ' with ' +
          (result.count || 0) + ' TLFs');
      })
      .catch(function (error) {
        toast('Could not create the TOC: ' + (error.message || error), 'err');
      });
  }

  function refreshToc(file) {
    var reader = new FileReader();
    reader.onerror = function () { toast('Could not read the TOC file.', 'err'); };
    reader.onload = function () {
      var bytes = new Uint8Array(reader.result), binary = '';
      for (var i = 0; i < bytes.length; i += 0x8000) {
        binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      }
      toast('Refreshing TOC…', 'loading');
      Api.refreshToc(file.name, btoa(binary)).then(function (result) {
        download(result.fileName, base64ToBytes(result.content),
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
        toast('Refreshed ' + result.changedRows + ' row(s) in ' + result.fileName +
          (result.problems.length ? '; ' + result.problems.length + ' problem(s) remain' : '') +
          (result.missing.length ? '; ' + result.missing.length + ' TLF(s) not in this TOC' : ''),
          result.problems.length ? 'err' : 'ok');
      }).catch(function (error) {
        toast('Could not refresh the TOC: ' + (error.message || error), 'err');
      });
    };
    reader.readAsArrayBuffer(file);
  }

  function downloadTlfShells() {
    var payload = shellsExportPayload();
    if (!(payload.reports || []).length) {
      toast('No selected TLFs have Preview content to download.', 'err');
      return;
    }
    if (!requireProtocol('generating TLF shells')) return;

    toast('Preparing TLF shells…', 'loading');
    Api.downloadTlfShells({
      metadata: payload,
      protocolNumber: protocolNumber()
    })
      .then(function (result) {
        if (!result || !result.content) {
          throw new Error('The TLF shell document was not returned.');
        }
        var bytes = base64ToBytes(result.content);
        download('tlf_shells_' + exportDateTime() + '.docx', bytes,
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
        toast('Downloaded TLF shells for ' + (result.count || 0) + ' TLFs');
      })
      .catch(function (error) {
        toast('Could not create the TLF shells: ' +
          (error.message || error), 'err');
      });
  }

  function qcStatusLabel(status) {
    return {
      match: 'Match',
      differences: 'Differences found',
      missing_template: 'Missing template',
      cannot_qc: 'Cannot QC',
      error: 'Error'
    }[status] || 'Error';
  }

  function renderQcFindings(result) {
    if (!result) return;
    switchTab('sas');
    dom.sasPath.textContent = 'QC Against Template / ' +
      (result.program || '(unknown program)');
    dom.sasStatus.className = result.status === 'match'
      ? 'strip-status'
      : (result.status === 'differences' ? 'strip-status warn' : 'strip-status err');
    dom.sasStatus.textContent = 'QC Against Template: ' +
      qcStatusLabel(result.status);

    var lines = [
      'QC Against Template: ' + (result.program || '(unknown program)'),
      '',
      'Status: ' + qcStatusLabel(result.status),
      '',
      'Summary:'
    ];
    (result.summary || []).forEach(function (item) {
      lines.push('- ' + item);
    });
    if (result.details) {
      lines.push('', 'Details:', result.details);
    }
    dom.sasCode.textContent = lines.join('\n');
  }

  function qcCurrentAgainstTemplate() {
    var report = currentReport();
    if (!report) {
      toast('Select a TLF before running QC Against Template.', 'err');
      return;
    }
    if (!Api.connected) {
      toast('QC Against Template needs the server. Run: python tlf_studio.py',
        'err');
      return;
    }
    toast('Running QC Against Template…', 'loading');
    Api.qcTemplate({
      mode: 'report',
      report: clone(report)
    }).then(function (payload) {
      renderQcFindings(payload.result);
      toast('QC Against Template finished');
    }).catch(function (error) {
      toast('Could not run QC Against Template: ' +
        (error.message || error), 'err');
    });
  }

  function downloadQcAgainstTemplate() {
    var payload = selectedReportsPayload();
    if (!(payload.reports || []).length) {
      toast('Select at least one TLF before running QC Against Template.', 'err');
      return;
    }
    if (!Api.connected) {
      toast('QC Against Template needs the server. Run: python tlf_studio.py',
        'err');
      return;
    }
    toast('Running QC Against Template…', 'loading');
    Api.qcTemplate({
      mode: 'batch',
      metadata: payload
    }).then(function (result) {
      if (!result || !result.content) {
        throw new Error('The QC report was not returned.');
      }
      download(result.fileName || ('qc_against_template_' +
        timestampForFilename() + '.txt'), result.content, 'text/plain');
      toast('Downloaded QC Against Template report for ' +
        (result.count || 0) + ' selected TLFs');
    }).catch(function (error) {
      toast('Could not run QC Against Template: ' +
        (error.message || error), 'err');
    });
  }

  function importFile(file) {
    if (/\.xlsx$/i.test(file.name)) {
      importWorkbook(file);
      return;
    }
    if (/\.xls$/i.test(file.name)) {
      toast('That is the older .xls format, which TLF Studio cannot read. ' +
        'Save it as .xlsx in Excel and try again.', 'err');
      return;
    }
    importJson(file);
  }

  // A TLF Studio .json file goes through the same review as a workbook:
  // nothing changes until the person confirms, and nothing is saved for them.
  function importJson(file) {
    var reader = new FileReader();
    reader.onerror = function () {
      toast('TLF Studio could not read that file', 'err');
    };
    reader.onload = function () {
      var parsed;
      try {
        parsed = JSON.parse(String(reader.result));
      } catch (error) {
        toast('TLF Studio could not read that file', 'err');
        return;
      }
      if (!parsed || !Array.isArray(parsed.reports)) {
        toast('That is not a TLF Studio file — no "reports" list in it', 'err');
        return;
      }
      if (parsed.reports.some(function (report) {
        return !report || typeof report !== 'object' || Array.isArray(report) ||
          (Object.prototype.hasOwnProperty.call(report, 'rows') &&
            (!Array.isArray(report.rows) || report.rows.some(function (row) {
              return !row || typeof row !== 'object' || Array.isArray(row);
            })));
      })) {
        toast('The JSON file contains invalid report or row definitions.', 'err');
        return;
      }
      if (!global.TLFWorkbook || !global.TLFImportReview) {
        toast('The import review did not load, so files cannot be imported.', 'err');
        return;
      }
      var counts = { reports: parsed.reports.length, rows: 0, titles: 0, footnotes: 0 };
      parsed.reports.forEach(function (report) {
        counts.rows += (report.rows || []).length;
        counts.titles += (report.titles || []).length;
        counts.footnotes += (report.footnotes || []).length;
      });
      var errors = [];
      var programs = parsed.reports.map(function (report) { return report.tab_program_name; });
      parsed.reports.forEach(function (report) {
        V.validateReport(report, null, [], programs).forEach(function (finding) {
          if (finding.rule === 'tab_program_name_unique') {
            errors.push((report.tab_number || report.tab_program_name || '?') + ': ' +
              finding.message);
          }
        });
      });
      var result = {
        ok: !errors.length,
        counts: counts,
        info: {},
        findings: {
          errors: function () { return errors; },
          warnings: function () { return []; }
        }
      };
      TLFImportReview.open({
        fileName: file.name,
        title: 'Import TLF Studio file',
        noun: 'file',
        currentCount: reports().length,
        result: result,
        summary: TLFWorkbook.diff(state.metadata, parsed, V.normalizeReport),
        describe: function (finding) { return String(finding); },
        labelFor: fieldLabel
      }).then(function (confirmed) {
        if (!confirmed) {
          toast('Import cancelled — nothing changed');
          return;
        }
        applyImported(parsed, 'Imported from ' + file.name, { save: false });
        toast('Loaded ' + parsed.reports.length + ' reports from ' + file.name +
          (Api.connected ? ' — Save to keep them' : ''));
      });
    };
    reader.readAsText(file);
  }

  /**
   * The Excel round trip's return leg: read, validate, show what would change,
   * and only then touch the study. Nothing below the review dialog mutates
   * state, so cancelling really is a no-op.
   */
  function mergeSelectedImport(current, incoming) {
    var num = function (r) { return V.normalizeTlfNumber(r.tab_number || '').toLowerCase(); };
    var pgm = function (r) { return V.programNameKey(r.tab_program_name || ''); };
    var byNum = Object.create(null), byPgm = Object.create(null), used = Object.create(null);
    (incoming.reports || []).forEach(function (report, index) {
      byNum[num(report)] = index;
      if (pgm(report)) byPgm[pgm(report)] = index;
    });
    var merged = clone(incoming);
    merged.reports = (current.reports || []).map(function (report) {
      var index = byNum[num(report)];
      if (index === undefined && pgm(report)) index = byPgm[pgm(report)];
      if (index === undefined || used[index]) return report;
      used[index] = true;
      return incoming.reports[index];
    });
    (incoming.reports || []).forEach(function (report, index) {
      if (!used[index]) merged.reports.push(report);
    });
    return merged;
  }

  function importWorkbook(file) {
    if (!global.TLFWorkbook || !global.TLFImportReview) {
      toast('The Excel module did not load, so workbooks cannot be imported.',
        'err');
      return;
    }

    var reader = new FileReader();
    reader.onerror = function () {
      toast('TLF Studio could not read that file', 'err');
    };
    reader.onload = function () {
      var result;
      try {
        result = TLFWorkbook.read(reader.result, state.schema, state.metadata);
      } catch (error) {
        toast(error.message || String(error), 'err');
        return;
      }

      var selectedImport = result.info && String(result.info['export scope'] || '').trim().toLowerCase() === 'selected';
      if (result.document && selectedImport) {
        result.document = mergeSelectedImport(state.metadata, result.document);
      }
      if (result.document) {
        var importedReports = result.document.reports || [];
        var importedPrograms = importedReports.map(function (report) { return report.tab_program_name; });
        importedReports.forEach(function (report) {
          V.validateReport(report, null, [], importedPrograms).forEach(function (finding) {
            if (finding.rule === 'tab_program_name_unique') {
              result.findings.error({sheet: 'TLFs'}, 'Tab_Program_Name', report.tab_program_name, finding.message);
            }
          });
        });
        result.ok = result.findings.errors().length === 0;
      }
      var summary = result.document
        ? TLFWorkbook.diff(state.metadata, result.document, V.normalizeReport)
        : null;

      TLFImportReview.open({
        fileName: file.name,
        mergeCount: selectedImport ? result.counts.reports : null,
        currentCount: reports().length,
        result: result,
        summary: summary,
        describe: TLFWorkbook.describe,
        labelFor: fieldLabel
      }).then(function (confirmed) {
        if (!confirmed) {
          toast('Import cancelled — nothing changed');
          return;
        }
        applyImported(result.document,
          'Imported from Excel — ' + file.name + ' — ' + TLFWorkbook.stamp());
        var counts = result.counts;
        toast('Imported ' + counts.reports + ' TLFs and ' + counts.rows +
          ' rows from ' + file.name);
      });
    };
    reader.readAsArrayBuffer(file);
  }

  /**
   * Put an imported document in place and record a version for it.
   *
   * A full import replaces the study; a selected import merges before review.
   * Either is exactly the kind of change
   * that wants to be undoable, so it goes straight into version history with a
   * description saying where it came from. Restoring the version before it
   * puts the old metadata back. Standalone mode has no history to write to, so
   * there it lands as an unsaved edit and says so.
   */
  function applyImported(document, description, options) {
    state.metadata = document;
    normalizeProgramNamesInMetadata(state.metadata);
    normalizeTlfNumbersInMetadata(state.metadata);
    state.legacyMigrated = normalizeLegacyReportFields(state.metadata);
    state.selected = (document.reports || []).length ? 0 : -1;
    state.sasCache = {};
    markDirty();
    renderAll();

    if (Api.connected && !(options && options.save === false)) {
      dom.saveDescription.value = description;
      performSave(false);
    }
  }

  function fieldLabel(key) {
    var found = key;
    ((state.schema && state.schema.tab_fields) || []).forEach(function (field) {
      if (field.key === key && field.label) found = field.label;
    });
    return found;
  }

  function logoutMenuItem() {
    return dom.fileMenu && dom.fileMenu.querySelector('[data-action="logout"]');
  }

  function setLogoutDisabled(disabled) {
    var button = logoutMenuItem();
    if (button) button.disabled = !!disabled;
  }

  function saveBeforeLogout() {
    dom.saveDescription.value = describeChanges().summary || 'Saved before quitting';
    return performSave(false);
  }

  function currentSelectionPayload() {
    var report = currentReport() || {};
    return {
      selected_tlf: {
        tlf_number: V.normalizeTlfNumber(report.tab_number),
        program_name: normalizeProgramName(report.tab_program_name)
      },
      selected_tab: validTab(state.tab) ? state.tab : 'report'
    };
  }

  function rememberCurrentSelectionBeforeShutdown() {
    if (!Api.setCurrentSelection) return Promise.resolve();
    return Api.setCurrentSelection(currentSelectionPayload())
      .then(function (payload) {
        if (payload && payload.saved === false) {
          toast('Your current TLF location was not saved because no User Profile is configured.');
          return new Promise(function (resolve) {
            window.setTimeout(resolve, 900);
          });
        }
        if (payload && payload.currentSelection) {
          state.currentSelection = payload.currentSelection;
        }
      })
      .catch(function (error) {
        toast('Could not remember your current TLF location: ' +
          (error.message || error), 'err');
        return new Promise(function (resolve) {
          window.setTimeout(resolve, 900);
        });
      });
  }

  function showLoggedOutMessage() {
    document.body.innerHTML =
      '<main class="logout-screen">' +
      '<h1>TLF Studio has logged out.</h1>' +
      '<p>The server has stopped. You can now close this browser tab.</p>' +
      '</main>';
  }

  function closeBrowserAfterLogout() {
    window.close();
    window.setTimeout(function () {
      if (!document.hidden) showLoggedOutMessage();
    }, 500);
  }

  function shutdownAndClose() {
    toast('Closing TLF Studio…', 'loading');
    return Api.shutdown()
      .then(function () {
        closeBrowserAfterLogout();
      })
      .catch(function (error) {
        state.loggingOut = false;
        setLogoutDisabled(false);
        toast('Could not close TLF Studio: ' + (error.message || error), 'err');
      });
  }

  // ⋯ ▸ Theme: tick the chosen System / Light / Dark item.
  function renderThemeChoice() {
    var mode = window.TLFTheme ? window.TLFTheme.get() : 'system';
    Array.prototype.forEach.call(
      dom.fileMenu.querySelectorAll('[data-theme-choice]'), function (item) {
        item.setAttribute('aria-checked',
          item.getAttribute('data-theme-choice') === mode ? 'true' : 'false');
      });
  }

  // ⋯ ▸ Quit TLF Studio: remember the place, stop the local server, close.
  function logout() {
    if (state.loggingOut) return;
    if (!Api.connected || !Api.shutdown) {
      toast('Quit needs the TLF Studio server.', 'err');
      return;
    }

    var proceed = state.dirty
      ? confirmDialog('Unsaved changes',
          'You have unsaved changes. Save them before quitting TLF Studio?',
          'Save and quit',
          [{ value: 'discard', label: 'Quit without saving' }])
      : Promise.resolve('ok');

    proceed.then(function (choice) {
      if (choice !== 'ok' && choice !== 'discard') return;
      state.loggingOut = true;
      setLogoutDisabled(true);

      if (!state.dirty || choice === 'discard') {
        rememberCurrentSelectionBeforeShutdown().then(shutdownAndClose);
        return;
      }

      toast('Saving and quitting…', 'loading');
      saveBeforeLogout().then(function (saved) {
        if (!saved) {
          state.loggingOut = false;
          setLogoutDisabled(false);
          return;
        }
        rememberCurrentSelectionBeforeShutdown().then(shutdownAndClose);
      });
    });
  }

  // -- versions -------------------------------------------------------------

  function refreshHistoryView() {
    if (!history) return;
    history.setData(state.history, versionsOn(),
      Api.connected ? (state.git && state.git.error)
                    : 'Version history needs the TLF Studio server.');
    renderMiniVersions();
  }

  function reloadHistory() {
    Api.history(100).then(function (payload) {
      state.history = payload.commits || [];
      refreshHistoryView();
      renderSaveState();
    }).catch(function (error) {
      toast('Could not load history: ' + (error.message || error), 'err');
    });
  }

  function restoreVersion(commit) {
    var message = 'The TLF Studio file goes back to how it was in ' +
      commit.versionId + ', saved ' +
      global.TLFHistory.relativeTime(commit.date) + '. This adds a new ' +
      'version rather than deleting anything — everything after ' +
      commit.versionId + ' stays in the history.';
    if (state.dirty) {
      message += ' Your unsaved changes will be snapshotted as a version first.';
    }

    confirmDialog('Restore ' + commit.versionId + '?', message, 'Restore')
      .then(function (ok) {
        if (!ok) return;
        Api.restore(commit.sha,
                    'Restored ' + commit.versionId + ' — ' + commit.message)
          .then(function (payload) {
            state.metadata = payload.metadata;
            state.history = payload.history || [];
            state.savedSnapshot = serialize();
            state.dirty = false;
            // A restored version may predate the lower-case migration.
            var changed = normalizeProgramNamesInMetadata(state.metadata) +
              normalizeTlfNumbersInMetadata(state.metadata);
            state.legacyMigrated = normalizeLegacyReportFields(state.metadata);
            if (changed || state.legacyMigrated) markDirty();
            state.baseSha = payload.sha || '';
            state.sasCache = {};
            if (state.selected >= reports().length) {
              state.selected = reports().length ? 0 : -1;
            }
            renderAll();
            refreshHistoryView();
            toast('Restored ' + commit.versionId +
              ' as ' + ((state.history[0] && state.history[0].versionId) || 'a new version') +
              (state.legacyMigrated ? ' · ' + legacyMigrationMessage(state.legacyMigrated) +
                ' — Save to write that to the file' : ''));
          })
          .catch(function (error) {
            toast('Could not restore: ' + (error.message || error), 'err');
          });
      });
  }

  // -- generation -----------------------------------------------------------

  function protocolNumber() {
    return V.text(state.protocol).trim();
  }

  function requireProtocol(action) {
    if (protocolNumber()) return true;
    toast('Protocol Number is required before ' + action + '.', 'err');
    return false;
  }

  function generate(selectorOnly) {
    if (!requireProtocol('generating SAS programs')) return;
    var report = currentReport();
    var selector = selectorOnly && report
      ? (report.tab_program_name || report.tab_number) : '';

    if (!Api.connected) {
      var commandPrefix = (state.server && state.server.frozen)
        ? 'TLFStudio.exe'
        : 'python tlf_studio.py';
      var command = commandPrefix + ' generate ' +
        (selector ? '--report "' + selector + '"' : '--all');
      copyText(command).then(function (ok) {
        switchTab('sas');
        toast(ok ? 'Server not running — command copied, run it then press Reload'
                 : 'Run: ' + command, 'err');
      });
      return;
    }

    if (state.dirty) {
      toast('Generating from the file on disk — Save first to include your ' +
        'unsaved edits', 'err');
    }

    var progress = progressToast('Generating…');
    Api.generate(selector, protocolNumber(), function (done, total) {
      progress.set(total ? done / total : 0);
    }).then(function (payload) {
      return progress.finish().then(function (completed) {
        return completed ? payload : null;
      });
    }).then(function (payload) {
      if (!payload) return;
      state.sasCache = {};
      var failed = (payload.files || []).filter(function (f) {
        return !f.generated && !f.skipped;
      });
      switchTab('sas');
      renderSas(true);
      if (failed.length) {
        toast(failed.length + ' of ' + payload.files.length +
          ' could not be generated — see their validation errors', 'err');
      } else {
        toast('Generated ' + payload.files.length +
          (payload.files.length === 1 ? ' program' : ' programs'));
      }
    }).catch(function (error) {
      progress.stop();
      toast('Could not generate: ' + (error.message || error), 'err');
    });
  }

  // -- report-level actions -------------------------------------------------

  function selectNewReport(report, index) {
    dom.reportFilter.value = '';
    if (!reportInFolderFilter(sasFileName(report), state.folderFilter)) {
      state.folderFilter = null;
    }
    if (isCategoryView() && reportCategory(report) !== state.groupBy) {
      dom.groupBy.value = state.groupBy = 'shell';
    }
    var key = groupKeyFor(report, reportStatus(report));
    if (key) state.railCollapsed[key] = false;
    selectReport(index);
    scheduleSelectedReportScroll();
  }

  function addReport() {
    var report = { rows: [] };
    state.schema.tab_fields.forEach(function (field) {
      if (V.PIPE_FIELDS.indexOf(field.key) !== -1) report[field.key] = [];
      else if (field.type === 'int') report[field.key] = null;
      else report[field.key] = '';
    });
    report.tab_number = V.normalizeTlfNumber(
      'Table 0.0.0.' + (reports().length + 1));
    report.tab_total_trt = 'Y';
    state.metadata.reports.push(report);
    markDirty();
    selectNewReport(report, state.metadata.reports.length - 1);
    switchTab('report');
  }

  // t_ae_soc_001.sas -> t_ae_soc_001_copy.sas, then _copy2, _copy3 … so the
  // copy is a valid, unique SAS file name.
  function copyProgramName(name) {
    var base = String(name || 'program').trim().replace(/\.sas$/i, '')
      .replace(/[^A-Za-z0-9_]/g, '_');
    if (!/^[A-Za-z_]/.test(base)) base = '_' + base;
    base = base.replace(/_copy\d*$/i, '');  // a copy of a copy is _copy2, not _copy_copy
    var taken = Object.create(null);
    reports().forEach(function (report) {
      taken[String(report.tab_program_name || '').trim().toLowerCase()] = true;
    });
    var candidate = base + '_copy.sas';
    for (var n = 2; taken[candidate.toLowerCase()]; n++) {
      candidate = base + '_copy' + n + '.sas';
    }
    return candidate;
  }

  function duplicateReport() {
    var report = currentReport();
    if (!report) return;
    var copy = clone(report);
    copy.tab_number = (copy.tab_number || 'Table') + ' (copy)';
    copy.tab_program_name = copyProgramName(copy.tab_program_name);
    state.metadata.reports.splice(state.selected + 1, 0, copy);
    markDirty();
    selectNewReport(copy, state.selected + 1);
  }

  function deleteReport() {
    var report = currentReport();
    if (!report) return;
    var name = report.tab_number || 'this report';
    confirmDialog('Delete ' + name + '?',
      'Removes the report and its ' + (report.rows || []).length +
      ' rows from the editor. Nothing changes on disk until you Save, and the ' +
      'last saved version keeps it.', 'Delete')
      .then(function (ok) {
        if (!ok) return;
        state.metadata.reports.splice(state.selected, 1);
        markDirty();
        state.selected = state.metadata.reports.length
          ? Math.min(state.selected, state.metadata.reports.length - 1) : -1;
        renderAll();
      });
  }

  // -- dialogs --------------------------------------------------------------

  // Ask a question in the shared confirm dialog.
  //
  // confirmDialog(title, body, okLabel) resolves true (OK) or false (Cancel).
  // confirmDialog(title, body, okLabel, extras) also shows extra buttons,
  // each {value, label}, placed between Cancel and OK. It then resolves the
  // chosen value: 'ok', one of the extras' values, or '' for Cancel or Esc.
  function confirmDialog(title, body, okLabel, extras) {
    var withChoices = Array.isArray(extras);
    return new Promise(function (resolve) {
      dom.confirmTitle.textContent = title;
      dom.confirmBody.textContent = body;
      dom.confirmOk.textContent = okLabel || 'Continue';
      var actions = dom.confirmOk.parentNode;
      Array.prototype.forEach.call(actions.querySelectorAll('.confirm-extra'),
        function (button) { button.remove(); });
      (extras || []).forEach(function (extra) {
        var button = el('button', 'btn btn-sm confirm-extra', extra.label);
        button.type = 'button';
        button.setAttribute('data-value', extra.value);
        button.addEventListener('click', function () {
          dom.confirmDialog.close(extra.value);
        });
        actions.insertBefore(button, dom.confirmOk);
      });
      var settled = false;
      var onClose = function () {
        if (settled) return;
        settled = true;
        dom.confirmDialog.removeEventListener('close', onClose);
        var value = dom.confirmDialog.returnValue || '';
        resolve(withChoices ? value : value === 'ok');
      };
      dom.confirmDialog.addEventListener('close', onClose);
      dom.confirmDialog.returnValue = '';
      dom.confirmForm.onsubmit = function () {
        dom.confirmDialog.returnValue = 'ok';
      };
      dom.confirmDialog.showModal();
    });
  }

  function getUserInitials(name) {
    var parts = String(name || '')
      .trim()
      .split(/\s+/)
      .filter(Boolean);
    if (!parts.length) return 'U';
    if (parts.length === 1) {
      return parts[0].charAt(0).toUpperCase();
    }
    return (parts[0].charAt(0) +
      parts[parts.length - 1].charAt(0)).toUpperCase();
  }

  function serverErrorMessage(message) {
    return 'The TLF Studio server reported an error: ' + message + ' See the server log.';
  }

  function showGenerationProfile() {
    if (!Api.connected) {
      toast(Api.serverError ? serverErrorMessage(Api.serverError) :
        'Settings are available while the TLF Studio server is running.', 'err');
      return;
    }
    if (dom.genSettingsDialog.open) return;
    return Promise.all([Api.generationProfile(), Api.runSettings()]).then(function (payloads) {
      var payload = payloads[0];
      var defaults = payload.defaults || {};
      var gen = { runOriginal: Object.assign({}, payloads[1].settings),
        runWorking: Object.assign({}, payloads[1].settings) };
      state.runSettings = gen.runOriginal;
      var settings = global.TLFGenerationSettings;
      var original = settings.set(payload.profile, 'name', payload.profile.name);
      var working = settings.set(original, 'name', original.name);
      var tabs = settings.tabsFor(working), buttons = [], controls = [];
      tabs.splice(6, 0, { id: 'run', label: 'Run SAS', keys: [] });
      var errors = {}, rawValues = {}, busy = false, saveError = '', activeTab = 0, sequence = 0;
      var relabel = settings.get(working, 'summary.relabel') || {};
      var relabelRows = Object.keys(relabel).map(function (key) { return { match: key, label: relabel[key] }; });
      function friendly(key) {
        if (key === 'ods_style') return 'ODS style';
        if (key === 'tocver') return 'TOC version';
        return key.replace(/_/g, ' ').replace(/\b\w/g, function (letter) { return letter.toUpperCase(); });
      }
      function genChanged() {
        return JSON.stringify(working) !== JSON.stringify(original) ||
          JSON.stringify(gen.runWorking) !== JSON.stringify(gen.runOriginal);
      }
      function refresh() {
        var messages = Object.keys(errors).map(function (key) { return errors[key]; });
        if (saveError) messages.push(saveError);
        dom.genSettingsStatus.textContent = messages.join(' ') || (busy ? 'Saving settings…' : '');
        dom.genSettingsStatus.classList.toggle('is-error', messages.length > 0);
        dom.btnGenSettingsSave.disabled = busy || Object.keys(errors).length > 0 || !genChanged();
        controls.forEach(function (control) { control.disabled = busy; });
        buttons.forEach(function (button) { button.disabled = busy; });
      }
      function labelInput(parent, text, path, value, type) {
        var field = el('div', 'field');
        var input = el('input');
        input.id = 'genSetting' + (++sequence);
        input.type = type;
        if (type === 'checkbox') input.checked = !!value;
        else input.value = value === null || value === undefined ? '' : String(value);
        if (type === 'number') input.step = 'any';
        var label = el('label', null, text);
        label.setAttribute('for', input.id);
        field.setAttribute('data-path', path);
        label.title = path;
        field.appendChild(label);
        field.appendChild(input);
        if (path !== 'summary.relabel') addFieldHelp(field, input, path);
        parent.appendChild(field);
        controls.push(input);
        return input;
      }
      function defaultText(path) {
        if (path.indexOf('run.') === 0) return '';
        var value = settings.get(defaults, path);
        if (value === undefined || value === null || typeof value === 'object') return '';
        if (typeof value === 'boolean') return value ? 'on' : 'off';
        return String(value) === '' ? '(empty)' : String(value);
      }
      // Help under a control: what it does, its default, and its key.
      function addFieldHelp(field, control, path) {
        var info = settings.fieldFor(path);
        var help = el('p', 'field-help');
        help.id = 'genHelp' + (++sequence);
        if (info && info.help) help.appendChild(document.createTextNode(info.help + ' '));
        var fallback = defaultText(path);
        if (fallback) {
          help.appendChild(document.createTextNode('Default: '));
          help.appendChild(el('code', 'field-default', fallback));
          help.appendChild(document.createTextNode(' '));
        }
        help.appendChild(el('code', 'field-key', path));
        field.appendChild(help);
        control.setAttribute('aria-describedby', help.id);
        return help;
      }
      function labelFor(path, key) {
        var info = settings.fieldFor(path);
        return info ? info.label : friendly(key);
      }
      function renderRunSettings(parent) {
        function textField(label, key, placeholder) {
          var input = labelInput(parent, label, 'run.' + key, gen.runWorking[key], 'text');
          if (placeholder) input.placeholder = placeholder;
          input.addEventListener('input', function () {
            if (busy) return;
            gen.runWorking[key] = input.value;
            saveError = '';
            refresh();
          });
        }
        textField(labelFor('run.sasPath'), 'sasPath');
        textField(labelFor('run.sasOptions'), 'sasOptions', '-memsize 4G');
        var field = el('div', 'field gen-run-mode');
        var label = el('label', null, labelFor('run.mode'));
        label.id = 'genRunModeLabel';
        label.setAttribute('for', 'genRunSequential');
        field.setAttribute('data-path', 'run.mode');
        label.title = 'run.mode';
        field.appendChild(label);
        var mode = el('div', 'seg');
        mode.setAttribute('role', 'radiogroup');
        mode.setAttribute('aria-labelledby', label.id);
        var modes = [], values = ['sequential', 'simultaneous'];
        field.appendChild(mode);
        addFieldHelp(field, mode, 'run.mode');
        parent.appendChild(field);
        var jobs = el('div', 'field gen-run-jobs');
        var select = el('select');
        select.id = 'genRunMaxJobs';
        var jobsLabel = el('label', null, labelFor('run.maxJobs'));
        jobsLabel.setAttribute('for', select.id);
        jobs.setAttribute('data-path', 'run.maxJobs');
        jobsLabel.title = 'run.maxJobs';
        jobs.appendChild(jobsLabel);
        if (gen.runWorking.maxJobs < 2 || gen.runWorking.maxJobs > 8) {
          var saved = el('option', null, gen.runWorking.maxJobs + ' (saved)');
          saved.value = String(gen.runWorking.maxJobs);
          saved.disabled = true;
          select.appendChild(saved);
        }
        for (var i = 2; i <= 8; i++) {
          var option = el('option', null, String(i));
          option.value = String(i);
          select.appendChild(option);
        }
        select.value = String(gen.runWorking.maxJobs);
        controls.push(select);
        jobs.appendChild(select);
        addFieldHelp(jobs, select, 'run.maxJobs');
        parent.appendChild(jobs);
        function renderMode() {
          modes.forEach(function (button, index) {
            var on = gen.runWorking.mode === values[index];
            button.classList.toggle('is-on', on);
            button.setAttribute('aria-checked', String(on));
            button.tabIndex = on ? 0 : -1;
          });
          jobs.hidden = gen.runWorking.mode !== 'simultaneous';
        }
        values.forEach(function (value, index) {
          var button = el('button', 'seg-btn', index === 0 ? 'Sequentially' : 'Simultaneously');
          button.id = index === 0 ? 'genRunSequential' : 'genRunSimultaneous';
          button.type = 'button';
          button.setAttribute('role', 'radio');
          function choose() {
            if (busy) return;
            gen.runWorking.mode = value;
            saveError = '';
            renderMode();
            refresh();
          }
          button.addEventListener('click', choose);
          button.addEventListener('keydown', function (event) {
            if (busy || ['ArrowLeft', 'ArrowRight'].indexOf(event.key) < 0) return;
            event.preventDefault();
            modes[1 - index].click();
            modes[1 - index].focus();
          });
          controls.push(button);
          modes.push(button);
          mode.appendChild(button);
        });
        select.addEventListener('change', function () {
          if (busy) return;
          gen.runWorking.maxJobs = Number(select.value);
          saveError = '';
          refresh();
        });
        renderMode();
        var sound = labelInput(parent, labelFor('run.completionSound'),
          'run.completionSound', gen.runWorking.completionSound !== false, 'checkbox');
        controls.push(sound);
        sound.addEventListener('change', function () {
          if (busy) return;
          gen.runWorking.completionSound = sound.checked;
          saveError = '';
          refresh();
        });
      }
      function renderRelabel(parent) {
        var block = el('div', 'gen-settings-relabel');
        block.appendChild(el('h3', 'gen-settings-section', labelFor('summary.relabel')));
        addFieldHelp(block, block, 'summary.relabel');
        block.removeAttribute('aria-describedby');
        var rows = el('div');
        block.appendChild(rows);
        function update() {
          var map = Object.create(null), problem = '';
          relabelRows.forEach(function (row) {
            if (!row.match.trim()) problem = 'summary.relabel: every Match needs a value.';
            else if (Object.prototype.hasOwnProperty.call(map, row.match)) problem = 'summary.relabel: Match values must be unique.';
            map[row.match] = row.label;
          });
          if (problem) errors['summary.relabel'] = problem;
          else {
            delete errors['summary.relabel'];
            working = settings.set(working, 'summary.relabel', map);
          }
          saveError = '';
          refresh();
        }
        function drawRows() {
          rows.textContent = '';
          relabelRows.forEach(function (row, index) {
            var line = el('div', 'gen-relabel-row');
            var match = labelInput(line, 'Match', 'summary.relabel', row.match, 'text');
            var label = labelInput(line, 'Label', 'summary.relabel', row.label, 'text');
            match.addEventListener('input', function () { if (!busy) { row.match = match.value; update(); } });
            label.addEventListener('input', function () { if (!busy) { row.label = label.value; update(); } });
            var remove = el('button', 'btn btn-xs', 'Remove');
            remove.type = 'button';
            remove.setAttribute('aria-label', 'Remove relabel row ' + (index + 1));
            remove.addEventListener('click', function () {
              if (busy) return;
              relabelRows.splice(index, 1);
              drawRows();
              update();
            });
            controls.push(remove);
            line.appendChild(remove);
            rows.appendChild(line);
          });
        }
        drawRows();
        var add = el('button', 'btn btn-xs', 'Add row');
        add.type = 'button';
        add.addEventListener('click', function () {
          if (busy) return;
          relabelRows.push({ match: '', label: '' });
          drawRows();
          update();
        });
        controls.push(add);
        block.appendChild(add);
        parent.appendChild(block);
      }
      function renderValue(parent, path, value) {
        var key = path.join('.');
        if (key === 'summary.relabel') { renderRelabel(parent); return; }
        if (value && typeof value === 'object') {
          Object.keys(value).forEach(function (name) { renderValue(parent, path.concat(name), value[name]); });
          return;
        }
        var type = typeof value === 'boolean' ? 'checkbox' : typeof value === 'number' ? 'number' : 'text';
        var raw = Object.prototype.hasOwnProperty.call(rawValues, key) ? rawValues[key] : value;
        var input = labelInput(parent, labelFor(key, path[path.length - 1]), key, raw, type);
        input.setAttribute('aria-invalid', errors[key] ? 'true' : 'false');
        input.addEventListener(type === 'checkbox' ? 'change' : 'input', function () {
          if (busy) return;
          rawValues[key] = type === 'checkbox' ? input.checked : input.value;
          var parsed = settings.parseValue(value, rawValues[key]);
          if (parsed && parsed.error) errors[key] = key + ': ' + parsed.error;
          else {
            delete errors[key];
            working = settings.set(working, path, parsed);
          }
          input.setAttribute('aria-invalid', errors[key] ? 'true' : 'false');
          saveError = '';
          refresh();
        });
      }
      function selectTab(index, focus) {
        activeTab = index;
        buttons.forEach(function (button, i) {
          button.classList.toggle('is-on', i === index);
          button.setAttribute('aria-selected', i === index ? 'true' : 'false');
          button.tabIndex = i === index ? 0 : -1;
        });
        dom.genSettingsPanel.textContent = '';
        dom.genSettingsPanel.setAttribute('aria-labelledby', buttons[index].id);
        controls = [];
        if (tabs[index].id === 'run') renderRunSettings(dom.genSettingsPanel);
        tabs[index].keys.forEach(function (key) {
          if (!Object.prototype.hasOwnProperty.call(working, key)) return;
          if (working[key] && typeof working[key] === 'object') {
            dom.genSettingsPanel.appendChild(el('h3', 'gen-settings-section', friendly(key)));
          }
          renderValue(dom.genSettingsPanel, [key], working[key]);
        });
        refresh();
        if (focus) buttons[index].focus();
      }
      dom.genSettingsSource.textContent = payload.source === 'file'
        ? 'Saved file: ' + payload.path : 'Using built-in defaults';
      dom.genSettingsIgnored.hidden = !(payload.ignoredKeys && payload.ignoredKeys.length);
      dom.genSettingsIgnored.textContent = dom.genSettingsIgnored.hidden ? '' :
        'Ignored (no longer used): ' + payload.ignoredKeys.join(', ') +
        '. Percentage alignment is handled by M_AVAL_ALLDATA.';
      dom.genSettingsTabs.textContent = '';
      tabs.forEach(function (tab, index) {
        var button = el('button', 'seg-btn', tab.label);
        button.type = 'button';
        button.id = 'genSettingsTab' + index;
        button.setAttribute('role', 'tab');
        button.setAttribute('aria-controls', 'genSettingsPanel');
        button.addEventListener('click', function () { if (!busy) selectTab(index, false); });
        button.addEventListener('keydown', function (event) {
          if (busy || (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight')) return;
          event.preventDefault();
          selectTab((activeTab + (event.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length, true);
        });
        buttons.push(button);
        dom.genSettingsTabs.appendChild(button);
      });
      dom.genSettingsForm.onsubmit = function (event) { event.preventDefault(); };
      dom.btnGenSettingsClose.onclick = function () { dom.genSettingsDialog.close(); };
      dom.btnGenSettingsCancel.onclick = dom.btnGenSettingsClose.onclick;
      function saveGenSettings() {
        if (dom.btnGenSettingsSave.disabled || busy || Object.keys(errors).length) return;
        busy = true;
        saveError = '';
        refresh();
        var writes = [];
        if (JSON.stringify(working) !== JSON.stringify(original)) {
          writes.push(Api.saveGenerationProfile(working).then(function () {
            original = settings.set(working, 'name', working.name);
          }));
        }
        if (JSON.stringify(gen.runWorking) !== JSON.stringify(gen.runOriginal)) {
          writes.push(Api.saveRunSettings(gen.runWorking).then(function (response) {
            gen.runOriginal = Object.assign({}, response.settings || gen.runWorking);
            gen.runWorking = Object.assign({}, gen.runOriginal);
            state.runSettings = gen.runOriginal;
          }));
        }
        Promise.all(writes).then(function () {
          toast('Settings saved');
          dom.genSettingsDialog.close();
        }).catch(function (error) {
          saveError = error.message || String(error);
        }).finally(function () { busy = false; refresh(); });
      }
      dom.btnGenSettingsSave.onclick = saveGenSettings;
      selectTab(0, false);
      dom.genSettingsDialog.showModal();
    }).catch(function (error) {
      toast('Could not load settings: ' + (error.message || error), 'err');
    });
  }

  function renderUserProfileMenu() {
    var profile = state.userProfile || {};
    if (!dom.menuUserProfile) return;
    var configured = profile.configured && String(profile.name || '').trim();
    var name = configured ? String(profile.name).trim() : 'User Profile';
    if (dom.menuUserProfileLabel) {
      dom.menuUserProfileLabel.textContent = name;
    }
    if (dom.menuUserProfileAvatar) {
      dom.menuUserProfileAvatar.textContent = configured
        ? getUserInitials(name)
        : 'U';
    }
  }

  function openAuthorDialog() {
    var profile = state.userProfile || {};
    var author = profile.configured
      ? profile
      : ((state.git && state.git.author) || { name: '', email: '' });
    dom.authorName.value = author.name || '';
    dom.authorEmail.value = author.email || '';
    dom.authorForm.querySelector('[role="alert"]').textContent = '';
    dom.authorDialog.showModal();
  }

  // Version, release date and repository link, from js/tlf-version.js.
  function fillAboutVersion(body) {
    var badge = body.querySelector('.about-badge');
    var released = body.querySelector('.about-released');
    var repo = body.querySelector('.about-repo');
    if (badge) badge.textContent = VERSION_INFO.version;
    if (released) {
      released.textContent = VERSION_INFO.released ? 'Released ' + VERSION_INFO.released : '';
    }
    if (repo) {
      if (VERSION_INFO.repository) repo.setAttribute('href', VERSION_INFO.repository);
      else repo.removeAttribute('href');
    }
  }

  function openAboutDialog() {
    if (!dom.aboutDialog) return;
    var body = dom.aboutDialog.querySelector('.about-body');
    var logFile = state.server && state.server.logFile;
    var workDir = state.server && state.server.workDir;
    if (body) {
      body.innerHTML =
        '<span class="about-badge"></span>' +
        '<p>Metadata editor and deterministic SAS generator for clinical-trial TLF shells.</p>' +
        '<p>Created by Sy Truong &middot; Meta-Xceed, Inc. &middot; Apache License 2.0</p>' +
        '<p class="about-build about-released"></p>' +
        (workDir
          ? '<p class="about-build">Work folder <code></code></p>'
          : '') +
        (logFile
          ? '<p class="about-build">Log <code id="aboutLogPath"></code> ' +
            '<button type="button" class="btn btn-xs" id="btnCopyLogPath">' +
            'Copy path</button></p>'
          : '') +
        '<a class="about-repo" target="_blank" rel="noopener noreferrer">Source code and issues</a>';
      fillAboutVersion(body);
      if (logFile) {
        var workPath = body.querySelector('.about-build code');
        var logPath = body.querySelector('#aboutLogPath');
        var copyButton = body.querySelector('#btnCopyLogPath');
        if (workPath && workDir) workPath.textContent = workDir;
        if (logPath) logPath.textContent = logFile;
        if (copyButton) {
          copyButton.addEventListener('click', function () {
            copyText(logFile).then(function (ok) {
              toast(ok ? 'Copied log path' : 'Could not copy log path',
                ok ? '' : 'err');
            });
          });
        }
      }
    }
    dom.aboutDialog.showModal();
  }

  // -- editor label ---------------------------------------------------------

  /* The protocol number beside "TLF Studio" in the nav. It is saved in
   * protocol.txt by the local server and reused by SAS and Word shell exports.
   */
  var LABEL_DEFAULT = '';

  function readLabel() {
    var protocol = V.text(state.protocol).trim();
    if (protocol) return protocol;
    return LABEL_DEFAULT;
  }

  function writeLabel(value) {
    value = V.text(value).trim();
    if (value === state.protocol) return;
    state.protocol = value;
    if (Api.setProtocol) {
      Api.setProtocol(value)
        .then(function (payload) {
          state.protocol = V.text(payload.protocol).trim();
          applyLabel();
        })
        .catch(function (error) {
          toast('Could not save Protocol Number: ' +
            (error.message || error), 'err');
        });
    }
  }

  function applyLabel() {
    var label = readLabel().trim();
    document.title = label ? 'TLF Studio - ' + label : 'TLF Studio';
    if (!dom.navLabel) return;
    dom.navLabel.textContent = label || 'Protocol Number';
    dom.navLabel.classList.toggle('is-empty', !label);
    dom.navLabel.title = label
      ? 'Click to edit Protocol Number'
      : 'Click to enter Protocol Number';
    renderStudyNav();
  }

  function renderStudyNav() {
    var registry = state.studies || {active: '', studies: []};
    var studies = registry.studies || [];
    var multiple = studies.length >= 2;
    dom.studyLabel.hidden = !multiple;
    dom.studySelect.hidden = !multiple;
    dom.navLabel.hidden = multiple;
    if (!multiple) return;
    dom.navLabelInput.hidden = true;
    dom.studySelect.textContent = '';
    studies.forEach(function (study) {
      var option = document.createElement('option');
      option.value = study.name;
      option.textContent = study.name;
      dom.studySelect.appendChild(option);
    });
    var selected = studies.find(function (study) {
      return study.name.toLowerCase() === String(state.protocol || '').toLowerCase();
    }) || studies.find(function (study) {
      return study.name.toLowerCase() === String(registry.active || '').toLowerCase();
    }) || studies[0];
    dom.studySelect.value = selected.name;
  }

  function switchStudy(name) {
    var studies = (state.studies && state.studies.studies) || [];
    var study = studies.find(function (item) {
      return item.name.toLowerCase() === String(name || '').toLowerCase();
    });
    if (!study) return;
    var previousProtocol = state.protocol;
    var previous = studies.find(function (item) {
      return item.name.toLowerCase() === String(previousProtocol || '').toLowerCase();
    });
    var previousName = previous ? previous.name : state.studies.active;
    writeLabel(study.name);
    return Api.setActiveStudy(study.name).then(function (payload) {
      state.studies = payload.studies;
      renderStudyNav();
      state.workPathShown = '';
      dom.workPath.value = payload.folder || study.folder;
      return commitWorkPath();
    }).catch(function (error) {
      writeLabel(previousProtocol);
      dom.studySelect.value = previousName;
      toast('Could not switch study: ' + (error.message || error), 'err');
    });
  }

  function beginLabelEdit() {
    if (state.studies && state.studies.studies.length >= 2) return;
    var input = dom.navLabelInput;
    input.value = readLabel();
    dom.navLabel.hidden = true;
    input.hidden = false;
    input.focus();
    input.select();
  }

  function endLabelEdit(commit) {
    var input = dom.navLabelInput;
    if (input.hidden) return;          // already closed; blur after Enter
    if (commit) writeLabel(input.value.trim());
    input.hidden = true;
    dom.navLabel.hidden = false;
    applyLabel();
  }

  // -- wiring ---------------------------------------------------------------

  // The import stays in the editor until the user saves the study.
  var adam = { files: [], selected: [], anchor: null, focus: -1, folder: '',
    busy: false, updates: [], valueChecks: [], resultsExpanded: false };

  function adamBusy(busy) {
    adam.busy = busy;
    [dom.btnAdamPickFolder, dom.btnAdamClose, dom.btnAdamExport, dom.adamFolder]
      .forEach(function (node) { node.disabled = busy; });
    dom.btnAdamSelectAll.disabled = busy || !adam.files.length;
    dom.btnAdamImport.disabled = busy || !adam.selected.length ||
      dom.adamFolder.value.trim() !== adam.folder;
    dom.adamList.setAttribute('aria-disabled', String(busy));
    dom.adamDialog.setAttribute('aria-busy', String(busy));
  }

  function renderAdamList() {
    dom.adamList.textContent = '';
    adam.files.forEach(function (file, i) {
      var selected = adam.selected.indexOf(i) >= 0;
      var row = el('div', 'adam-option' + (i === adam.focus ? ' adam-active' : ''));
      row.id = 'adamOption' + i;
      row.setAttribute('role', 'option');
      row.setAttribute('aria-selected', String(selected));
      row.dataset.index = String(i);
      var check = el('span', 'adam-check', selected ? '✓' : '');
      check.setAttribute('aria-hidden', 'true');
      row.appendChild(check);
      row.appendChild(el('span', null, file.file));
      dom.adamList.appendChild(row);
    });
    if (adam.focus >= 0) {
      dom.adamList.setAttribute('aria-activedescendant', 'adamOption' + adam.focus);
      var active = $('adamOption' + adam.focus);
      if (active) active.scrollIntoView({ block: 'nearest' });
    } else dom.adamList.removeAttribute('aria-activedescendant');
    dom.adamCount.textContent = adam.selected.length + ' of ' + adam.files.length + ' selected';
    dom.btnAdamSelectAll.textContent = global.TLFAdamImport.toggleAllLabel(adam.selected, adam.files.length);
    adamBusy(adam.busy);
  }

  function clearAdamResults() {
    adam.updates = [];
    adam.valueChecks = [];
    dom.adamResults.textContent = '';
    dom.adamResults.hidden = true;
    dom.adamResultsPanel.hidden = true;
    setAdamResultsExpanded(false);
    dom.btnAdamExport.hidden = true;
    dom.adamStatus.textContent = '';
  }

  function loadAdamFolder() {
    if (adam.busy) return;
    var folder = dom.adamFolder.value.trim();
    adam.files = [];
    adam.selected = [];
    adam.anchor = null;
    adam.focus = -1;
    adam.folder = '';
    clearAdamResults();
    renderAdamList();
    if (!folder) return;
    adamBusy(true);
    setBusyStatus(dom.adamStatus, 'Loading datasets…');
    return Api.adamDatasets(folder).then(function (result) {
      adam.files = result.datasets || [];
      adam.folder = folder;
      adam.focus = adam.files.length ? 0 : -1;
      dom.adamStatus.textContent = adam.files.length ? '' : 'No SAS datasets found in this folder.';
      if (result.readerAvailable === false) {
        dom.adamStatus.textContent = 'The server dataset reader is unavailable. Install pyreadstat before importing.';
      }
    }).catch(function (error) {
      dom.adamStatus.textContent = 'Could not load datasets.';
      toast(error.message, 'err');
    }).finally(function () {
      adamBusy(false);
      renderAdamList();
    });
  }

  function openAdamDialog() {
    if (!Api.connected) {
      toast('Connect to the local server to import ADaM datasets.');
      return;
    }
    clearAdamResults();
    dom.adamDialog.showModal();
    loadAdamFolder();
    dom.adamFolder.focus();
  }

  function chooseAdamRow(index, modifiers) {
    var selection = global.TLFAdamImport.select(adam.selected, adam.anchor, index, modifiers);
    adam.selected = selection.selected;
    adam.anchor = selection.anchor;
    adam.focus = index;
    renderAdamList();
  }

  function adamResultsTable(sheet, captionText, captionClass) {
    var table = el('table');
    var caption = el('caption', captionClass, captionText);
    table.appendChild(caption);
    var head = el('thead');
    var headings = el('tr');
    sheet.columns.forEach(function (column) {
      var th = el('th', null, column.header);
      th.scope = 'col';
      headings.appendChild(th);
    });
    head.appendChild(headings);
    table.appendChild(head);
    var body = el('tbody');
    sheet.rows.forEach(function (values) {
      var row = el('tr');
      values.forEach(function (value) { row.appendChild(el('td', null, String(value))); });
      body.appendChild(row);
    });
    table.appendChild(body);
    return table;
  }

  function renderAdamResultsControls() {
    setIconButton(dom.btnExpandAdamResults,
      adam.resultsExpanded ? 'Restore panel' : 'Expand panel',
      adam.resultsExpanded,
      adam.resultsExpanded ? 'restore' : 'expand');
    var inFullscreen = document.fullscreenElement === dom.adamResultsPanel;
    setIconButton(dom.btnFullscreenAdamResults,
      inFullscreen ? 'Exit fullscreen' : 'Enter fullscreen',
      inFullscreen,
      inFullscreen ? 'exitFullscreen' : 'fullscreen');
  }

  function setAdamResultsExpanded(on) {
    adam.resultsExpanded = !!on;
    dom.adamDialog.classList.toggle('adam-results-expanded', adam.resultsExpanded);
    renderAdamResultsControls();
  }

  function toggleAdamResultsFullscreen() {
    if (!dom.adamResultsPanel.requestFullscreen) {
      toast('Fullscreen is not available in this browser.', 'err');
      return;
    }
    if (document.fullscreenElement === dom.adamResultsPanel) {
      document.exitFullscreen().then(renderAdamResultsControls).catch(function (error) {
        toast('Could not exit fullscreen: ' + (error.message || error), 'err');
      });
      return;
    }
    dom.adamResultsPanel.requestFullscreen().then(renderAdamResultsControls)
      .catch(function (error) {
        toast('Could not enter fullscreen: ' + (error.message || error), 'err');
      });
  }

  function showAdamResults(result) {
    adam.updates = result.updates || [];
    adam.valueChecks = result.value_checks || [];
    dom.adamResults.textContent = '';
    dom.adamResults.appendChild(adamResultsTable(
      global.TLFAdamImport.reportSheet(adam.updates), 'ADaM metadata updates', 'sr-only'));
    if (adam.valueChecks.length) {
      dom.adamResults.appendChild(adamResultsTable(
        global.TLFAdamImport.valuesSheet(adam.valueChecks), 'Distinct value checks', null));
    }
    dom.adamResults.hidden = false;
    dom.adamResultsPanel.hidden = false;
    renderAdamResultsControls();
    dom.btnAdamExport.hidden = false;
    dom.adamStatus.textContent = adam.updates.length + ' updates · log: ' +
      (result.logFile || '—') + ' · Save to keep TLF changes' +
      ' · ' + adam.valueChecks.length + ' value checks, ' +
      adam.valueChecks.filter(function (check) { return check.status === 'updated'; }).length + ' updated';
  }

  function importAdam() {
    if (adam.busy || !adam.selected.length || dom.adamFolder.value.trim() !== adam.folder) return;
    clearAdamResults();
    adamBusy(true);
    function progress(done, total) {
      setBusyStatus(dom.adamStatus, 'Importing.... ' + global.TLFAdamImport.percent(done, total) + '%');
    }
    progress(0, adam.selected.length);
    Api.adamImport(adam.folder, adam.selected.map(function (i) { return adam.files[i].file; }),
      exportPayload(), progress).then(function (result) {
      progress(1, 1);
      reports().forEach(function (report) {
        if (Object.prototype.hasOwnProperty.call(result.reports || {}, report.tab_program_name)) {
          report.analysis_spec = result.reports[report.tab_program_name];
        }
        var fields = (result.report_fields || {})[report.tab_program_name];
        if (fields && Object.prototype.hasOwnProperty.call(fields, 'tab_pop')) {
          report.tab_pop = fields.tab_pop;
        }
      });
      markDirty();
      renderAll();
      showAdamResults(result);
    }).catch(function (error) {
      dom.adamStatus.textContent = 'Import failed. Try again.';
      toast(error.message, 'err');
    }).finally(function () { adamBusy(false); });
  }

  function bindAdamImport() {
    dom.btnAdamDatasets.addEventListener('click', openAdamDialog);
    dom.adamForm.addEventListener('submit', function (event) { event.preventDefault(); });
    dom.adamDialog.addEventListener('cancel', function (event) {
      if (adam.resultsExpanded) {
        event.preventDefault();
        setAdamResultsExpanded(false);
      } else if (adam.busy) event.preventDefault();
    });
    dom.adamDialog.addEventListener('close', function () { setAdamResultsExpanded(false); });
    dom.btnExpandAdamResults.addEventListener('click', function () {
      setAdamResultsExpanded(!adam.resultsExpanded);
    });
    dom.btnFullscreenAdamResults.addEventListener('click', toggleAdamResultsFullscreen);
    dom.btnAdamClose.addEventListener('click', function () { dom.adamDialog.close(); });
    dom.adamFolder.addEventListener('input', function () {
      adamBusy(adam.busy);
    });
    dom.adamFolder.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') { event.preventDefault(); loadAdamFolder(); }
      else if (event.key === 'Tab' && !event.shiftKey && !event.ctrlKey &&
               !event.altKey && !event.metaKey && !adam.busy &&
               dom.adamFolder.value.trim() && dom.adamFolder.value.trim() !== adam.folder) {
        event.preventDefault();
        Promise.resolve(loadAdamFolder()).then(function () {
          if (adam.files.length) dom.adamList.focus();
          else dom.adamFolder.focus();
        });
      }
    });
    dom.btnAdamPickFolder.addEventListener('click', function () {
      if (adam.busy) return;
      adamBusy(true);
      Api.pickFolder(dom.adamFolder.value.trim()).then(function (payload) {
        if (payload.cancelled) return;
        if (payload.busy) { toast('A folder dialog is already open', 'err'); return; }
        if (payload.unavailable) {
          toast('Enter a folder path and press Enter.');
          dom.adamFolder.disabled = false;
          dom.adamFolder.focus();
          return;
        }
        if (payload.path) {
          dom.adamFolder.value = payload.path;
          adamBusy(false);
          return loadAdamFolder();
        }
      }).catch(function (error) { toast(error.message, 'err'); })
        .finally(function () { adamBusy(false); });
    });
    dom.adamList.addEventListener('click', function (event) {
      if (adam.busy) return;
      var row = event.target.closest('[role="option"]');
      if (!row) return;
      chooseAdamRow(Number(row.dataset.index), { shift: event.shiftKey, ctrl: event.ctrlKey || event.metaKey });
      dom.adamList.focus();
    });
    dom.adamList.addEventListener('keydown', function (event) {
      if (adam.busy || !adam.files.length) return;
      var ctrl = event.ctrlKey || event.metaKey;
      if (ctrl && event.key.toLowerCase() === 'a') {
        event.preventDefault();
        adam.selected = adam.files.map(function (_, i) { return i; });
        if (adam.anchor === null) adam.anchor = 0;
        renderAdamList();
      } else if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
        event.preventDefault();
        var index = Math.max(0, Math.min(adam.files.length - 1,
          adam.focus + (event.key === 'ArrowUp' ? -1 : 1)));
        if (ctrl && !event.shiftKey) { adam.focus = index; renderAdamList(); }
        else chooseAdamRow(index, { shift: event.shiftKey, ctrl: ctrl });
      } else if (event.key === ' ') {
        event.preventDefault();
        chooseAdamRow(Math.max(0, adam.focus), { shift: event.shiftKey, ctrl: true });
      }
    });
    dom.btnAdamSelectAll.addEventListener('click', function () {
      if (adam.busy) return;
      adam.selected = global.TLFAdamImport.toggleAll(adam.selected, adam.files.length);
      if (!adam.selected.length) adam.anchor = null;
      else if (adam.anchor === null) adam.anchor = 0;
      renderAdamList();
    });
    dom.btnAdamImport.addEventListener('click', importAdam);
    dom.btnAdamExport.addEventListener('click', function () {
      try {
        var sheets = [global.TLFAdamImport.reportSheet(adam.updates)];
        if (adam.valueChecks.length) sheets.push(global.TLFAdamImport.valuesSheet(adam.valueChecks));
        var bytes = global.TLFExcel.write(sheets);
        download('adam_import_' + exportDateTime() + '.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      } catch (error) { toast(error.message, 'err'); }
    });
  }

  function cacheDom() {
    ['btnAbout', 'navLabel', 'navLabelInput', 'studyLabel', 'studySelect',
     'genSettingsDialog', 'genSettingsForm', 'genSettingsTabs', 'genSettingsPanel',
     'genSettingsSource', 'genSettingsIgnored', 'genSettingsStatus',
     'btnGenSettingsClose', 'btnGenSettingsCancel', 'btnGenSettingsSave',
     'saveState', 'btnSave', 'btnGenerate', 'btnRunPrograms', 'runProgramsStatus', 'btnFileMenu',
     'fileMenu', 'menuUserProfile', 'menuUserProfileAvatar',
     'menuUserProfileLabel', 'fileInput', 'modeBanner', 'modeBannerMark',
     'modeBannerText',
     'btnDismissBanner', 'gitBanner', 'gitBannerMark', 'gitBannerText',
     'gitBannerSteps', 'btnInstallGit', 'btnRecheckGit', 'btnDismissGit',
     'loadState', 'appFrame', 'navRail', 'railResizer', 'btnSelectAll',
     'btnAddReport', 'reportFilter', 'groupBy', 'railTree', 'statReports',
     'statRows', 'statIssues', 'workPath', 'workTitle', 'workMeta',
     'btnDuplicateReport', 'btnDeleteReport', 'editorTabs', 'reportFields',
     'analysisSpecView', 'btnAdamDatasets', 'adamDialog', 'adamForm', 'adamFolder',
     'btnAdamPickFolder', 'adamList', 'adamCount', 'btnAdamSelectAll', 'adamStatus', 'adamResults',
     'btnAdamImport', 'btnAdamClose', 'btnAdamExport',
     'adamResultsPanel', 'btnExpandAdamResults', 'btnFullscreenAdamResults',
     'btnAddRow', 'btnDuplicateRow', 'btnMoveUp', 'btnMoveDown', 'btnDeleteRow',
     'rowFilter', 'showAllColumns', 'rowGridHead', 'rowGridBody',
     'shellPreview', 'previewTitles', 'previewFootnotes',
     'btnDownloadTlfShellsPreview', 'sasPath',
     'btnGenerateThis', 'btnQcTemplate', 'btnReloadSas', 'btnCopySas',
     'btnDownloadSas', 'btnDownloadSasProgramsScreen', 'sasPanel',
     'reportRtfBar', 'btnDownloadRtf',
     'sasPanelHeader', 'sasCodeView',
     'btnExpandSasPanel', 'btnFullscreenSasPanel', 'btnCollapseSasPanel',
     'sasStatus', 'sasCode', 'historyPanel', 'btnExpandHistoryPanel',
     'btnFullscreenHistoryPanel', 'historyStatus', 'historyFilter',
     'btnRefreshHistory', 'historyList', 'historyDetail', 'jsonScope',
     'btnCopyJson', 'btnNormalized', 'btnDownloadJson', 'jsonCode',
     'filePathLabel', 'historySaveNote', 'btnImport2',
     'btnExportXlsx', 'btnExportArsJson', 'btnViewArsWarnings',
     'arsWarningsDialog', 'arsWarningsList', 'inspectorCard',
     'inspectorBadge',
     'inspectorFields', 'summaryCard', 'summaryBadge', 'summaryLines',
     'issueBadge', 'issueList', 'versionBadge', 'miniVersions',
     'btnOpenHistory', 'saveDialog', 'saveForm', 'saveTarget', 'saveDescription',
     'saveChanges', 'saveWarn', 'saveConfirm', 'folderPathDialog',
     'uncPathDialog', 'uncPathValue',
     'folderPathForm', 'folderPathInput', 'saveProgramsDialog',
     'studyDialog', 'studyForm', 'studyNameInput', 'studyPathInput', 'studyBrowse', 'studySave',
     'macroDialog', 'macroForm', 'macroPathInput', 'macroBrowse', 'macroSave',
     'statusInfoDialog', 'statusInfoTitle', 'statusInfoMeaning',
     'statusInfoCauses', 'statusInfoFix', 'statusInfoDetails',
     'saveProgramsTarget', 'saveProgramsCounts', 'saveProgramsList',
     'authorDialog', 'authorForm',
     'authorName', 'authorEmail', 'confirmDialog', 'confirmForm',
     'confirmTitle', 'confirmBody', 'confirmOk', 'aboutDialog', 'aboutForm',
     'footState', 'toast'
    ].forEach(function (id) { dom[id] = $(id); });
  }

  function closeRail() {
    dom.navRail.classList.remove('open');
    document.body.classList.remove('rail-open');
    var burger = document.querySelector('.nav-burger');
    if (burger) burger.setAttribute('aria-expanded', 'false');
  }

  function bindStaticFieldGroups() {
    Array.prototype.forEach.call(
      document.querySelectorAll('.tab-panel .fgroups > .fgroup > .fgroup-head'),
      function (head) {
        head.addEventListener('click', function () {
          var group = head.closest('.fgroup');
          if (!group) return;
          var open = group.classList.toggle('is-open');
          head.setAttribute('aria-expanded', open ? 'true' : 'false');
        });
      });
  }

  function bindRailResize() {
    var widths = global.TLFRailWidth;
    var handle = dom.railResizer;
    var storage = null, pointer = null;
    try { storage = global.localStorage; } catch (error) {}
    function baseWidth() {
      return parseFloat(global.getComputedStyle(document.documentElement).getPropertyValue('--rail-w'));
    }
    function currentWidth() {
      return widths.clamp(parseFloat(dom.appFrame.style.getPropertyValue('--rail-user-w')), baseWidth());
    }
    function updateAria(width) {
      var base = baseWidth();
      handle.setAttribute('aria-valuemin', base);
      handle.setAttribute('aria-valuemax', Math.round(base * widths.MAX_RATIO));
      handle.setAttribute('aria-valuenow', width);
    }
    function apply(width) {
      width = widths.clamp(width, baseWidth());
      dom.appFrame.style.setProperty('--rail-user-w', width + 'px');
      updateAria(width);
      return width;
    }
    function desktop() { return global.matchMedia('(min-width:1241px)').matches; }
    var saved = widths.read(storage);
    if (saved !== null) apply(saved);
    else updateAria(baseWidth());
    handle.addEventListener('pointerdown', function (event) {
      if (!desktop() || event.button !== 0 || pointer !== null) return;
      event.preventDefault();
      handle.setPointerCapture(event.pointerId);
      pointer = event.pointerId;
      document.body.classList.add('is-resizing-rail');
    });
    handle.addEventListener('pointermove', function (event) {
      if (pointer !== event.pointerId) return;
      apply(event.clientX - dom.navRail.getBoundingClientRect().left);
    });
    function finish(event, save) {
      if (pointer !== event.pointerId) return;
      pointer = null;
      document.body.classList.remove('is-resizing-rail');
      if (save) widths.write(storage, currentWidth());
      if (handle.hasPointerCapture(event.pointerId)) handle.releasePointerCapture(event.pointerId);
    }
    handle.addEventListener('pointerup', function (event) { finish(event, true); });
    handle.addEventListener('pointercancel', function (event) { finish(event, false); });
    handle.addEventListener('lostpointercapture', function (event) { finish(event, false); });
    handle.addEventListener('keydown', function (event) {
      if (!desktop()) return;
      var width = currentWidth();
      if (event.key === 'ArrowLeft') width -= widths.STEP;
      else if (event.key === 'ArrowRight') width += widths.STEP;
      else if (event.key === 'Home') width = baseWidth();
      else if (event.key === 'End') width = baseWidth() * widths.MAX_RATIO;
      else return;
      event.preventDefault();
      widths.write(storage, apply(width));
    });
    handle.addEventListener('dblclick', function () {
      if (!desktop()) return;
      dom.appFrame.style.removeProperty('--rail-user-w');
      widths.write(storage, null);
      updateAria(baseWidth());
    });
    global.addEventListener('resize', function () {
      updateAria(currentWidth());
    });
  }

  function bind() {
    bindRailResize();
    // -- about
    if (dom.btnAbout) {
      dom.btnAbout.addEventListener('click', function (event) {
        event.preventDefault();
        openAboutDialog();
      });
    }

    // -- editor label
    dom.studySelect.addEventListener('change', function () { switchStudy(this.value); });
    dom.navLabel.addEventListener('click', beginLabelEdit);
    dom.navLabelInput.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') { event.preventDefault(); endLabelEdit(true); }
      if (event.key === 'Escape') { event.preventDefault(); endLabelEdit(false); }
    });
    dom.navLabelInput.addEventListener('blur', function () { endLabelEdit(true); });

    // -- toolbar
    dom.btnRunPrograms.addEventListener('click', runCheckedPrograms);
    dom.btnSave.addEventListener('click', saveToFolder);
    dom.btnGenerate.addEventListener('click', function () { generate(false); });

    var menuItems = Array.prototype.slice.call(
      dom.fileMenu.querySelectorAll('[role="menuitem"], [role="menuitemradio"]'));
    menuItems.forEach(function (item) { item.tabIndex = -1; });
    function setFileMenuOpen(open, restoreFocus) {
      dom.fileMenu.hidden = !open;
      dom.btnFileMenu.setAttribute('aria-expanded', open ? 'true' : 'false');
      if (restoreFocus) dom.btnFileMenu.focus();
    }
    function openFileMenu(last) {
      setFileMenuOpen(true);
      var items = menuItems.filter(function (item) { return !item.hidden && !item.disabled; });
      if (items.length) items[last ? items.length - 1 : 0].focus();
    }
    dom.btnFileMenu.addEventListener('click', function () {
      if (dom.fileMenu.hidden) openFileMenu(false);
      else setFileMenuOpen(false, true);
    });
    dom.btnFileMenu.addEventListener('keydown', function (event) {
      if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return;
      event.preventDefault();
      openFileMenu(event.key === 'ArrowUp');
    });
    dom.fileMenu.addEventListener('keydown', function (event) {
      if (event.key === 'Escape' || (event.key === 'Tab' && event.shiftKey)) {
        event.preventDefault();
        event.stopPropagation();
        setFileMenuOpen(false, true);
        return;
      }
      var items = menuItems.filter(function (item) { return !item.hidden && !item.disabled; });
      var index = items.indexOf(event.target);
      if (index === -1) return;
      if (event.key === 'ArrowDown') index = (index + 1) % items.length;
      else if (event.key === 'ArrowUp') index = (index + items.length - 1) % items.length;
      else if (event.key === 'Home') index = 0;
      else if (event.key === 'End') index = items.length - 1;
      else return;
      event.preventDefault();
      items[index].focus();
    });
    dom.fileMenu.addEventListener('focusout', function (event) {
      if (event.relatedTarget !== dom.btnFileMenu &&
          !dom.fileMenu.contains(event.relatedTarget)) setFileMenuOpen(false);
    });
    document.addEventListener('click', function (event) {
      if (!dom.fileMenu.contains(event.target) && !dom.btnFileMenu.contains(event.target)) {
        setFileMenuOpen(false);
      }
    });
    dom.fileMenu.addEventListener('click', function (event) {
      var item = event.target.closest('[data-action]');
      if (!item || !dom.fileMenu.contains(item)) return;
      var action = item.dataset.action;
      if (!action) return;
      setFileMenuOpen(false, true);
      if (action === 'import') dom.fileInput.click();
      if (action === 'export-excel') exportWorkbook();
      if (action === 'download-sas') downloadSasPrograms();
      if (action === 'save-programs') {
        if (!Api.connected) toast('Connect to the local server to save programs to a folder.');
        else saveToFolder();
      }
      if (action === 'download-toc') downloadToc();
      if (action === 'download-toc-all') downloadToc(true);
      if (action === 'refresh-toc') $('toc-upload').click();
      if (action === 'download-tlf-shells') downloadTlfShells();
      if (action === 'save-macros') saveMacros();
      if (action === 'qc-template') downloadQcAgainstTemplate();
      if (action === 'generation-profile') showGenerationProfile();
      if (action === 'user-manual') {
        if (window.TlfHelp) TlfHelp.open();
        else window.open('user_manual/index.html', 'tlfStudioManual');
      }
      if (action === 'author') openAuthorDialog();
      if (action === 'logout') logout();
      if (action === 'theme' && window.TLFTheme) {
        window.TLFTheme.set(item.getAttribute('data-theme-choice'));
        renderThemeChoice();
      }
    });
    renderThemeChoice();

    $('toc-upload').addEventListener('change', function (event) {
      var file = event.target.files && event.target.files[0];
      event.target.value = '';
      if (file) refreshToc(file);
    });
    dom.fileInput.addEventListener('change', function (event) {
      if (event.target.files && event.target.files[0]) {
        importFile(event.target.files[0]);
      }
      event.target.value = '';
    });
    dom.btnDismissBanner.addEventListener('click', function () {
      dom.modeBanner.hidden = true;
    });

    dom.btnInstallGit.addEventListener('click', installGit);
    dom.btnRecheckGit.addEventListener('click', function () {
      recheckGit(false);
    });
    dom.btnDismissGit.addEventListener('click', function () {
      var finish = function () {
        state.gitDismissed = true;
        stopGitPoll();
        dom.gitBanner.hidden = true;
      };
      if (!Api.connected || !Api.rememberGitPreference) {
        finish();
        return;
      }
      Api.rememberGitPreference('continue_without_git')
        .then(function (payload) {
          applyGitState(payload);
          finish();
        })
        .catch(function () {
          finish();
          toast('Could not remember this choice; the Git message may appear ' +
            'again when TLF Studio is reopened.', 'err');
        });
    });

    // -- left rail
    dom.groupBy.value = state.groupBy;
    dom.btnSelectAll.addEventListener('click', function () {
      setAllReportsChecked(!allReportsSelected());
    });
    dom.workPath.addEventListener('change', commitWorkPath);
    dom.workPath.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') {
        event.preventDefault();
        this.blur();
      } else if (event.key === 'Escape') {
        this.value = state.workPathShown;
        this.blur();
      }
    });
    dom.reportFilter.addEventListener('input', renderRail);
    dom.groupBy.addEventListener('change', function () {
      state.groupBy = this.value;
      renderRail();
    });
    dom.btnAddReport.addEventListener('click', addReport);
    dom.btnDuplicateReport.addEventListener('click', duplicateReport);
    dom.btnDeleteReport.addEventListener('click', deleteReport);

    // -- tabs
    bindStaticFieldGroups();
    dom.editorTabs.addEventListener('click', function (event) {
      var button = event.target.closest('.seg-btn');
      if (button) switchTab(button.dataset.tab);
    });
    dom.editorTabs.addEventListener('keydown', function (event) {
      var tabs = Array.prototype.slice.call(dom.editorTabs.querySelectorAll('[role="tab"]'));
      var index = tabs.indexOf(event.target);
      if (index === -1) return;
      if (event.key === 'ArrowRight') index = (index + 1) % tabs.length;
      else if (event.key === 'ArrowLeft') index = (index + tabs.length - 1) % tabs.length;
      else if (event.key === 'Home') index = 0;
      else if (event.key === 'End') index = tabs.length - 1;
      else return;
      event.preventDefault();
      switchTab(tabs[index].dataset.tab);
      tabs[index].focus();
    });
    $('skipToEditor').addEventListener('click', closeRail);

    // -- rows
    bindAdamImport();
    dom.btnAddRow.addEventListener('click', function () { grid.addRow(); });
    dom.btnDuplicateRow.addEventListener('click', function () { grid.duplicateRow(); });
    dom.btnDeleteRow.addEventListener('click', function () { grid.deleteRow(); });
    dom.btnMoveUp.addEventListener('click', function () { grid.moveSelected(-1); });
    dom.btnMoveDown.addEventListener('click', function () { grid.moveSelected(1); });
    dom.rowFilter.addEventListener('input', function () { grid.setFilter(this.value); });
    dom.showAllColumns.addEventListener('change', function () {
      grid.setShowAll(this.checked);
    });

    // -- SAS
    dom.btnGenerateThis.addEventListener('click', function () { generate(true); });
    dom.btnQcTemplate.addEventListener('click', qcCurrentAgainstTemplate);
    dom.btnReloadSas.addEventListener('click', function () { renderSas(true); });
    dom.btnExpandSasPanel.addEventListener('click', toggleSasPanelExpanded);
    dom.btnFullscreenSasPanel.addEventListener('click', toggleSasPanelFullscreen);
    dom.btnCollapseSasPanel.addEventListener('click', toggleSasPanelCollapsed);
    dom.sasPanelHeader.addEventListener('dblclick', function (event) {
      if (event.target.closest('.sas-icon-btn')) return;
      toggleSasPanelExpanded();
    });
    dom.btnExpandHistoryPanel.addEventListener('click', toggleHistoryPanelExpanded);
    dom.btnFullscreenHistoryPanel.addEventListener('click',
      toggleHistoryPanelFullscreen);
    dom.historyPanel.addEventListener('dblclick', function (event) {
      if (event.target.closest('.sas-icon-btn')) return;
      if (!event.target.closest('.fgroup-head')) return;
      toggleHistoryPanelExpanded();
    });
    document.addEventListener('fullscreenchange', function () {
      renderSasPanelControls();
      renderHistoryPanelControls();
      renderAdamResultsControls();
    });
    document.addEventListener('keydown', function (event) {
      if (event.key !== 'Escape') return;
      if (document.fullscreenElement) return;
      if (document.querySelector('dialog[open]')) return;
      var target = event.target;
      if (target && target.closest &&
          target.closest('input, textarea, select')) return;
      if (state.sasPanelExpanded) setSasPanelExpanded(false);
      if (state.historyPanelExpanded) setHistoryPanelExpanded(false);
    });
    renderHistoryPanelControls();
    dom.btnCopySas.addEventListener('click', function () {
      rawSasForReport(currentReport())
        .then(function (result) {
          var text = (result && result.text) || '';
          if (!text) { toast('Nothing loaded to copy', 'err'); return; }
          copyText(text).then(function (ok) {
            toast(ok ? 'SAS copied' : 'Could not copy', ok ? '' : 'err');
          });
        })
        .catch(function (error) {
          toast('Could not copy SAS: ' + (error.message || error), 'err');
        });
    });
    dom.btnDownloadSas.addEventListener('click', function () {
      var report = currentReport();
      if (!report) return;
      rawSasForReport(report)
        .then(function (result) {
          var text = (result && result.text) || '';
          if (!text) { toast('Nothing loaded to download', 'err'); return; }
          download(result.name, text, 'text/plain');
        })
        .catch(function (error) {
          toast('Could not download SAS: ' + (error.message || error), 'err');
        });
    });
    dom.btnDownloadSasProgramsScreen.addEventListener('click', downloadSasPrograms);
    dom.btnDownloadRtf.addEventListener('click', downloadReportRtf);

    // -- history
    dom.btnRefreshHistory.addEventListener('click', reloadHistory);
    dom.historyFilter.addEventListener('input', function () {
      history.setFilter(this.value);
    });
    dom.btnOpenHistory.addEventListener('click', function () {
      switchTab('history');
    });
    dom.btnDownloadTlfShellsPreview.addEventListener('click', downloadTlfShells);

    // -- History JSON / Import and Export
    dom.btnCopyJson.addEventListener('click', function () {
      copyText(dom.jsonCode.dataset.rawJson || dom.jsonCode.textContent || '')
        .then(function (ok) {
          toast(ok ? 'Copied' : 'Could not copy', ok ? '' : 'err');
        });
    });
    dom.btnNormalized.addEventListener('click', function () {
      state.showNormalized = !state.showNormalized;
      renderJson();
    });
    dom.btnDownloadJson.addEventListener('click', downloadLatestJson);
    dom.btnImport2.addEventListener('click', function () { dom.fileInput.click(); });
    dom.btnExportXlsx.addEventListener('click', exportWorkbook);
    dom.btnExportArsJson.addEventListener('click', exportArsJson);
    dom.btnViewArsWarnings.addEventListener('click', openArsWarningsDialog);

    // -- dialogs
    dom.saveForm.addEventListener('submit', function () {
      state.saveSubmitting = true;
      performSave(false).then(finishSaveContinuation);
    });
    dom.saveDialog.addEventListener('close', function () {
      if (!state.saveSubmitting && dom.saveDialog.returnValue !== 'save') {
        state.afterSave = null;
      }
      dom.saveDialog.returnValue = '';
    });
    dom.authorForm.addEventListener('submit', function (event) {
      event.preventDefault();
      var save = dom.authorForm.querySelector('[type="submit"]');
      if (save.disabled) return;
      var name = dom.authorName.value.trim();
      var errorMessage = dom.authorForm.querySelector('[role="alert"]');
      if (!name) {
        errorMessage.textContent = 'A name is required.';
        dom.authorName.focus();
        return;
      }
      errorMessage.textContent = '';
      save.disabled = true;
      Api.setAuthor(name, dom.authorEmail.value.trim())
        .then(function (payload) {
          state.git.author = payload.author;
          state.userProfile = payload.userProfile || {
            configured: true,
            name: payload.author.name,
            email: payload.author.email
          };
          renderUserProfileMenu();
          dom.authorDialog.close();
          toast('Versions will be attributed to ' + payload.author.name);
          renderContext();
        })
        .catch(function (error) {
          errorMessage.textContent = 'Could not save the author: ' + (error.message || error);
        })
        .finally(function () {
          save.disabled = false;
        });
    });
    Array.prototype.forEach.call(document.querySelectorAll('[data-close]'),
      function (button) {
        button.addEventListener('click', function () {
          button.closest('dialog').close();
        });
      });

    // -- mobile rail
    var burger = document.querySelector('.nav-burger');
    if (burger) {
      burger.addEventListener('click', function () {
        var open = dom.navRail.classList.toggle('open');
        document.body.classList.toggle('rail-open', open);
        burger.setAttribute('aria-expanded', open ? 'true' : 'false');
      });
    }

    // -- keyboard
    document.addEventListener('keydown', function (event) {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 's') {
        event.preventDefault();
        openSaveDialog();
      }
      if (event.key === 'Escape') closeRail();
    });

    global.addEventListener('beforeunload', function (event) {
      if (!state.dirty) return undefined;
      event.preventDefault();
      event.returnValue = '';
      return '';
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    cacheDom();
    bind();
    // Before boot: the label is chrome, and it should be right even if the
    // TLF Studio file fails to load and the editor never starts.
    applyLabel();
    boot();
  });
})(window);
