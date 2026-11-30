/* SPDX-License-Identifier: Apache-2.0
 * Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc. */
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const dataResponse = { ok: true, status: 200, json: async () => ({}) };

async function main() {
  const serverFailure = {
    ok: false,
    status: 500,
    json: async () => ({ ok: false, error: 'FileNotFoundError: x' })
  };
  let stateResponse = serverFailure;
  const window = {};
  const source = fs.readFileSync(path.join(__dirname, '../js/tlf-api.js'), 'utf8');
  vm.runInNewContext(source, {
    window,
    document: { querySelector: () => null },
    fetch: async (url) => {
      if (url !== '/api/state') return dataResponse;
      if (!stateResponse) throw new TypeError('Failed to fetch');
      return stateResponse;
    }
  });
  const api = window.TLFApi;

  const fallback = await api.load();
  assert.equal(fallback.connected, false);
  assert.equal(api.connected, false);
  assert.match(api.serverError || '', /FileNotFoundError: x/);

  stateResponse = {
    ok: false,
    status: 404,
    json: async () => { throw new SyntaxError('Not JSON'); }
  };
  await api.load();
  assert.equal(api.connected, false);
  assert.equal(api.serverError, '');

  stateResponse = null;
  await api.load();
  assert.equal(api.connected, false);
  assert.equal(api.serverError, '');

  stateResponse = serverFailure;
  await api.load();
  stateResponse = dataResponse;
  await api.load();
  assert.equal(api.connected, true);
  assert.equal(api.serverError, '');
  console.log('API load tests passed.');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
