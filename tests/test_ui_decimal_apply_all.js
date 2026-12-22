// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { withApp } = require('./ui/harness');

const table = 't_ae_soc_pt_001.sas';
const uniqueTable = 't_decimal_unique.sas';
const mixedTable = 't_decimal_mixed.sas';
const firstLabel = 'Number of participants with at least one TEAE';

function prepareData(data) {
  const file = path.join(data, 'tlf_metadata.json');
  const metadata = JSON.parse(fs.readFileSync(file, 'utf8'));
  const report = metadata.reports.find(item => item.tab_program_name === table);
  const summary = metadata.reports.find(item => item.tab_program_name === 't_aesi_dur_001.sas');
  assert.equal(report.rows.length, 6);
  assert.ok(report.rows.every(row => row.row_summary === 'count'));
  const mixed = {
    ...report,
    tab_number: '',
    tab_program_name: mixedTable,
    rows: report.rows.map((row, index) => ({
      ...row,
      row_decimal: index < 3 ? 1 : '1',
      row_summary: index === 5 ? 'Count' : 'count',
    })),
  };
  report.rows.forEach((row, index) => { row.row_decimal = index % 2 ? null : ''; });
  report.rows.push({ ...summary.rows.find(row => row.row_summary === 'summ'), order: 7,
    row_decimal: null });

  const unique = {
    ...report,
    tab_number: 'Table 9.10.02.121',
    tab_program_name: uniqueTable,
    rows: report.rows.map((row, index) => ({ ...row, row_decimal: index === 0 ? null : index })),
  };
  metadata.reports = [report, unique, mixed];
  fs.writeFileSync(file, JSON.stringify(metadata));
}

async function test({ page }) {
  const dialog = page.locator('#confirmDialog');
  const decimals = page.locator('#rowGridBody input[data-field="row_decimal"]');
  const decimal = order => page.locator(`#rowGridBody tr[data-order="${order}"] input[data-field="row_decimal"]`);
  const rowFilter = page.locator('#rowFilter');
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.locator('#editorTabs [data-tab="rows"]').click();

  async function edit(input, value) {
    const oldGridCell = await decimal(1).elementHandle();
    await input.fill(value);
    await input.press('Tab');
    return oldGridCell;
  }

  async function choose(choice, oldGridCell) {
    await dialog.waitFor();
    assert.equal(await dialog.locator('h2').textContent(), 'Apply to the whole table?');
    if (choice === 'Escape') await page.keyboard.press(choice);
    else await dialog.getByRole('button', { name: choice, exact: true }).click();
    await page.waitForFunction(cell => !cell.isConnected, oldGridCell);
    assert.equal(await dialog.isVisible(), false);
  }

  async function values() {
    return decimals.evaluateAll(inputs => inputs.map(input => input.value));
  }

  await rowFilter.fill(firstLabel);
  assert.equal(await decimals.count(), 1);
  const oldGridCell = await edit(decimal(1), '3');
  await dialog.waitFor();
  assert.match(await dialog.locator('#confirmBody').textContent(),
    /from blank \(default 1\) to 3 on the 5 other count rows in Table 9\.10\.02\.21/);
  await choose('Apply to all', oldGridCell);
  await rowFilter.fill('');
  assert.deepEqual(await values(), ['3', '3', '3', '3', '3', '3', '']);
  assert.equal(await page.locator('#saveState').textContent(), 'unsaved changes');
  console.log('PASS Apply to all includes filtered-out count rows and excludes the summary row');

  for (const [value, choice] of [['2', 'This cell only'], ['2', 'Escape'], ['1', 'Cancel']]) {
    if (choice !== 'This cell only') {
      // Restore the row to 3 first so it has matching rows for the next prompt.
      const previousGridCell = await edit(decimal(1), '3');
      await page.waitForFunction(cell => !cell.isConnected, previousGridCell);
    }
    await choose(choice, await edit(decimal(1), value));
    assert.deepEqual(await values(), [value, '3', '3', '3', '3', '3', '']);
    console.log('PASS ' + choice + ' commits only the edited cell');
  }

  await decimal(1).fill('01');
  await decimal(1).press('Tab');
  assert.equal(await dialog.isVisible(), false);
  console.log('PASS Retyping an equivalent decimal does not prompt');

  const restored = await edit(decimal(1), '3');
  await page.waitForFunction(cell => !cell.isConnected, restored);
  await page.locator('#rowGridBody tr[data-order="1"] .c-order').click();
  const inspector = page.locator('#inspectorFields input[data-field="row_decimal"]');
  await choose('Apply to all', await edit(inspector, '4'));
  assert.deepEqual(await values(), ['4', '4', '4', '4', '4', '4', '']);
  console.log('PASS Row options applies the decimal to matching rows');

  await page.locator('#reportFilter').fill(uniqueTable);
  await page.locator(`.rail-item[data-program="${uniqueTable}"]`).click();
  assert.deepEqual(await values(), ['', '1', '2', '3', '4', '5', '6']);
  const uniqueGridCell = await edit(decimal(1), '2');
  await page.waitForFunction(cell => !cell.isConnected, uniqueGridCell);
  assert.equal(await dialog.isVisible(), false);
  assert.deepEqual(await values(), ['2', '1', '2', '3', '4', '5', '6']);
  console.log('PASS A unique old value is edited without prompting');

  await page.locator('#reportFilter').fill(mixedTable);
  await page.locator(`.rail-item[data-program="${mixedTable}"]`).click();
  const mixedGridCell = await edit(decimal(1), '3');
  await dialog.waitFor();
  assert.match(await dialog.locator('#confirmBody').textContent(), /5 other count rows in this table/);
  await choose('Apply to all', mixedGridCell);
  assert.deepEqual(await values(), ['3', '3', '3', '3', '3', '3']);
  assert.deepEqual(errors, []);
  console.log('PASS Numeric and string decimals and mixed-case summary types match in an unnumbered table');
}

withApp(test, { prepareData, pageOptions: { viewport: { width: 1400, height: 860 } } }).catch(error => {
  console.error('FAIL Decimal places apply to all: ' + error.message);
  process.exitCode = 1;
});
