// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('assert/strict');
const fs = require('fs');
const path = require('path');
const { screenshot, withApp } = require('./ui/harness');

const PROGRAM = 't_basechar_001.sas';
const BMI = 'Body Mass Index (kg/m^{super 2}) at baseline';

function prepareData(data) {
  const file = path.join(data, 'tlf_metadata.json');
  const metadata = JSON.parse(fs.readFileSync(file, 'utf8'));
  const report = metadata.reports.find(item => item.tab_program_name === PROGRAM);
  assert.ok(report, `Missing ${PROGRAM} in test metadata`);
  assert.ok(report.rows.some(row => row.row_text === BMI), 'Missing BMI row');
  report.titles[1].title_text = '^{unicode 03B1}^nLevel';
  report.footnotes = [{ order: 1, footnote_type: 'footnote', footnote_text: 'p ≤ 0.05^{super a}' }];
  report.tab_span_header = 'Mean ± SD';
  report.rows.find(row => row.row_text !== BMI).row_text = 'Dose (µg)';
  fs.writeFileSync(file, JSON.stringify(metadata));
  fs.writeFileSync(path.join(data, '..', 'protocol.txt'), 'TEST-001\n');
}

async function test({ browser, url }) {
  // The harness waits for its initial page before handing control to the test.
  // Use a fresh page to capture errors from the first navigation onward.
  const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error') errors.push(message.text());
  });

  async function check(label, run) {
    try {
      await run();
      console.log(`PASS ${label}`);
    } catch (error) {
      process.exitCode = 1;
      console.error(`FAIL ${label}: ${error.message}`);
      try {
        console.error(await screenshot(page, `sci-format-${label.replace(/[^\w-]/g, '-')}`));
      } catch (captureError) {
        console.error(captureError.message);
      }
    }
  }

  const toolbar = page.getByRole('toolbar', { name: 'Scientific formatting' });
  const palette = toolbar.locator('.sci-format-symbols');
  const superscript = toolbar.getByRole('button', { name: 'Superscript', exact: true });
  const subscript = toolbar.getByRole('button', { name: 'Subscript', exact: true });
  const reportFields = page.locator('#reportFields');
  const footnote = reportFields.locator('[data-field="footnote_text"]').last();
  const title = reportFields.locator('[data-field="title_text"]').first();
  const span = reportFields.locator('[data-field="tab_span_header"]');
  const rows = page.locator('#rowGridBody input[data-field="row_text"]');

  async function tab(name) {
    await page.locator(`#editorTabs [data-tab="${name}"]`).click();
    await page.locator(`[data-panel="${name}"]`).waitFor();
  }

  async function expand(group) {
    const head = group.locator('.fgroup-head');
    if (await head.getAttribute('aria-expanded') === 'false') await head.click();
  }

  async function commit(field, value) {
    await field.fill(value);
    await field.dispatchEvent('change');
    assert.equal(await field.inputValue(), value);
  }

  async function select(field, start, end = start) {
    await field.focus();
    await field.evaluate((node, range) => node.setSelectionRange(...range), [start, end]);
  }

  async function insert(symbol) {
    await toolbar.getByRole('button', { name: 'Scientific symbols' }).click();
    await toolbar.getByRole('button', { name: `Insert ${symbol}`, exact: true }).click();
  }

  async function assertFocused(field) {
    assert.ok(await field.evaluate(node => node === document.activeElement), 'Expected focus on field');
  }

  try {
    await page.goto(url);
    await page.locator('input[placeholder^="Search reports"]').fill(PROGRAM.replace(/\.sas$/, ''));
    await page.locator(`.rail-item[data-program="${PROGRAM}"]`).click();
    await tab('report');

    await check('Show and hide on eligible fields', async () => {
      await expand(reportFields.locator('[data-group="layout"]'));
      await span.focus();
      await toolbar.waitFor();
      await reportFields.locator('textarea[data-field="tab_box"]').focus();
      await toolbar.waitFor();
      await expand(reportFields.locator('[data-group="identity"]'));
      await reportFields.locator('[data-field="tab_program_name"]').focus();
      await toolbar.waitFor({ state: 'hidden' });
      await expand(reportFields.locator('[data-group="data"]'));
      await span.focus();
      await toolbar.waitFor();
      await reportFields.locator('textarea[data-field="tab_pop"]').focus();
      await toolbar.waitFor({ state: 'hidden' });
      await span.focus();
      await toolbar.waitFor();
      await page.keyboard.press('Escape');
      await toolbar.waitFor({ state: 'hidden' });
    });

    await check('Insert symbol at caret and restore focus', async () => {
      await expand(reportFields.locator('[data-list-group="footnotes"]'));
      await page.getByRole('button', { name: '+ Footnote', exact: true }).click();
      await commit(footnote, 'p  0.05');
      await select(footnote, 2);
      await insert('≤');
      assert.equal(await footnote.inputValue(), 'p ≤ 0.05');
      await assertFocused(footnote);
      await toolbar.waitFor();
      await palette.waitFor({ state: 'hidden' });
    });

    await check('Wrap superscript and subscript selections', async () => {
      await commit(footnote, 'Note a');
      await select(footnote, 5, 6);
      await superscript.click();
      const value = 'Note ^{super a}';
      assert.equal(await footnote.inputValue(), value);
      assert.deepEqual(await footnote.evaluate(node => [node.selectionStart, node.selectionEnd]),
        [value.length, value.length]);
      await expand(reportFields.locator('[data-list-group="titles"]'));
      await commit(title, 'H2O');
      await select(title, 1, 2);
      await subscript.click();
      assert.equal(await title.inputValue(), 'H^{sub 2}O');
    });

    await check('Keyboard shortcuts with an empty selection', async () => {
      await commit(title, 'X');
      await select(title, 1);
      await page.keyboard.press('ControlOrMeta+Shift+=');
      assert.equal(await title.inputValue(), 'X^{super }');
      assert.equal(await title.evaluate(node => node.selectionStart), 'X^{super '.length);
      await page.keyboard.type('b');
      assert.equal(await title.inputValue(), 'X^{super b}');
      await title.dispatchEvent('change');
      await select(title, 'X^{super b}'.length);
      await page.keyboard.press('ControlOrMeta+=');
      assert.equal(await title.inputValue(), 'X^{super b}^{sub }');
      assert.equal(await title.evaluate(node => node.selectionStart), 'X^{super b}^{sub '.length);
    });

    await check('Rows grid and inspector', async () => {
      await tab('rows');
      const order = await rows.evaluateAll((inputs, label) =>
        inputs.find(input => input.value === label)?.dataset.order, BMI);
      assert.ok(order, 'BMI row is visible in the grid');
      const field = rows.and(page.locator(`[data-order="${order}"]`));
      assert.equal(await field.inputValue(), BMI);
      await select(field, BMI.length);
      await toolbar.waitFor();
      await insert('±');
      await rows.first().click();
      assert.equal(await field.inputValue(), BMI + '±');
      await field.click();
      const inspector = page.locator('#inspectorFields');
      await expand(inspector.locator('[data-group="structure"]'));
      await inspector.locator('[data-field="row_text"]').focus();
      await toolbar.waitFor();
      await expand(inspector.locator('[data-group="analysis"]'));
      await inspector.locator('[data-field="row_text"]').focus();
      await toolbar.waitFor();
      await inspector.locator('[data-field="row_where"]').focus();
      await toolbar.waitFor({ state: 'hidden' });
    });

    await check('Tab and Shift+Tab preserve toolbar access', async () => {
      await tab('report');
      await span.focus();
      await toolbar.waitFor();
      await page.keyboard.press('Tab');
      await assertFocused(superscript);
      await page.keyboard.press('Shift+Tab');
      await assertFocused(span);
      await toolbar.waitFor();
    });

    await check('Preview renders scientific markup', async () => {
      await tab('preview');
      const bmi = page.locator('#shellPreview tbody td:first-child').filter({ hasText: 'Body Mass Index' });
      assert.equal(await bmi.locator('sup').textContent(), '2');
      assert.doesNotMatch(await bmi.textContent(), /\^\{super/);
      const note = page.locator('#previewFootnotes .preview-footnote').filter({ hasText: 'Note' });
      assert.equal(await note.locator('sup').textContent(), 'a');
      const greek = page.locator('#previewTitles .preview-title').filter({ hasText: 'α' });
      assert.match(await greek.textContent(), /α/);
      await greek.locator('br').waitFor({ state: 'attached' });
    });

    await check('Generated SAS uses ASCII ODS markup', async () => {
      await tab('sas');
      await page.locator('#btnGenerateThis').click();
      await page.waitForFunction(() => {
        const toast = document.querySelector('#toast');
        return toast.classList.contains('show') && toast.innerText.trim() === 'Generated 1 program';
      }, null, { timeout: 15000 });
      const code = page.locator('#sasCode');
      await page.waitForFunction(() => document.querySelector('#sasCode').innerText.includes('^{unicode 2264}'),
        null, { timeout: 15000 });
      const sas = await code.innerText();
      assert.doesNotMatch(sas, /[^\x00-\x7F]/);
      for (const markup of ['^{unicode 2264}', '^{super a}', '^{unicode 00B1}', '^{unicode 00B5}']) {
        assert.ok(sas.includes(markup), `Generated SAS is missing ${markup}`);
      }
      const spanLine = sas.split('\n').find(line => /\btab_span\s*=.*Mean/i.test(line));
      assert.match(spanLine || '', /\^\{unicode 00B1\}/);
      assert.doesNotMatch(spanLine, /\+\/-/);
    });

    await check('No page or console errors', async () => {
      assert.deepEqual(errors, []);
    });
  } finally {
    await page.close();
  }
}

withApp(test, { prepareData }).catch(error => {
  console.error(`FAIL scientific formatting startup: ${error.message}`);
  process.exitCode = 1;
});
