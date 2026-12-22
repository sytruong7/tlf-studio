// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

// Preview metadata popups: hover any preview element to see the metadata
// that drives it; each popup row has a View button (on the left) that opens
// the owning tab and highlights that field.

const assert = require('assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { screenshot, withApp } = require('./ui/harness');

const REPORT = 't_ae_pt_sev_001_grp.sas';   // Table 9.10.02.10, SOC_PT shell
const ZERO_ORDER_REPORT = 't_preview_zero_order.sas';

async function test({ page }) {
  await page.setViewportSize({ width: 1400, height: 820 });

  async function check(label, run) {
    try {
      await run();
      console.log(`PASS ${label}`);
    } catch (error) {
      process.exitCode = 1;
      console.error(`FAIL ${label}: ${error.message}`);
      try {
        console.error(await screenshot(page, `preview-meta-${label.replace(/[^\w-]/g, '-')}`));
      } catch (captureError) {
        console.error(captureError.message);
      }
    }
  }

  const pop = page.locator('.meta-pop');
  const toast = page.locator('#toast');

  async function openPreview() {
    await page.mouse.move(2, 2);
    await page.locator('#editorTabs [data-tab="preview"]').click();
    await page.locator('#shellPreview tbody tr').first().waitFor();
    await pop.waitFor({ state: 'hidden' }).catch(() => {});
  }

  // Rest the real mouse on a preview node (no Playwright auto-scroll, which
  // would fire a scroll event and close the popup).
  async function hover(locator) {
    await locator.scrollIntoViewIfNeeded();
    await page.mouse.move(2, 2);
    await page.waitForTimeout(300);
    const box = await locator.boundingBox();
    assert.ok(box, 'preview node has no box');
    await page.mouse.move(box.x + Math.min(20, box.width / 2), box.y + box.height / 2);
    await pop.waitFor({ state: 'visible' });
    await page.waitForTimeout(50);
  }

  async function popupFields() {
    return pop.locator('.meta-field').allInnerTexts();
  }

  async function geometry(locator) {
    return locator.evaluate(node => {
      const pop = document.querySelector('.meta-pop');
      const a = node.getBoundingClientRect();
      const p = pop.getBoundingClientRect();
      return {
        anchor: { top: a.top, bottom: a.bottom, left: a.left, right: a.right },
        pop: { top: p.top, bottom: p.bottom, left: p.left, right: p.right },
        vw: window.innerWidth, vh: window.innerHeight,
        anchored: node.classList.contains('is-meta-anchor'),
      };
    });
  }

  // -- open the report ------------------------------------------------------
  await page.locator('input[placeholder^="Search reports"]').fill('t_ae_pt_sev_001_grp');
  await page.locator(`.rail-item[data-program="${REPORT}"]`).click();
  await openPreview();

  const titles = page.locator('#previewTitles .has-meta');
  const headCells = page.locator('#shellPreview thead th.has-meta');
  const body = page.locator('#shellPreview tbody tr');
  const footnote = page.locator('#previewFootnotes .has-meta').first();

  // -- every kind of preview element has a popup with the right fields ------
  const expectations = [
    ['title line', () => titles.first(), ['titles[1].title_text', 'titles[1].title_align']],
    ['population title', () => titles.nth(1), ['titles[2].title_text', 'tab_pop', 'population']],
    ['box header', () => headCells.first(), ['tab_box', 'tab_event_count_yn']],
    ['treatment column', () => headCells.nth(1), ['tab_trtn', 'tab_trt', 'treatment.levels']],
    ['total column', () => headCells.last(), ['tab_total_trt', 'tab_total_trtlab', 'treatment.total']],
    ['row label', () => body.nth(1).locator('td').first(),
      ['row 2 · row_text', 'row 2 · row_var', 'row 2 · row_where', 'analyses[AN_102]']],
    ['value cell', () => body.nth(1).locator('td').nth(1),
      ['row 2 · row_pct', 'row 2 · row_bign_where', 'denominators[DEN_001]', 'display_rules']],
    ['total cell', () => body.nth(1).locator('td').last(), ['tab_total_trt']],
    ['footnote placeholder', () => footnote, ['footnotes']],
  ];
  for (const [label, node, fields] of expectations) {
    await check(`popup on ${label}`, async () => {
      await hover(node());
      const shown = await popupFields();
      for (const field of fields) {
        assert.ok(shown.includes(field), `${field} missing from [${shown.join(', ')}]`);
      }
    });
  }

  // -- placement: below the item, toward the right, item stays visible ------
  for (const [label, node] of [
    ['row label', () => body.nth(1).locator('td').first()],
    ['last row cell', () => body.last().locator('td').nth(2)],
    ['title line', () => titles.first()],
  ]) {
    await check(`placement for ${label}`, async () => {
      await hover(node());
      const g = await geometry(node());
      assert.ok(g.pop.top >= g.anchor.bottom - 0.5,
        `popup top ${g.pop.top} is above item bottom ${g.anchor.bottom}`);
      assert.ok(g.pop.left >= Math.min(g.anchor.left, g.vw - (g.pop.right - g.pop.left) - 8) - 0.5,
        'popup starts left of the item');
      assert.ok(g.pop.left >= g.anchor.left || g.pop.right >= g.vw - 9,
        'popup is not toward the right');
      assert.ok(g.anchor.top >= 0 && g.anchor.bottom <= g.vh, 'hovered item scrolled out of view');
      assert.ok(g.pop.bottom <= g.vh + 0.5 && g.pop.right <= g.vw + 0.5, 'popup is off screen');
      assert.ok(g.anchored, 'hovered item is not highlighted while its popup is open');
    });
  }

  await check('resizing closes the popup', async () => {
    await hover(titles.first());
    try {
      await page.setViewportSize({ width: 900, height: 600 });
      await page.waitForTimeout(300);
      assert.ok(!(await pop.isVisible()), 'popup stayed open after resize');
      assert.equal(await titles.first().getAttribute('aria-expanded'), 'false');
    } finally {
      await page.setViewportSize({ width: 1400, height: 820 });
    }
  });

  // -- popup rows: View first, hover highlight --------------------------------
  await check('View button is on the left of each row', async () => {
    await hover(body.nth(1).locator('td').first());
    const firsts = await pop.locator('.meta-line').evaluateAll(lines =>
      lines.map(line => line.firstElementChild.classList.contains('meta-view')));
    assert.ok(firsts.length > 1 && firsts.every(Boolean), JSON.stringify(firsts));
  });

  await check('popup row under the mouse is highlighted', async () => {
    await hover(body.nth(1).locator('td').first());
    const lines = pop.locator('.meta-line');
    const target = await lines.nth(2).boundingBox();
    await page.mouse.move(target.x + target.width - 20, target.y + target.height / 2, { steps: 12 });
    await page.waitForTimeout(150);
    const colors = await lines.evaluateAll(all => all.map(l => getComputedStyle(l).backgroundColor));
    const clear = 'rgba(0, 0, 0, 0)';
    assert.notEqual(colors[2], clear, 'hovered row has no highlight');
    assert.ok(colors.filter((c, i) => i !== 2).every(c => c === clear),
      'other rows are highlighted too: ' + colors.join(' | '));
    assert.ok(await pop.isVisible(), 'popup closed while moving into it');
  });

  await check('moving across cells to the popup keeps it', async () => {
    const anchor = body.nth(0).locator('td').first();
    await hover(anchor);
    const first = await pop.locator('.meta-field').first().innerText();
    const view = await pop.locator('.meta-view').last().boundingBox();
    await page.mouse.move(view.x + 5, view.y + 5, { steps: 30 });
    await page.waitForTimeout(450);
    assert.ok(await pop.isVisible(), 'popup closed on the way');
    assert.equal(await pop.locator('.meta-field').first().innerText(), first, 'popup switched to another item');
  });

  await check('Escape closes the popup', async () => {
    await hover(titles.first());
    await page.keyboard.press('Escape');
    await titles.first().focus();
    await page.keyboard.press('Escape');
    await pop.waitFor({ state: 'hidden' });
  });

  await check('keyboard focus opens the popup', async () => {
    await page.mouse.move(2, 2);
    await headCells.first().focus();
    await pop.waitFor({ state: 'visible' });
    assert.ok((await popupFields()).includes('tab_box'));
    await page.keyboard.press('Escape');
  });

  await check('keyboard can enter, navigate and leave the popup', async () => {
    const cell = body.nth(1).locator('td.cell').first();
    const views = pop.locator('.meta-view');
    await cell.focus();
    await pop.waitFor();
    assert.equal(await cell.getAttribute('aria-haspopup'), 'dialog');
    assert.equal(await cell.getAttribute('aria-expanded'), 'true');
    assert.ok(await pop.getAttribute('id'));
    assert.equal(await cell.getAttribute('aria-controls'), await pop.getAttribute('id'));
    assert.equal(await pop.getAttribute('role'), 'dialog');
    assert.equal(await pop.getAttribute('aria-modal'), 'false');
    await page.keyboard.press('Enter');
    assert.ok(await views.first().evaluate(button => button === document.activeElement));
    await page.keyboard.press('ArrowDown');
    assert.ok(await views.nth(1).evaluate(button => button === document.activeElement));
    await page.keyboard.press('ArrowUp');
    assert.ok(await views.first().evaluate(button => button === document.activeElement));
    await page.keyboard.press('Escape');
    await pop.waitFor({ state: 'hidden' });
    assert.ok(await cell.evaluate(node => node === document.activeElement));
    assert.equal(await cell.getAttribute('aria-expanded'), 'false');

    await page.keyboard.press('ArrowDown');
    assert.ok(await views.first().evaluate(button => button === document.activeElement));
    await views.last().focus();
    await page.keyboard.press('Tab');
    await pop.waitFor({ state: 'hidden' });
    assert.ok(await cell.evaluate(node => node === document.activeElement));

    await page.keyboard.press('Enter');
    await page.keyboard.press('Enter');
    const decimal = page.locator('#rowGridBody tr[data-order="2"] [data-field="row_decimal"]');
    await decimal.waitFor();
    assert.ok(await decimal.evaluate(input => input === document.activeElement));
  });

  // -- drill-down: specific targets ------------------------------------------
  async function view(node, field) {
    await openPreview();
    await hover(node());
    const line = pop.locator('.meta-line').filter({
      has: page.locator('.meta-field', { hasText: new RegExp('^' + field.replace(/[[\]().*+?^$|\\]/g, '\\$&') + '$') }),
    }).first();
    await line.locator('.meta-view').click();
    await page.waitForTimeout(150);
  }
  async function activeTab() {
    return page.locator('#editorTabs .seg-btn.is-on').getAttribute('data-tab');
  }

  const drills = [
    ['title -> Report titles line', () => titles.first(), 'titles[1].title_text', 'report',
      '#reportFields .line-row[data-list="titles"][data-index="0"] input.meta-flash[data-field="title_text"]'],
    ['box -> Report tab_box', () => headCells.first(), 'tab_box', 'report',
      '#reportFields .meta-flash [data-field="tab_box"]'],
    ['total column -> Report tab_total_trt', () => headCells.last(), 'tab_total_trt', 'report',
      '#reportFields .meta-flash [data-field="tab_total_trt"]'],
    ['population -> Analysis Spec Population', () => titles.nth(1), 'population', 'analysis',
      '#analysisSpecView [data-spec-section="Population"].meta-flash'],
    ['row label -> Rows row_where', () => body.nth(1).locator('td').first(), 'row 2 · row_where', 'rows',
      '#rowGridBody tr[data-order="2"] td.meta-flash [data-field="row_where"]'],
    ['row label -> Rows row_block (hidden column)', () => body.nth(1).locator('td').first(), 'row 2 · row_block', 'rows',
      '#rowGridBody tr[data-order="2"] td.meta-flash [data-field="row_block"]'],
    ['row label -> Analysis Spec AN_102', () => body.nth(1).locator('td').first(), 'analyses[AN_102]', 'analysis',
      '#analysisSpecView [data-spec-section="Analyses"] [data-spec-id="AN_102"].meta-flash'],
    ['cell -> Analysis Spec DEN_001', () => body.nth(1).locator('td').nth(1), 'denominators[DEN_001]', 'analysis',
      '#analysisSpecView [data-spec-section="Denominators"] [data-spec-id="DEN_001"].meta-flash'],
    ['treatment -> Analysis Spec Treatment', () => headCells.nth(1), 'treatment.levels', 'analysis',
      '#analysisSpecView [data-spec-section="Treatment"].meta-flash'],
    ['footnote -> Report footnotes', () => footnote, 'footnotes', 'report',
      '#reportFields [data-list-group="footnotes"].meta-flash'],
  ];
  for (const [label, node, field, tab, selector] of drills) {
    await check(`View ${label}`, async () => {
      await view(node, field);
      assert.equal(await activeTab(), tab);
      const target = page.locator(selector).first();
      await target.waitFor({ timeout: 2000 });
      if (tab === 'analysis') {
        assert.ok(await target.evaluate(element => element === document.activeElement));
      }
      if (field === 'footnotes') {
        assert.ok(await target.evaluate(element => element.contains(document.activeElement)));
      }
      // The jump scrolls smoothly; wait for the field to settle on screen.
      await page.waitForFunction(element => {
        const box = element.getBoundingClientRect();
        return box.top >= 0 && box.bottom <= window.innerHeight;
      }, await target.elementHandle(), { timeout: 2500 });
    });
  }
  // Leave the rows grid as it was.
  await page.locator('#editorTabs [data-tab="rows"]').click();
  if (await page.locator('#showAllColumns').isChecked()) await page.locator('#showAllColumns').uncheck();

  // -- drill-down: every View in every popup lands somewhere ------------------
  await check('every View in every popup reaches its field', async () => {
    await openPreview();
    const entries = await page.evaluate(() => {
      const nodes = Array.from(document.querySelectorAll('.preview-page .has-meta'));
      const seen = new Set();
      const out = [];
      nodes.forEach((node, n) => (node._meta || []).forEach((entry, e) => {
        const key = [entry.tab, entry.label || entry.field, entry.section || '', entry.specId || '',
          entry.list || '', entry.index === undefined ? '' : entry.index].join('|');
        if (seen.has(key)) return;
        seen.add(key);
        out.push({ n, e, key });
      }));
      return out;
    });
    assert.ok(entries.length > 20, `only ${entries.length} entries`);
    const failures = [];
    for (const { n, e, key } of entries) {
      await openPreview();
      await hover(page.locator('.preview-page .has-meta').nth(n));
      await pop.locator('.meta-line').nth(e).locator('.meta-view').click();
      await page.waitForTimeout(120);
      const flashed = await page.locator('.tab-panel.is-on .meta-flash').count();
      const missing = await toast.isVisible() &&
        (await toast.innerText()).includes('is not shown');
      if (!flashed || missing) failures.push(key);
    }
    await page.locator('#editorTabs [data-tab="rows"]').click();
    if (await page.locator('#showAllColumns').isChecked()) await page.locator('#showAllColumns').uncheck();
    assert.deepEqual(failures, [], `View found nothing for:\n  ${failures.join('\n  ')}`);
  });

  await check('Decimal places lead the Rows options and drive the Preview and Analysis Spec', async () => {
    await page.locator('#editorTabs [data-tab="rows"]').click();
    const firstRow = page.locator('#rowGridBody tr[data-order="1"]');
    await firstRow.locator('.c-order').click();
    const headers = await page.locator('#rowGridHead th').allTextContents();
    const decimalColumn = headers.indexOf('Decimal places');
    assert.ok(decimalColumn > 0, 'Decimal places is in the default grid');
    assert.equal(headers[decimalColumn - 1], 'Row label');

    const group = page.locator('#inspectorFields .fgroup').first();
    assert.match(await group.locator('.fgroup-head').textContent(), /Decimal places/);
    const input = group.locator('input[data-field="row_decimal"]');
    await input.waitFor();
    const oldInput = await input.elementHandle();
    await input.fill('2');
    await input.press('Tab');
    await page.locator('#confirmDialog').getByRole('button', { name: 'This cell only', exact: true }).click();
    await page.waitForFunction(control => !control.isConnected, oldInput);

    const countCell = () => body.locator('td.cell.has-meta').first();
    await openPreview();
    assert.equal(await countCell().innerText(), 'xx (xx.xx)');
    await hover(countCell());
    assert.equal((await popupFields())[0], 'row 1 · row_decimal');
    assert.equal(await pop.locator('.meta-value').first().innerText(), '2');
    await page.keyboard.press('Escape');

    await view(countCell, 'row 1 · row_decimal');
    assert.equal(await activeTab(), 'rows');
    await firstRow.locator('td.meta-flash [data-field="row_decimal"]').waitFor();
    await page.locator('#editorTabs [data-tab="analysis"]').click();
    const firstSection = page.locator('#analysisSpecView [data-spec-section]').first();
    assert.equal(await firstSection.getAttribute('data-spec-section'), 'Display Rules');
    assert.match(await firstSection.innerText(), /percent decimals per row/);

    await page.locator('#editorTabs [data-tab="rows"]').click();
    await input.fill('');
    await input.press('Tab');
    await openPreview();
    assert.equal(await countCell().innerText(), 'xx (xx.x)');
    await hover(countCell());
    assert.equal(await pop.locator('.meta-value').first().innerText(), '1 (default)');
    await page.keyboard.press('Escape');
  });

  await check('View focuses the exact footnote input and moves the caret to the end', async () => {
    const program = 'f_dispo_line_001.sas';
    await page.locator('input[placeholder^="Search reports"]').fill(program);
    await page.locator(`.rail-item[data-program="${program}"]`).click();
    await view(() => page.locator('#previewFootnotes .preview-footnote').nth(1), 'footnotes[2].footnote_text');
    const control = page.locator(
      '#reportFields .line-row[data-list="footnotes"][data-index="1"] input[data-field="footnote_text"]'
    );
    const state = await control.evaluate(input => ({
      focused: input === document.activeElement,
      start: input.selectionStart,
      end: input.selectionEnd,
      length: input.value.length,
    }));
    assert.ok(state.focused, 'View did not focus its control');
    assert.deepEqual([state.start, state.end], [state.length, state.length]);
  });

  await check('View focuses and scrolls to an individual analysis in a long section', async () => {
    const program = 't_ae_overall_001.sas';
    await page.locator('#reportFilter').fill(program);
    await page.locator(`.rail-item[data-program="${program}"]`).click();
    await view(() => body.last().locator('td').first(), 'analyses[AN_116]');
    const section = page.locator('#analysisSpecView [data-spec-section="Analyses"]');
    assert.equal(await section.locator('[data-spec-id] > pre.spec-json').count(), 16);
    const item = section.locator('[data-spec-id="AN_116"]');
    const highlight = item.and(page.locator('.meta-flash'));
    await highlight.waitFor();
    await page.waitForTimeout(1000);
    assert.ok(await item.evaluate(element => {
      const box = element.getBoundingClientRect();
      return element === document.activeElement && box.top >= 0 && box.bottom <= window.innerHeight;
    }), 'the highlighted analysis did not receive focus and scroll into view');
    await highlight.waitFor({ state: 'hidden', timeout: 5000 });
    const focused = await item.evaluate(element => ({
      active: element === document.activeElement,
      outline: getComputedStyle(element).outlineStyle,
    }));
    assert.deepEqual(focused, { active: true, outline: 'solid' });
    await page.locator('#editorTabs [data-tab="preview"]').focus();
    assert.equal(await item.getAttribute('tabindex'), null);
  });
}

function prepareRowOrders(data) {
  const file = path.join(data, 'tlf_metadata.json');
  const metadata = JSON.parse(fs.readFileSync(file, 'utf8'));
  const report = metadata.reports.find(item => item.tab_program_name === REPORT);
  const zeroOrder = JSON.parse(JSON.stringify(report));
  zeroOrder.tab_program_name = ZERO_ORDER_REPORT;
  zeroOrder.tab_number = 'Table 9.10.02.121';
  for (const [fixture, toOrder] of [[report, order => order * 10], [zeroOrder, order => order - 1]]) {
    fixture.rows.forEach(row => { row.order = toOrder(row.order); });
    fixture.analysis_spec.analyses.forEach(analysis => {
      analysis.provenance.row_order = toOrder(analysis.provenance.row_order);
      // Require a provenance match by making the fallback label different.
      analysis.display.row_text = '';
    });
  }
  metadata.reports = [report, zeroOrder];
  fs.writeFileSync(file, JSON.stringify(metadata));
}

async function testStoredRowOrders({ page }) {
  const pop = page.locator('.meta-pop');
  for (const [program, index, order, analysis] of [
    [REPORT, 1, 20, 'AN_102'], [ZERO_ORDER_REPORT, 0, 0, 'AN_101'],
  ]) {
    await page.locator('#reportFilter').fill(program);
    await page.locator(`.rail-item[data-program="${program}"]`).click();
    await page.locator('#editorTabs [data-tab="preview"]').click();
    await page.locator('#shellPreview tbody tr').nth(index).locator('td').first().focus();
    await pop.waitFor();
    const fields = pop.locator('.meta-field');
    const labels = await fields.allTextContents();
    assert.ok(labels.includes(`row ${order} · row_text`));
    assert.ok(labels.includes(`analyses[${analysis}]`));
    const line = pop.locator('.meta-line').filter({
      has: page.locator('.meta-field', { hasText: `row ${order} · row_where` }),
    });
    await line.locator('.meta-view').click();
    const control = page.locator(`#rowGridBody tr[data-order="${order}"] [data-field="row_where"]`);
    await control.waitFor();
    assert.ok(await control.evaluate(input => input === document.activeElement));
    const toast = page.locator('#toast');
    assert.ok(!(await toast.isVisible()) || !(await toast.textContent()).includes('is not shown'));
    console.log(`PASS popup provenance and View use stored row order ${order}`);
  }
}

withApp(test).then(() => withApp(testStoredRowOrders, {
  prepareData: prepareRowOrders,
  pageOptions: { viewport: { width: 1400, height: 820 } },
})).catch(error => {
  console.error(`FAIL preview metadata startup: ${error.message}`);
  process.exitCode = 1;
});
