// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

// App shell checks: version in About, Generate SAS tooltip, JSON import goes
// through the review, and Quit TLF Studio's three-button prompt.

const assert = require('assert/strict');
const fs = require('fs');
const path = require('path');
const { screenshot, withApp } = require('./ui/harness');

async function test({ page, temp }) {
  let number = 0;
  async function step(label, run) {
    number += 1;
    try {
      await run();
      console.log(`PASS ${number}. ${label}`);
    } catch (error) {
      process.exitCode = 1;
      console.error(`FAIL ${number}. ${label}: ${error.message}`);
      try { console.error(await screenshot(page, `shell-${number}`)); } catch (_) { /* closed */ }
    }
  }
  const menu = page.locator('#btnFileMenu');
  async function menuItem(action) {
    const item = page.locator(`#fileMenu [data-action="${action}"]`);
    if (!(await item.isVisible())) await menu.click();
    return item;
  }
  const metadataFile = path.join(temp, 'data', 'tlf_metadata.json');

  await step('About shows the version, release date and repository from js/tlf-version.js', async () => {
    const info = await page.evaluate(() => window.TLF_VERSION);
    await page.locator('#btnAbout').click();
    const dialog = page.locator('#aboutDialog');
    await dialog.waitFor();
    assert.equal((await dialog.locator('.about-badge').innerText()).trim(), info.version);
    assert.equal((await dialog.locator('.about-released').innerText()).trim(), 'Released ' + info.released);
    assert.equal(await dialog.locator('.about-repo').getAttribute('href'), info.repository);
    assert.ok(!/OWNER|Build 20/.test(await dialog.innerText()), 'no placeholder or build text');
    await dialog.locator('.about-ok').click();
  });

  await step('Generate SAS explains itself', async () => {
    const title = await page.locator('#btnGenerate').getAttribute('title');
    assert.match(title || '', /generated\//);
  });

  const jsonPath = path.join(temp, 'study.json');
  await step('Import Metadata… opens the review for a .json file; Cancel changes nothing', async () => {
    const document = JSON.parse(fs.readFileSync(metadataFile, 'utf8'));
    document.reports[0].tab_population = 'Changed by the import test';
    fs.writeFileSync(jsonPath, JSON.stringify(document));
    assert.equal((await (await menuItem('import')).innerText()).trim(), 'Import Metadata…');
    await page.keyboard.press('Escape');
    await page.locator('#fileInput').setInputFiles(jsonPath);
    const dialog = page.locator('#importDialog');
    await dialog.waitFor();
    assert.equal((await dialog.locator('h2').innerText()).trim(), 'Import TLF Studio file');
    await dialog.getByRole('button', { name: 'Cancel' }).click();
    await dialog.waitFor({ state: 'hidden' });
    assert.match(await page.locator('#saveState').innerText(), /^saved/i);
  });

  const before = fs.readFileSync(metadataFile);
  await step('Invalid rows are rejected before JSON import review', async () => {
    await page.locator('#fileInput').setInputFiles({
      name: 'invalid-rows.json',
      mimeType: 'application/json',
      buffer: Buffer.from('{"reports":[{"rows":[1]}]}'),
    });
    const toast = page.locator('#toast').filter({ hasText: 'invalid report or row definitions' });
    await toast.waitFor();
    assert.ok(!(await page.locator('#importDialog').isVisible()));
    assert.match(await page.locator('#saveState').innerText(), /^saved/i);
    assert.ok(before.equals(fs.readFileSync(metadataFile)));
  });

  await step('Confirming a .json import marks the file unsaved and writes nothing', async () => {
    await page.locator('#fileInput').setInputFiles([]);
    await page.locator('#fileInput').setInputFiles(jsonPath);
    const dialog = page.locator('#importDialog');
    await dialog.waitFor();
    await dialog.getByRole('button', { name: 'Import' }).click();
    await page.waitForFunction(() => /unsaved/i.test(document.querySelector('#saveState').textContent));
    await page.waitForTimeout(500);
    assert.ok(before.equals(fs.readFileSync(metadataFile)), 'the work folder file is unchanged');
  });

  await step('Quit TLF Studio asks Save and quit / Quit without saving / Cancel', async () => {
    const item = await menuItem('logout');
    assert.equal((await item.innerText()).trim(), 'Quit TLF Studio');
    await item.click();
    const dialog = page.locator('#confirmDialog');
    await dialog.waitFor();
    const labels = (await dialog.locator('.dialog-actions button').allInnerTexts()).map(t => t.trim());
    assert.deepEqual(labels, ['Cancel', 'Quit without saving', 'Save and quit']);
    await dialog.getByRole('button', { name: 'Cancel' }).click();
    await dialog.waitFor({ state: 'hidden' });
    assert.match(await page.locator('#saveState').innerText(), /unsaved/i);
  });

  await step('Quit without saving stops the server and leaves the saved file alone', async () => {
    await (await menuItem('logout')).click();
    const dialog = page.locator('#confirmDialog');
    await dialog.waitFor();
    const closed = page.waitForEvent('close', { timeout: 8000 }).catch(() => null);
    await dialog.getByRole('button', { name: 'Quit without saving' }).click();
    await closed;
    assert.ok(before.equals(fs.readFileSync(metadataFile)), 'the work folder file is unchanged');
  });
}

withApp(test).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
