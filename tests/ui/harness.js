// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const fs = require('fs');
const http = require('http');
const net = require('net');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');
const { chromium } = require('playwright');
const root = path.resolve(__dirname, '../..');

async function freePort() {
  const server = net.createServer();
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  const port = server.address().port;
  await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
  return port;
}

function ready(url) {
  return new Promise(resolve => {
    const request = http.get(url, response => {
      response.resume();
      resolve(response.statusCode === 200);
    });
    request.on('error', () => resolve(false));
    request.setTimeout(1000, () => request.destroy());
  });
}

async function withApp(run, { prepareData, pageOptions, initScript } = {}) {
  const temp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'tlf-ui-')));
  let server, stopped, browser;
  let serverOutput = '';
  try {
    const data = path.join(temp, 'data');
    fs.mkdirSync(data);
    for (const name of fs.readdirSync(path.join(root, 'data'))) {
      if (name.endsWith('.json') || name === 'tlf_bootstrap.js') {
        fs.copyFileSync(path.join(root, 'data', name), path.join(data, name));
      }
    }
    if (prepareData) await prepareData(data);
    // Reproduce the contents and layout without risking writes to the repo.
    const content = path.join(temp, 'content');
    const macros = path.join(content, 'macros');
    fs.mkdirSync(path.join(macros, 'archive'), { recursive: true });
    fs.symlinkSync(path.join(root, 'templates'), path.join(content, 'templates'), 'junction');
    for (const name of fs.readdirSync(path.join(root, 'macros'))) {
      if (/^m_.*\.sas$/i.test(name)) {
        fs.copyFileSync(path.join(root, 'macros', name), path.join(macros, name));
      }
    }
    const port = await freePort();
    const url = `http://127.0.0.1:${port}/`;
    const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
    server = spawn(python, ['tlf_studio.py', '--no-open', '--port', String(port)], {
      cwd: root,
      env: { ...process.env, TLF_STUDIO_HOME: temp, TLF_STUDIO_CONTENT: content },
    });
    stopped = new Promise(resolve => server.once('close', resolve));
    let spawnError;
    server.once('error', error => { spawnError = error; });
    for (const stream of [server.stdout, server.stderr]) {
      stream.on('data', chunk => { serverOutput = (serverOutput + chunk).slice(-8000); });
    }
    const deadline = Date.now() + 15000;
    while (!(await ready(url))) {
      if (spawnError) throw spawnError;
      if (server.exitCode !== null || Date.now() > deadline) {
        throw new Error(`TLF Studio did not start.\n${serverOutput}`);
      }
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    // Playwright 1.46 defaults to an old headless mode removed from Chrome.
    browser = await chromium.launch({
      channel: 'chrome',
      ignoreDefaultArgs: ['--headless=old'],
      args: ['--headless=new'],
    });
    const page = await browser.newPage(pageOptions || {});
    if (initScript) await page.addInitScript(initScript);
    page.setDefaultTimeout(5000);
    await page.goto(url);
    await page.locator('#appFrame').waitFor();
    await run({ browser, page, root, temp, macros, url });
  } finally {
    try {
      if (browser) await browser.close();
    } finally {
      if (server) {
        server.kill();
        await stopped;
      }
      fs.rmSync(temp, { recursive: true, force: true });
    }
  }
}

async function screenshot(page, name) {
  const output = path.join(root, 'test-results', name + '.png');
  fs.mkdirSync(path.dirname(output), { recursive: true });
  await page.screenshot({ path: output, timeout: 5000 });
  return output;
}

module.exports = { withApp, screenshot };
