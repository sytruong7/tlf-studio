/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
/* ===========================================================================
 * TLF Studio — server client
 *
 * TLF Studio has two modes, and this module is the seam between them.
 *
 *   connected  — `python tlf_studio.py` is running. Saving writes
 *                the TLF Studio file to disk and commits it to Git. This is
 *                the primary way to use the tool.
 *
 *   standalone — index.html was opened straight off disk, or served by a
 *                plain static server. Everything still loads and everything
 *                is still editable; Save downloads the file instead of
 *                writing it, and there is no version history.
 *
 * The mode is detected once, at startup, by asking for /api/state. Nothing
 * else in the app branches on it — callers use the same methods either way and
 * read `TLFApi.connected` when they need to say so in the interface.
 * ========================================================================= */
(function (global) {
  'use strict';

  var DATA_FILES = {
    metadata: 'data/tlf_metadata.json',
    schema: 'data/tlf_schema.json',
    templates: 'data/tlf_templates.json',
    projects: 'data/tlf_projects.json'
  };

  var api = {
    connected: false,
    git: null,
    gitSetup: null,
    server: null,
    serverError: '',
    lastError: ''
  };

  function clone(value) { return JSON.parse(JSON.stringify(value)); }

  var TOKEN = (function () {
    var meta = document.querySelector('meta[name="tlf-token"]');
    return meta ? (meta.getAttribute('content') || '') : '';
  })();

  function makeError(status, payload) {
    payload = payload || {};
    var error = new Error(payload.error || ('Request failed (' + status + ')'));
    error.status = status;
    error.reason = payload.reason || '';
    error.errors = payload.errors || [];
    error.payload = payload;
    return error;
  }

  function runJob(path, body, onProgress) {
    return request(path, {
      method: 'POST', body: Object.assign({}, body, { async: true })
    }).then(function (start) {
      if (!start.jobId) {
        onProgress(1, 1);
        return start;
      }
      onProgress(0, start.total || 0);
      return new Promise(function (resolve, reject) {
        function poll() {
          request('/api/job?id=' + encodeURIComponent(start.jobId)).then(function (job) {
            if (job.state === 'done' || job.state === 'error') {
              if (job.status >= 400 || job.state === 'error') {
                reject(makeError(job.status || 500, job.result));
              } else {
                onProgress(job.done, job.total, job.label, job.running || [],
                  job.estimates || {}, true);
                resolve(job.result);
              }
            } else {
              onProgress(job.done, job.total, job.label, job.running || [],
                job.estimates || {});
              global.setTimeout(poll, 250);
            }
          }).catch(function (error) {
            // A missing job is a polling error, not an old-server start 404.
            error.jobPoll = true;
            reject(error);
          });
        }
        global.setTimeout(poll, 250);
      });
    });
  }

  function request(path, options) {
    var settings = options || {};
    var init = {
      method: settings.method || 'GET',
      cache: 'no-store',
      headers: { 'Content-Type': 'application/json', 'X-TLF-Token': TOKEN }
    };
    if (settings.body !== undefined) init.body = JSON.stringify(settings.body);

    return fetch(path, init).then(function (response) {
      return response.json()
        .catch(function () {
          throw new Error('The server sent a reply TLF Studio could not read.');
        })
        .then(function (payload) {
          // A 409 from /api/save is a real answer, not a failure — the caller
          // needs the conflict details to offer "overwrite".
          if (!response.ok && !(response.status === 409 && payload.conflict)) {
            throw makeError(response.status, payload);
          }
          return payload;
        });
    });
  }

  api.generationProfile = function () {
    return request('/api/generation-profile');
  };

  api.saveGenerationProfile = function (profile) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Saving generation settings needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/generation-profile', { method: 'POST', body: { profile: profile } });
  };

  api.runSettings = function () {
    return request('/api/run-settings');
  };

  api.saveRunSettings = function (settings) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Saving Run SAS settings needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/run-settings', { method: 'POST', body: { settings: settings } });
  };

  api.refreshSpec = function (reportName) {
    return request('/api/refresh-spec?report=' + encodeURIComponent(reportName));
  };

  // -- startup -------------------------------------------------------------

  /**
   * Load everything the editor needs, and decide which mode we are in.
   *
   * The connected path is one round trip; the standalone path falls back to
   * the JSON files, and then to data/tlf_bootstrap.js when even those cannot
   * be fetched (which is what happens over file://).
   */
  api.load = function () {
    return request('/api/state')
      .then(function (payload) {
        api.connected = true;
        api.serverError = '';
        api.git = payload.git || null;
        api.gitSetup = payload.gitSetup || null;
        api.server = payload.server || null;
        return {
          connected: true,
          server: payload.server || null,
          metadata: payload.metadata,
          schema: payload.schema,
          templates: payload.templates,
          projects: payload.projects,
          history: payload.history || [],
          git: payload.git || {},
          gitSetup: payload.gitSetup || null,
          protocol: payload.protocol || '',
          studies: payload.studies || null,
          userProfile: payload.userProfile || {
            configured: false,
            name: '',
            email: ''
          },
          currentSelection: payload.currentSelection || null
        };
      })
      .catch(function (error) {
        api.connected = false;
        api.lastError = error.message || String(error);
        api.serverError = error.status >= 500 ? (error.message || '') : '';
        return loadStandalone();
      });
  };

  function loadStandalone() {
    return Promise.all([
      loadFile(DATA_FILES.metadata, 'metadata'),
      loadFile(DATA_FILES.schema, 'schema'),
      loadFile(DATA_FILES.templates, 'templates'),
      loadFile(DATA_FILES.projects, 'projects').catch(function () {
        return { projects: [{ id: 'default', label: 'Default project' }] };
      })
    ]).then(function (results) {
      return {
        connected: false,
        metadata: results[0],
        schema: results[1],
        templates: results[2],
        projects: results[3],
        history: [],
        git: { available: false, installed: null },
        protocol: '',
        studies: null,
        userProfile: { configured: false, name: '', email: '' },
        currentSelection: null,
        // Standalone cannot see the machine, so it cannot claim Git is
        // missing — that would be a guess dressed up as a diagnosis.
        gitSetup: null
      };
    });
  }

  function loadFile(path, key) {
    return fetch(path, { cache: 'no-cache' })
      .then(function (response) {
        if (!response.ok) throw new Error(response.status + ' ' + path);
        return response.json();
      })
      .catch(function (error) {
        var boot = global.TLF_BOOTSTRAP;
        if (boot && boot[key]) return clone(boot[key]);
        throw error;
      });
  }

  // -- writing -------------------------------------------------------------

  /**
   * Save the TLF Studio file.
   *
   * Connected: writes to disk and commits, returning the new version and the
   * refreshed history. Standalone: resolves with {saved:false} and leaves the
   * caller to offer a download, because pretending a download is a save is how
   * people lose work.
   */
  api.save = function (metadata, description, baseSha, force) {
    if (!api.connected) {
      return Promise.resolve({ ok: true, saved: false, offline: true });
    }
    return request('/api/save', {
      method: 'POST',
      body: {
        metadata: metadata,
        description: description || '',
        baseSha: baseSha || '',
        force: !!force
      }
    });
  };

  api.history = function (limit) {
    if (!api.connected) {
      return Promise.resolve({ ok: true, commits: [], hasRepo: false });
    }
    return request('/api/history?limit=' + encodeURIComponent(limit || 100));
  };

  api.version = function (sha) {
    return request('/api/version?sha=' + encodeURIComponent(sha));
  };

  api.diff = function (older, newer) {
    return request('/api/diff?older=' + encodeURIComponent(older) +
      (newer ? '&newer=' + encodeURIComponent(newer) : ''));
  };

  api.restore = function (sha, description) {
    return request('/api/restore', {
      method: 'POST',
      body: { sha: sha, description: description || '' }
    });
  };

  api.generate = function (selector, protocolNumber, onProgress) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Generating needs the server. Run: python tlf_studio.py'));
    }
    var body = { report: selector || '', protocolNumber: protocolNumber || '' };
    return onProgress ? runJob('/api/generate', body, onProgress)
      : request('/api/generate', { method: 'POST', body: body });
  };

  api.adamDatasets = function (folder) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Loading ADaM datasets needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/adam-datasets', { method: 'POST', body: { folder: folder } });
  };

  api.adamImport = function (folder, datasets, metadata, onProgress) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Importing ADaM metadata needs the server. Run: python tlf_studio.py'));
    }
    return runJob('/api/adam-import', {
      folder: folder, datasets: datasets, metadata: metadata
    }, onProgress || function () {});
  };

  api.programFolderFiles = function (folder) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Reading a program folder needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/program-folder-files', {
      method: 'POST', body: { folder: folder }
    });
  };

  api.pickFolder = function (initial) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Choosing a program folder needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/pick-folder', {
      method: 'POST',
      body: { initial: initial || '' }
    });
  };

  api.runPrograms = function (folder, programs, onProgress, options) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Running SAS programs needs the server. Run: python tlf_studio.py'));
    }
    var body = { folder: folder, programs: programs };
    if (options) {
      if (options.regenerate !== undefined) body.regenerate = options.regenerate;
      if (options.protocolNumber !== undefined) body.protocolNumber = options.protocolNumber;
    }
    return runJob('/api/run-programs', body,
      onProgress || function () {});
  };

  api.saveMacros = function (folder, onProgress) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Saving SAS macros needs the server. Run: python tlf_studio.py'));
    }
    return runJob('/api/save-macros', { folder: folder }, onProgress || function () {});
  };

  api.generateToFolder = function (folder, programs, protocolNumber, onProgress, study) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Saving SAS programs needs the server. Run: python tlf_studio.py'));
    }
    var body = {
      folder: folder,
      programs: programs,
      protocolNumber: protocolNumber || ''
    };
    if (study !== undefined) body.study = study;
    return onProgress ? runJob('/api/generate-to-folder', body, onProgress)
      : request('/api/generate-to-folder', { method: 'POST', body: body });
  };

  api.programsBundle = function (programs, protocolNumber, onProgress) {
    if (!api.connected) {
      var error = new Error('Download SAS Programs needs the server. Run: ' +
        'python tlf_studio.py');
      error.status = 0;
      return Promise.reject(error);
    }
    var body = {
        programs: programs || [],
        protocolNumber: protocolNumber || '',
        includeSupport: true
      };
    return onProgress ? runJob('/api/programs-bundle', body, onProgress)
      : request('/api/programs-bundle', { method: 'POST', body: body });
  };

  api.downloadRtf = function (program, folder) {
    if (!api.connected) {
      return Promise.reject(new Error('Download Output needs the TLF Studio server.'));
    }
    return request('/api/rtf', { method: 'POST', body: { program: program, folder: folder } });
  };

  api.downloadToc = function (payload) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Download TOC needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/toc', {
      method: 'POST',
      body: payload || {}
    });
  };

  api.refreshToc = function (fileName, base64Content) {
    if (!api.connected) return Promise.reject(new Error('Refresh TOC needs the TLF Studio server.'));
    return request('/api/toc-refresh', {
      method: 'POST', body: { fileName: fileName, content: base64Content }
    });
  };

  api.downloadTlfShells = function (payload) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Download TLF Shells needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/tlf-shells', {
      method: 'POST',
      body: payload || {}
    });
  };

  api.qcTemplate = function (payload) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'QC Against Template needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/qc-template', {
      method: 'POST',
      body: payload || {}
    });
  };

  /** A generated program's text. Falls back to fetching the file directly. */
  api.sas = function (fileName) {
    if (api.connected) {
      return request('/api/sas?file=' + encodeURIComponent(fileName));
    }
    return fetch('generated/' + fileName, { cache: 'no-cache' })
      .then(function (response) {
        if (!response.ok) throw new Error(String(response.status));
        return response.text();
      })
      .then(function (text) {
        return { ok: true, fileName: fileName, content: text };
      });
  };

  /** A support/template SAS program's text. */
  api.supportSas = function (fileName) {
    return fetch('templates/' + encodeURIComponent(fileName), { cache: 'no-cache' })
      .then(function (response) {
        if (!response.ok) throw new Error(String(response.status));
        return response.text();
      })
      .then(function (text) {
        return { ok: true, fileName: fileName, content: text };
      });
  };

  /**
   * Ask the server to install Git.
   *
   * Only ever called from the Install Git button. The server refuses to run
   * anything without this request, so nothing here is a background action.
   * A "pending" reply (Apple's installer is open) comes back with ok:false
   * and HTTP 200, which the caller reads as "keep checking".
   */
  api.installGit = function () {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Installing Git needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/git/install', { method: 'POST', body: {} });
  };

  api.rememberGitPreference = function (choice) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Remembering this choice needs the TLF Studio server.'));
    }
    return request('/api/git/preference', {
      method: 'POST',
      body: { choice: choice }
    });
  };

  api.shutdown = function () {
    if (!api.connected) {
      return Promise.reject(new Error('TLF Studio is not connected to a server.'));
    }
    return request('/api/shutdown', { method: 'POST', body: {} });
  };

  api.logStart = function (task, summary, fields) {
    if (!api.connected) return Promise.resolve('');
    return request('/api/log', {
      method: 'POST',
      body: {
        task: task || 'client-task',
        event: 'start',
        summary: summary || task || 'client task',
        fields: fields || {}
      }
    }).then(function (payload) {
      return (payload && payload.id) || '';
    }).catch(function () {
      return '';
    });
  };

  api.logEnd = function (id, ok, counts, problems) {
    if (!api.connected || !id) return Promise.resolve(false);
    return request('/api/log', {
      method: 'POST',
      body: {
        event: 'end',
        id: id,
        ok: ok !== false,
        counts: counts || {},
        problems: problems || []
      }
    }).then(function () {
      return true;
    }).catch(function () {
      return false;
    });
  };

  /** Re-read server state — used to poll for an install finishing elsewhere. */
  api.refreshState = function () {
    return request('/api/state').then(function (payload) {
      api.git = payload.git || api.git;
      api.gitSetup = payload.gitSetup || api.gitSetup;
      return payload;
    });
  };

  api.setAuthor = function (name, email) {
    return request('/api/author', {
      method: 'POST',
      body: { name: name, email: email }
    });
  };

  api.setActiveStudy = function (name) {
    if (!api.connected) {
      return Promise.reject(new Error(
        'Switching studies needs the server. Run: python tlf_studio.py'));
    }
    return request('/api/active-study', {
      method: 'POST', body: { name: name }
    });
  };

  api.setProtocol = function (protocol) {
    if (!api.connected) {
      return Promise.resolve({ ok: true, protocol: protocol || '' });
    }
    return request('/api/protocol', {
      method: 'POST',
      body: { protocol: protocol || '' }
    });
  };

  api.setCurrentSelection = function (selection) {
    if (!api.connected) {
      return Promise.resolve({ ok: true, saved: false });
    }
    return request('/api/current-selection', {
      method: 'POST',
      body: selection || {}
    });
  };

  global.TLFApi = api;
})(window);
