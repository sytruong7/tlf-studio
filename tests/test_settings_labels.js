// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

// Every setting in the default generation profile has a label and help text
// in js/tlf-generation-settings.js, so a new setting cannot ship without words.

const assert = require('assert/strict');
const path = require('path');
const { execFileSync } = require('child_process');

const root = path.resolve(__dirname, '..');
require(path.join(root, 'js', 'tlf-generation-settings.js'));
const settings = globalThis.TLFGenerationSettings;

const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
const profile = JSON.parse(execFileSync(python, ['-c',
  'import json, sys; sys.path.insert(0, "python"); ' +
  'import tlf_generation_profile as G; print(json.dumps(G.DEFAULT_PROFILE))'],
{ cwd: root, encoding: 'utf8' }));

const missing = [];
const leaves = settings.leafPaths(profile)
  .concat(['run.sasPath', 'run.sasOptions', 'run.mode', 'run.maxJobs', 'run.completionSound']);
for (const leaf of leaves) {
  const field = settings.fieldFor(leaf);
  if (!field || !String(field.label || '').trim() || !String(field.help || '').trim()) missing.push(leaf);
}
assert.deepEqual(missing, [], 'settings without a label or help: ' + missing.join(', '));
const stale = Object.keys(settings.FIELDS).filter(key => !leaves.includes(key));
assert.deepEqual(stale, [], 'FIELDS entries for settings that no longer exist: ' + stale.join(', '));
console.log(`PASS ${leaves.length} settings have a label and help text`);
