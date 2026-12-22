// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { withApp } = require('./ui/harness');

const PROGRAM = 't_ae_soc_pt_001.sas';
const TABLE = 'Table 9.10.02.21';
const BAD_LABEL = 'Unrenderable preview row';
const cases = [
  { name: 'non-array analyses', edit: report => { report.analysis_spec.analyses = {}; } },
  { name: 'non-array denominators and output rows', edit: report => {
    report.analysis_spec.denominators = {};
    report.analysis_spec.output_mapping.rows = {};
  } },
  { name: 'negative indentation', edit: report => { report.rows[0].row_indent = -1; } },
  { name: 'one row fails to render', edit: report => { report.rows[0].row_text = BAD_LABEL; }, throws: true },
  { name: 'gapped order values', edit: report => {
    report.rows.forEach((row, index) => { row.order = (index + 1) * 10; });
  } },
  { name: 'zero-based order values', edit: report => {
    report.rows.forEach((row, index) => { row.order = index; });
  } },
  { name: 'unchecked row with a gapped order', edit: report => {
    report.rows.forEach((row, index) => { row.order = (index + 1) * 10; });
    report.rows.reverse();
  }, uncheck: true },
];

const startupCases = [
  { name: 'non-array treatment levels', edit: report => { report.analysis_spec.treatment.levels = {}; },
    check: async page => {
      await editorTab(page, 'preview').click();
      assert.equal(await page.locator('#shellPreview tbody tr').count(), 6);
      assert.ok((await page.locator('#summaryLines').textContent()).includes(PROGRAM));
    } },
  { name: 'non-array preprocessing', edit: report => { report.analysis_spec.preprocessing = {}; },
    check: async (page, baselineSections) => {
      await editorTab(page, 'analysis').click();
      assert.equal(await page.locator('#analysisSpecView .spec-section').count(), baselineSections);
    } },
  { name: 'non-array titles', edit: report => { report.titles = {}; } },
  { name: 'non-array derived variables', edit: report => { report.analysis_spec.derived_variables = {}; } },
];

function caseProgram(index) {
  return 't_preview_body_' + (index + 1) + '.sas';
}

function prepareData(data) {
  const file = path.join(data, 'tlf_metadata.json');
  const document = JSON.parse(fs.readFileSync(file, 'utf8'));
  const source = document.reports.find(report => report.tab_program_name === PROGRAM);
  assert.ok(source, 'Missing Table 9.10.02.21');
  assert.equal(source.rows.length, 6);
  document.reports = [source, ...[...cases, ...startupCases].map(({ edit }, index) => {
    const report = JSON.parse(JSON.stringify(source));
    report.tab_number = 'Table 9.10.02.' + (121 + index);
    report.tab_program_name = caseProgram(index);
    edit(report);
    return report;
  })];
  fs.writeFileSync(file, JSON.stringify(document));
}

function initScript() {
  Object.defineProperty(window, 'TLFSciFormat', {
    configurable: true,
    set(api) {
      const render = api.render;
      api.render = function (element, value) {
        if (value === 'Unrenderable preview row') throw new Error('injected preview error');
        return render.call(this, element, value);
      };
      Object.defineProperty(window, 'TLFSciFormat', { value: api, writable: true, configurable: true });
    },
  });
}

function editorTab(page, name) {
  return page.locator('#editorTabs [data-tab="' + name + '"]');
}

async function test({ browser, page, url }) {
  const errors = [];
  const reported = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error' && message.text().includes('injected preview error')) {
      reported.push(message.text());
    }
  });
  const tab = name => editorTab(page, name);
  const rows = page.locator('#shellPreview tbody tr');
  await tab('preview').click();

  for (const [index, scenario] of cases.entries()) {
    const program = caseProgram(index);
    errors.length = 0;
    reported.length = 0;
    try {
      await page.locator('#reportFilter').fill(program);
      await page.locator('.rail-item[data-program="' + program + '"]').click();
      if (scenario.uncheck) {
        await tab('rows').click();
        await page.locator('#rowGridBody tr[data-order="20"] .row-select').uncheck();
        await tab('preview').click();
      }
      assert.equal(await rows.count(), scenario.uncheck ? 5 : 6);
      assert.match((await rows.allTextContents()).join(' '), /xx \(xx\.x\)/);
      assert.ok((await page.locator('#summaryLines').textContent()).includes(program),
        'Summary shows the selected report');
      if (scenario.throws) {
        assert.equal(await rows.locator('td.rail-empty').textContent(),
          'Row 1 could not be previewed: injected preview error');
        assert.equal(await rows.filter({ has: page.locator('td.cell') }).count(), 5);
        assert.ok(reported.length > 0, 'The renderer reports the error to the console');
      } else {
        assert.equal(await rows.locator('td.rail-empty').count(), 0);
      }
      if (scenario.uncheck) {
        const labels = await rows.locator('td:first-child').allTextContents();
        assert.ok(!labels.some(label => label.trim() === 'System organ Class'));
      }
      assert.deepEqual(errors, [], 'Preview has no uncaught errors');
      console.log('PASS Preview body with ' + scenario.name);
    } catch (error) {
      process.exitCode = 1;
      console.error('FAIL Preview body with ' + scenario.name + ': ' + error.message);
      if (errors.length) console.error(errors.join('\n'));
    }
  }

  await page.locator('#reportFilter').fill(PROGRAM);
  await page.locator('.rail-item[data-program="' + PROGRAM + '"]').click();
  await tab('analysis').click();
  const baselineSections = await page.locator('#analysisSpecView .spec-section').count();
  assert.ok(baselineSections > 0);
  for (const [index, scenario] of startupCases.entries()) {
    const startupPage = await browser.newPage();
    const startupErrors = [];
    startupPage.setDefaultTimeout(5000);
    startupPage.on('pageerror', error => startupErrors.push(error.message));
    try {
      await startupPage.route('**/api/state', async route => {
        const response = await route.fetch();
        const payload = await response.json();
        const program = caseProgram(cases.length + index);
        const report = payload.metadata.reports.find(report => report.tab_program_name === program);
        report.tab_number = TABLE;
        report.tab_program_name = PROGRAM;
        payload.metadata.reports = [report];
        await route.fulfill({ response, json: payload });
      });
      await startupPage.goto(url);
      await startupPage.locator('#appFrame').waitFor();
      const railItem = startupPage.locator('.rail-item[data-program="' + PROGRAM + '"]');
      await railItem.waitFor();
      assert.equal(await railItem.locator('.rail-number').textContent(), TABLE);
      if (scenario.check) await scenario.check(startupPage, baselineSections);
      assert.deepEqual(startupErrors, []);
      console.log('PASS ' + scenario.name);
    } catch (error) {
      process.exitCode = 1;
      console.error('FAIL ' + scenario.name + ': ' + error.message);
      if (startupErrors.length) console.error(startupErrors.join('\n'));
    } finally {
      await startupPage.close();
    }
  }

  const editor = page.getByRole('textbox', { name: 'Canonical JSON', exact: true });
  const originalSpec = JSON.parse(await editor.inputValue());
  await editor.fill(JSON.stringify({ ...originalSpec, analyses: {} }));
  await page.locator('#analysisSpecView').getByRole('button', { name: 'Apply', exact: true }).click();
  try {
    const message = page.locator('#analysisSpecView .spec-message');
    assert.equal(await message.textContent(), 'analyses must be a list.');
    await tab('preview').click();
    await tab('analysis').click();
    assert.deepEqual(JSON.parse(await editor.inputValue()), originalSpec);
    console.log('PASS Canonical JSON rejects non-array analyses');
  } catch (error) {
    process.exitCode = 1;
    console.error('FAIL Canonical JSON rejects non-array analyses: ' + error.message);
  }
}

withApp(test, { prepareData, initScript, pageOptions: { viewport: { width: 1400, height: 860 } } })
  .catch(error => {
    console.error('FAIL Preview body startup: ' + error.message);
    process.exitCode = 1;
  });
