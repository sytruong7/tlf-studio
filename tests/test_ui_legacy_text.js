// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('assert/strict');
const fs = require('fs');
const path = require('path');
const { withApp, screenshot } = require('./ui/harness');

const reports = ['t_ae_soc_001', 't_lab_shift_001', 't_demog_001'];
const tabs = ['Report', 'Rows', 'Analysis', 'Preview', 'Sas'];
const legacy = /(?<![A-Za-z0-9_%&])_*jm_|%jm_(?!sum_|fig_)/i;

async function scan(locator, label) {
  const values = await locator.evaluate(root => {
    const selector = 'input, textarea, select, [placeholder], [title], [aria-label]';
    const elements = [root, ...root.querySelectorAll(selector)];
    const result = [root.innerText];
    for (const element of elements) {
      if (!element.getClientRects().length || getComputedStyle(element).visibility !== 'visible') continue;
      if (element.matches('input, textarea, select')) result.push(element.value);
      for (const attribute of ['placeholder', 'title', 'aria-label']) {
        result.push(element.getAttribute(attribute));
      }
    }
    return result.filter(Boolean);
  });
  const hits = new Set();
  for (const value of values) {
    const match = legacy.exec(value);
    if (match) {
      const context = value.slice(Math.max(0, match.index - 30), match.index + 32);
      hits.add(`${match[0]} in ${JSON.stringify(context)}`);
    }
  }
  if (hits.size) throw new Error(`${label}: ${[...hits].join(' | ')}`);
}

async function test({ page }) {
  async function check(label, run) {
    try {
      await run();
      console.log(`PASS ${label}`);
    } catch (error) {
      process.exitCode = 1;
      console.error(`FAIL ${label}: ${error.message}`);
      try {
        console.error(await screenshot(page, `legacy-text-${label.replace(/[^\w-]/g, '-')}`));
      } catch (captureError) {
        console.error(captureError.message);
      }
    }
  }

  const toast = page.locator('#toast');
  await check('On-load conversion', async () => {
    const saveState = await page.locator('.save-state').textContent();
    assert.equal(saveState.trim().toLowerCase(), 'unsaved changes');
    await toast.waitFor();
    const message = await toast.innerText();
    assert.ok(message.includes('legacy jm_ names'), message);
    assert.ok(message.includes('Save to write that to the file'), message);
  });
  // The migration notice is expected to mention the old name. Scan the
  // report tabs after the notice closes.
  await toast.waitFor({ state: 'hidden' });

  const protocol = 'DEMO-999-123';
  const navLabel = page.locator('#navLabel');
  const navLabelInput = page.locator('#navLabelInput');
  await navLabel.click();
  await navLabelInput.fill(protocol);
  await navLabelInput.press('Enter');
  assert.equal(await navLabel.innerText(), protocol);

  const search = page.locator('input[placeholder^="Search reports"]');
  for (const report of reports) {
    const row = page.locator(`.rail-item[data-program="${report}.sas"]`);
    await search.fill(report);
    await row.click();
    for (const tab of tabs) {
      await check(`${report} ${tab}`, async () => {
        const button = page.locator(`#tab${tab}`);
        await button.click();
        const panel = page.locator('#' + await button.getAttribute('aria-controls'));
        await panel.waitFor();
        if (tab === 'Report') {
          const layout = panel.locator('[data-group="layout"] .fgroup-head');
          if (await layout.getAttribute('aria-expanded') === 'false') await layout.click();
        }
        if (tab === 'Sas') {
          const previous = await toast.evaluateHandle(element => element.lastChild);
          try {
            await page.locator('#btnGenerateThis').click();
            const result = await page.waitForFunction(oldNode => {
              const element = document.querySelector('#toast');
              const message = element.innerText;
              if (element.hidden || element.lastChild === oldNode) return false;
              const error = element.classList.contains('err');
              return (error || /^Generated \d+ programs?$/.test(message)) && { message, error };
            }, previous, { timeout: 15000 });
            try {
              const { error, message } = await result.jsonValue();
              assert.equal(error, false, message);
              assert.equal(message, 'Generated 1 program');
            } finally {
              await result.dispose();
            }
          } finally {
            await previous.dispose();
          }
          await scan(toast, `${report} generation toast`);
          await scan(page.locator('#issueList'), `${report} validation`);
          await page.waitForFunction(() => {
            return document.querySelector('#sasCode').innerText.trim();
          }, null, { timeout: 15000 });
        }
        await scan(page.locator('body'), tab);
      });
    }
  }

  await check('Generation Settings', async () => {
    await page.locator('#btnFileMenu').click();
    await page.locator('#fileMenu [data-action="generation-profile"]').click();
    const dialog = page.locator('#genSettingsDialog');
    await dialog.waitFor();
    const tabs = dialog.locator('#genSettingsTabs [role="tab"]');
    await tabs.first().waitFor();
    for (const section of await tabs.all()) {
      await section.click();
      await scan(dialog, await section.innerText());
    }
  });
}

function prepareData(dataDir) {
  const file = path.join(dataDir, 'tlf_metadata.json');
  const metadata = JSON.parse(fs.readFileSync(file, 'utf8'));
  metadata.reports[0].tab_breakvar = 'jm_aval_label';
  fs.writeFileSync(file, JSON.stringify(metadata, null, 2) + '\n', 'utf8');
}

withApp(test, { prepareData }).catch(error => {
  console.error(`FAIL Test 3 startup: ${error.message}`);
  process.exitCode = 1;
});
