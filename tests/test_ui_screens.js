// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

// Navigator, Rows, History, Analysis Spec, Settings, dialog names, theme and
// contrast (fix plan files 04 to 07).

const assert = require('assert/strict');
const fs = require('fs');
const path = require('path');
const { screenshot, withApp } = require('./ui/harness');

function luminance([r, g, b]) {
  const c = [r, g, b].map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; });
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
function ratio(a, b) {
  const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m);
  return (x + 0.05) / (y + 0.05);
}

async function contrastOf(page, selector) {
  return page.evaluate(selector => {
    const node = document.querySelector(selector);
    if (!node) return null;
    const parse = value => (value.match(/[\d.]+/g) || []).map(Number);
    const fg = parse(getComputedStyle(node).color);
    let el = node, bg = null;
    while (el) {
      const c = parse(getComputedStyle(el).backgroundColor);
      if (c.length >= 3 && (c.length === 3 || c[3] > 0.5)) { bg = c.slice(0, 3); break; }
      el = el.parentElement;
    }
    return { fg: fg.slice(0, 3), bg: bg || [255, 255, 255] };
  }, selector);
}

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
      try { console.error(await screenshot(page, `screens-${number}`)); } catch (_) { /* ignore */ }
    }
  }
  const schema = JSON.parse(fs.readFileSync(path.join(temp, 'data', 'tlf_schema.json'), 'utf8'));
  const tab = name => page.locator(`[role="tab"][data-tab="${name}"]`).click();

  await step('Reports without a shell template are grouped last under "No shell template"', async () => {
    await page.locator('#groupBy').selectOption('shell');
    const names = await page.locator('.rail-group-name').allInnerTexts();
    assert.ok(!names.includes('Attributes and Metadata'));
    if (names.includes('No shell template')) {
      assert.equal(names[names.length - 1], 'No shell template');
      const title = await page.locator('.rail-group', { hasText: 'No shell template' }).getAttribute('title');
      assert.match(title || '', /Shell template field is empty/);
    }
  });

  await step('Duplicate names the copy <program>_copy.sas, then _copy2.sas', async () => {
    await tab('report');
    const field = page.locator('#panelReport [data-field="tab_program_name"]');
    const original = (await field.inputValue()).replace(/\.sas$/i, '');
    await page.locator('#btnDuplicateReport').click();
    assert.equal(await field.inputValue(), original + '_copy.sas');
    await page.locator('#btnDuplicateReport').click();
    const second = await field.inputValue();
    assert.match(second, /^[A-Za-z_][A-Za-z0-9_]*\.sas$/);
    assert.equal(second, original + '_copy2.sas');
  });

  await step('Rows shows the default columns in the schema order', async () => {
    await tab('rows');
    const labels = (await page.locator('#rowGridHead th').evaluateAll(
      cells => cells.map(cell => cell.textContent.trim()))).filter(Boolean);
    const byKey = Object.fromEntries(schema.row_fields.map(f => [f.key, f.label]));
    const expected = schema.row_default_columns.map(key => byKey[key]);
    const shown = labels.filter(label => expected.includes(label));
    assert.deepEqual(shown, expected);
  });

  await step('History says edits stay in the window until Save, and names the real file', async () => {
    await tab('history');
    const note = await page.locator('#historySaveNote').innerText();
    assert.match(note, /stay in this window until you Save/);
    assert.ok(note.includes(path.join(temp, 'data', 'tlf_metadata.json')), note);
    assert.ok(!/writes straight to/.test(note));
  });

  await step('Analysis Spec inputs and the Canonical JSON editor have accessible names', async () => {
    await tab('analysis');
    const unnamed = await page.evaluate(() => Array.from(
      document.querySelectorAll('#panelAnalysis input, #panelAnalysis textarea'))
      .filter(node => !node.getAttribute('aria-label') && !node.getAttribute('aria-labelledby') &&
        !(node.id && document.querySelector(`label[for="${node.id}"]`)))
      .map(node => node.outerHTML.slice(0, 80)));
    assert.deepEqual(unnamed, []);
    const editor = page.locator('#panelAnalysis textarea.spec-editor').last();
    const heading = await editor.getAttribute('aria-labelledby');
    assert.equal((await page.locator('#' + heading).innerText()).trim(), 'Canonical JSON');
  });

  await step('Settings fields have readable labels, help text and their key', async () => {
    await page.locator('#btnFileMenu').click();
    await page.locator('#fileMenu [data-action="generation-profile"]').click();
    const dialog = page.locator('#genSettingsDialog');
    await dialog.waitFor();
    const report = await page.evaluate(() => {
      const out = { titleCased: [], noHelp: [] };
      document.querySelectorAll('#genSettingsDialog .field[data-path]').forEach(field => {
        const path = field.getAttribute('data-path');
        if (path === 'summary.relabel') return;
        const label = field.querySelector('label');
        if (!label) return;
        const key = path.split('.').pop();
        const titled = key.replace(/_/g, ' ').replace(/\b\w/g, l => l.toUpperCase());
        if (label.textContent.trim() === titled && /_|[a-z]{3,}[A-Z]/.test(key)) out.titleCased.push(path);
        if (!field.querySelector('.field-help')) out.noHelp.push(path);
      });
      return out;
    });
    assert.deepEqual(report.titleCased, []);
    assert.deepEqual(report.noHelp, []);
    await page.locator('#btnGenSettingsClose').click();
  });

  await step('Every dialog has an accessible name', async () => {
    const unnamed = await page.evaluate(() => Array.from(document.querySelectorAll('dialog'))
      .filter(d => {
        const ids = (d.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean);
        const text = ids.map(id => (document.getElementById(id) || {}).textContent || '').join(' ').trim();
        return !text && !d.getAttribute('aria-label');
      }).map(d => d.id));
    assert.deepEqual(unnamed, []);
  });

  await step('Theme follows the OS by default, and the menu choice sticks', async () => {
    await page.emulateMedia({ colorScheme: 'dark' });
    assert.equal(await page.evaluate(() => window.TLFTheme.get()), 'system');
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'dark');
    await page.emulateMedia({ colorScheme: 'light' });
    await page.waitForFunction(() => document.documentElement.dataset.theme === 'light');
    await page.locator('#btnFileMenu').click();
    await page.locator('#fileMenu [data-theme-choice="dark"]').click();
    assert.equal(await page.evaluate(() => document.documentElement.dataset.theme), 'dark');
    await page.reload();
    await page.locator('#appFrame').waitFor();
    assert.equal(await page.evaluate(() => document.documentElement.dataset.theme), 'dark');
    await page.locator('#btnFileMenu').click();
    assert.equal(await page.locator('#fileMenu [data-theme-choice="dark"]').getAttribute('aria-checked'), 'true');
    await page.locator('#fileMenu [data-theme-choice="system"]').click();
  });

  for (const theme of ['light', 'dark']) {
    await step(`Select All, Delete and × reach 4.5:1 contrast (${theme})`, async () => {
      await page.evaluate(theme => document.documentElement.setAttribute('data-theme', theme), theme);
      await tab('report');
      const results = {};
      for (const selector of ['#btnSelectAll', '#btnDeleteReport', '#panelReport .btn-danger']) {
        const c = await contrastOf(page, selector);
        if (c) results[selector] = Number(ratio(c.fg, c.bg).toFixed(2));
      }
      const low = Object.entries(results).filter(([, value]) => value < 4.5);
      assert.deepEqual(low, [], JSON.stringify(results));
    });
  }
}

withApp(test).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
