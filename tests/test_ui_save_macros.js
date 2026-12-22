// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('assert/strict');
const fs = require('fs');
const path = require('path');
const { pathToFileURL } = require('url');
const { screenshot, withApp } = require('./ui/harness');

async function expectToast(page, action, text, kind = '') {
  const toast = page.locator('#toast');
  // Two different saves can legitimately show the same message.
  const previous = await toast.evaluateHandle(element => element.lastChild);
  try {
    await action();
    const result = await page.waitForFunction(({ previous, text, kind }) => {
      const element = document.querySelector('#toast');
      const message = element.innerText;
      return element.lastChild !== previous && !element.hidden &&
        message.includes(text) && (!kind || element.classList.contains(kind)) && message;
    }, { previous, text, kind }, { timeout: 5000 });
    try {
      return await result.jsonValue();
    } finally {
      await result.dispose();
    }
  } finally {
    await previous.dispose();
  }
}

async function test({ browser, page, root, temp, macros }) {
  const dest = fs.mkdtempSync(path.join(temp, 'destination-'));
  const menu = page.locator('#btnFileMenu');
  const item = page.locator('#fileMenu [data-action="save-macros"]');
  const dialog = page.locator('#macroDialog');
  const input = page.locator('#macroPathInput');
  const save = page.locator('#macroSave');
  let activePage = page;

  async function step(number, label, run) {
    try {
      await run();
      console.log(`PASS ${number}. ${label}`);
    } catch (error) {
      process.exitCode = 1;
      console.error(`FAIL ${number}. ${label}: ${error.message}`);
      try {
        console.error(await screenshot(activePage, `save-macros-${number}`));
      } catch (captureError) {
        console.error(captureError.message);
      }
    }
  }

  async function open() {
    if (!(await item.isVisible())) await menu.click();
    await item.click();
    await dialog.waitFor();
  }

  await step(1, 'Menu', async () => {
    await menu.click();
    await item.waitFor();
    assert.equal((await item.innerText()).trim(), 'Save SAS Macros');
    assert.equal(await item.evaluate(el => el.previousElementSibling.innerText.trim()), 'Download TLF Shells');
  });

  await step(2, 'Dialog', async () => {
    await open();
    assert.equal(await dialog.locator('#macroDialogTitle').innerText(), 'Save SAS TLF Macros');
    assert.equal(await dialog.locator('.help-btn').getAttribute('data-help'), 'save-macros');
    assert.equal(await dialog.locator('label[for="macroPathInput"]').innerText(), 'Study Macro Location');
    for (const label of ['Browse', 'Cancel', 'Save Macros']) {
      await dialog.getByRole('button', { name: label, exact: true }).waitFor();
    }
    assert.equal(await input.evaluate(el => document.activeElement === el), true);
  });

  await step(3, 'Cancel and Escape', async () => {
    await input.fill(dest);
    await dialog.locator('[data-close]').click();
    await dialog.waitFor({ state: 'hidden' });
    assert.deepEqual(fs.readdirSync(dest), []);
    await open();
    await input.fill(dest);
    await page.keyboard.press('Escape');
    await dialog.waitFor({ state: 'hidden' });
    assert.deepEqual(fs.readdirSync(dest), []);
  });

  await step(4, 'Empty path', async () => {
    await open();
    await input.fill('');
    await save.click();
    assert.equal(await dialog.isVisible(), true);
  });

  await step(5, 'Browse', async () => {
    await page.route('**/api/pick-folder', route => route.fulfill({ json: { path: dest } }));
    try {
      await page.locator('#macroBrowse').click();
      await page.waitForFunction(expected => document.querySelector('#macroPathInput').value === expected, dest);
    } finally {
      await page.unroute('**/api/pick-folder');
    }
  });

  await step(6, 'Save', async () => {
    const message = await expectToast(page, async () => {
      await save.click();
      await page.locator('#toast .toast-pct').waitFor();
    }, 'Saved 22 SAS macros');
    assert.ok(message.includes(dest), message);
    const names = fs.readdirSync(path.join(root, 'macros')).filter(name => /^m_.*\.sas$/i.test(name)).sort();
    assert.equal(names.length, 22);
    assert.deepEqual(fs.readdirSync(dest).sort(), names);
    for (const name of names) {
      assert.deepEqual(fs.readFileSync(path.join(dest, name)), fs.readFileSync(path.join(root, 'macros', name)), name);
    }
    assert.ok(message.endsWith(' (22 new)'), message);
  });

  await step(7, 'Re-save', async () => {
    await open();
    assert.equal(await input.inputValue(), dest);
    const message = await expectToast(page, () => save.click(), 'Saved 22 SAS macros');
    assert.ok(message.endsWith(' (0 new, 22 replaced)'), message);
  });

  await step(8, 'Destination errors', async () => {
    const archive = path.join(macros, 'archive');
    const readOnly = fs.mkdtempSync(path.join(temp, 'read-only-'));
    const cases = [
      [path.join(temp, 'missing'), `The destination folder ${path.join(temp, 'missing')} does not exist.`],
      [macros, "Choose a destination outside the app's SAS macro folder."],
      [archive, "Choose a destination outside the app's SAS macro folder."],
    ];
    if (process.platform !== 'win32' && process.getuid() !== 0) {
      fs.chmodSync(readOnly, 0o555);
      cases.push([readOnly, 'The destination folder is not writable:']);
    }
    const errors = [];
    try {
      for (const [folder, message] of cases) {
        try {
          await open();
          await input.fill(folder);
          const actual = await expectToast(page, () => save.click(), 'Could not save SAS macros:', 'err');
          assert.ok(actual.includes(message), actual);
        } catch (error) {
          errors.push(`${folder}: ${error.message}`);
        }
      }
      assert.deepEqual(errors, []);
      assert.deepEqual(fs.readdirSync(archive), []);
    } finally {
      fs.chmodSync(readOnly, 0o755);
    }
  });

  await step(9, 'UNC path', async () => {
    let requests = 0;
    await page.route('**/api/save-macros', route => {
      requests++;
      return route.abort();
    });
    try {
      await open();
      await input.fill(String.raw`\\server\share`);
      await save.click();
      const warning = page.locator('#uncPathDialog');
      await warning.waitFor();
      assert.equal(requests, 0);
      await warning.getByRole('button', { name: 'OK', exact: true }).click();
      await warning.waitFor({ state: 'hidden' });
    } finally {
      await page.unroute('**/api/save-macros');
    }
  });

  await step(10, 'Offline', async () => {
    activePage = await browser.newPage();
    activePage.setDefaultTimeout(5000);
    await activePage.goto(pathToFileURL(path.join(root, 'index.html')).href);
    await activePage.locator('#btnFileMenu').click();
    await expectToast(activePage, () => activePage.locator('#fileMenu [data-action="save-macros"]').click(),
      'Connect to the local server to save SAS macros.', 'err');
  });

  await step(11, 'Save already in progress', async () => {
    activePage = page;
    const endpoint = '**/api/save-macros';
    let release;
    const busyChecked = new Promise(resolve => { release = resolve; });
    let requests = 0;
    const delaySave = async route => {
      requests++;
      await Promise.all([busyChecked, new Promise(resolve => setTimeout(resolve, 1500))]);
      await route.continue();
    };
    await page.route(endpoint, delaySave);
    try {
      await open();
      await input.fill(dest);
      await save.click();
      await dialog.waitFor({ state: 'hidden' });
      await page.locator('#toast .toast-pct').waitFor();
      await expectToast(page, async () => {
        await menu.click();
        await item.click();
      }, 'SAS macros are still being saved.', 'busy');
      assert.equal(await dialog.isVisible(), false);
      await expectToast(page, release, 'Saved 22 SAS macros');
      assert.equal(requests, 1);
    } finally {
      release();
      await page.unroute(endpoint, delaySave);
    }
  });
}

withApp(test).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
