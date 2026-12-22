// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';
/*
 * Retake every screenshot in user_manual/img/ the same way each time.
 *
 *   npm install            (once, for Playwright)
 *   node tools/capture_manual_screenshots.js            all shots
 *   node tools/capture_manual_screenshots.js tab-sas    only the named shots
 *
 * The app runs from a temporary work folder (tests/ui/harness.js), with a
 * neutral User Profile and Protocol Number, the light theme, a 1440 x 900
 * window and a device scale factor of 2. Each entry in SHOTS is one image:
 * its file name, how to get there, and what to photograph (a selector, or a
 * function returning a clip rectangle in CSS pixels). Add a screenshot by
 * adding one line. Then rebuild the manual: python user_manual/source/build.py
 */
const fs = require('fs');
const path = require('path');
const { withApp } = require('../tests/ui/harness');

const OUT = path.resolve(__dirname, '..', 'user_manual', 'img');
const NAME = 'Jane Doe';
const EMAIL = 'jane.doe@example.com';
const PROTOCOL = 'DEMO-2026-001';
const REPORT = 't_ae_soc_001';

async function openReport(page, program = REPORT) {
  await page.keyboard.press('Escape');
  await page.locator('#reportFilter').fill(program);
  await page.locator(`.rail-item[data-program="${program}.sas"]`).first().click();
  await page.locator('#reportFilter').fill('');
  await page.mouse.move(1, 1);
}

async function tab(page, name) {
  await page.locator(`#editorTabs [data-tab="${name}"]`).click();
  await page.waitForTimeout(300);
}

async function dialog(page, opener, id) {
  await opener(page);
  await page.locator(`#${id}[open]`).waitFor();
  await page.waitForTimeout(200);
}

const menu = item => async page => {
  await page.locator('#btnFileMenu').click();
  await page.locator(`#fileMenu [data-action="${item}"]`).click();
};

function below(selector, height) {
  return async page => {
    const box = await page.locator(selector).boundingBox();
    return { x: box.x, y: box.y, width: box.width, height: Math.min(height, box.height) };
  };
}

function around(selector, pad, height) {
  return async page => {
    const box = await page.locator(selector).boundingBox();
    return { x: Math.max(0, box.x - pad), y: Math.max(0, box.y - pad),
             width: box.width + pad * 2, height: height || box.height + pad * 2 };
  };
}

// [file name, how to get there, selector or clip function]
const SHOTS = [
  ['topbar.png', async p => openReport(p), 'body > nav'],
  ['rail.png', async p => openReport(p), '#navRail'],
  ['workhead.png', async p => openReport(p), 'header.work-head'],
  ['tabs.png', async p => { await openReport(p); await tab(p, 'report'); }, '.tab-row'],
  ['ctxrail.png', async p => { await openReport(p); await tab(p, 'report'); }, '#contextRail'],
  ['tab-preview.png', async p => { await openReport(p); await tab(p, 'preview'); }, below('#panelPreview', 383)],
  ['tab-report.png', async p => { await openReport(p); await tab(p, 'report'); }, below('#panelReport', 620)],
  ['tab-rows.png', async p => { await openReport(p); await tab(p, 'rows'); }, below('#panelRows', 263)],
  ['inspector.png', async p => {
    await openReport(p); await tab(p, 'rows');
    await p.locator('#panelRows tbody tr').first().click();
    await p.locator('#inspectorCard').waitFor();
  }, below('#inspectorCard', 500)],
  ['tab-analysis.png', async p => { await openReport(p); await tab(p, 'analysis'); }, below('#panelAnalysis', 640)],
  ['tab-sas.png', async p => {
    await openReport(p); await tab(p, 'sas');
    await p.locator('#sasCode').filter({ hasText: '%' }).waitFor({ timeout: 15000 });
  }, below('#panelSas', 620)],
  ['tab-history.png', async p => { await openReport(p); await tab(p, 'history'); }, below('#panelHistory', 700)],
  ['preview-meta.png', async p => {
    await openReport(p, 't_ae_pt_sev_001_grp'); await tab(p, 'preview');
    const cell = p.locator('#shellPreview tbody tr').first().locator('td').first();
    await cell.scrollIntoViewIfNeeded();
    const box = await cell.boundingBox();
    await p.mouse.move(box.x + 20, box.y + box.height / 2);
    await p.locator('.meta-pop').waitFor({ state: 'visible' });
    await p.waitForTimeout(100);
  }, async p => {
    const cell = await p.locator('#shellPreview thead').boundingBox();
    const pop = await p.locator('.meta-pop').boundingBox();
    const x = cell.x;
    return { x, y: cell.y, width: Math.min(957, 1440 - x), height: Math.min(534, pop.y + pop.height + 8 - cell.y) };
  }],
  ['sci-toolbar.png', async p => {
    await openReport(p); await tab(p, 'report');
    await p.locator('.line-row input[type="text"], .line-row textarea').first().focus();
    await p.locator('.sci-format-toolbar').waitFor({ state: 'visible' });
    await p.locator('.sci-format-toolbar button', { hasText: 'Symbols' }).click();
    await p.waitForTimeout(150);
  }, async p => {
    const row = await p.locator('.line-row').first().boundingBox();
    const bar = await p.locator('.sci-format-toolbar').boundingBox();
    return { x: row.x - 12, y: row.y - 10, width: row.width + 24, height: bar.y + bar.height + 16 - (row.y - 10) };
  }],
  ['filemenu.png', async p => {
    await p.locator('#btnFileMenu').click();
    await p.locator('#fileMenu').waitFor({ state: 'visible' });
  }, '#fileMenu'],
  ['dlg-save.png', async p => {
    await openReport(p); await tab(p, 'report');
    const title = p.locator('.line-row input[type="text"], .line-row textarea').first();
    await title.fill((await title.inputValue()) + ' (Safety Population)');
    await title.blur();
    await p.keyboard.press('Control+s');
    await p.locator('#saveDialog[open]').waitFor();
  }, '#saveDialog'],
  ['dlg-author.png', async p => dialog(p, menu('author'), 'authorDialog'), '#authorDialog'],
  ['dlg-macros.png', async p => dialog(p, menu('save-macros'), 'macroDialog'), '#macroDialog'],
  ['dlg-about.png', async p => dialog(p, q => q.locator('#btnAbout').click(), 'aboutDialog'), '#aboutDialog'],
];

async function main() {
  const only = new Set(process.argv.slice(2).map(n => n.replace(/\.png$/, '') + '.png'));
  const shots = SHOTS.filter(([file]) => !only.size || only.has(file));
  await withApp(async ({ page, url }) => {
    for (const [file, prepare, target] of shots) {
      await page.goto(url);
      await page.locator('#appFrame').waitFor();
      await page.locator('.rail-item').first().waitFor();
      await prepare(page);
      const output = path.join(OUT, file);
      if (typeof target === 'function') {
        await page.screenshot({ path: output, clip: await target(page), animations: 'disabled', caret: 'hide' });
      } else {
        await page.locator(target).screenshot({ path: output, animations: 'disabled', caret: 'hide' });
      }
      console.log('wrote', path.relative(process.cwd(), output));
    }
  }, {
    pageOptions: { viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2, colorScheme: 'light' },
    initScript: () => { try { localStorage.setItem('tlf-theme', 'light'); } catch (e) {} },
    prepareData: async data => {
      const work = path.dirname(data);
      fs.writeFileSync(path.join(work, 'user-name.txt'), `${NAME}\n${EMAIL}\n`);
      fs.writeFileSync(path.join(work, 'protocol.txt'), `${PROTOCOL}\n`);
    },
  });
}

main().catch(error => { console.error(error); process.exit(1); });
