// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { withApp } = require('./ui/harness');

const program = 't_pop_001.sas';
const otherProgram = 't_protdev_001.sas';
const reportRtf = 'output.rtf';
const desktop = { width: 1440, height: 900 };
const phone = { ...desktop, width: 375 };

function prepareData(data) {
  const temp = path.dirname(data);
  const metadata = path.join(data, 'tlf_metadata.json');
  const document = JSON.parse(fs.readFileSync(metadata, 'utf8'));
  document.reports = document.reports.filter(report => [program, otherProgram].includes(report.tab_program_name));
  assert.equal(document.reports.length, 2);
  fs.writeFileSync(metadata, JSON.stringify(document));
  fs.writeFileSync(path.join(data, 'program_folder.json'), '{}');
  fs.writeFileSync(path.join(data, 'current_selections.json'), '{}');
  fs.writeFileSync(path.join(temp, 'protocol.txt'), 'TEST-001\n');
  const fakeSas = path.join(temp, 'fake_sas.py');
  fs.writeFileSync(fakeSas, String.raw`from pathlib import Path
import sys

program = Path(sys.argv[sys.argv.index("-sysin") + 1])
assert program.is_file()
log = Path(sys.argv[sys.argv.index("-log") + 1])
output = program.with_name("output.rtf")
output.write_bytes(("{\\rtf1 " + program.parent.name + "}").encode("ascii"))
log.write_text("NOTE: Writing RTF Body file: output.rtf\n" + program.read_text(encoding="utf-8"), encoding="utf-8")
`);
  const python = process.env.PYTHON || (process.platform === 'win32' ? 'python' : 'python3');
  fs.writeFileSync(path.join(data, 'tlf_run_settings.json'), JSON.stringify({
    sasPath: `"${python}" "${fakeSas}"`,
    completionSound: false
  }));
}

async function test({ browser, page, temp, url }) {
  const generated = path.join(temp, 'generated');
  const runButton = page.getByRole('button', { name: 'Run Programs', exact: true });
  const workPath = page.locator('#workPath');
  await runButton.waitFor();
  assert.equal(await workPath.inputValue(), path.join(generated, program));

  assert.equal(fs.existsSync(generated), false, 'the first run starts without a generated folder');
  const generatedProgram = path.join(generated, program);

  const checked = page.locator('.rail-item[data-program="' + program + '"]');
  const other = page.locator('.rail-item[data-program="' + otherProgram + '"]');
  const otherNumber = await other.locator('.rail-number').innerText();
  await checked.locator('.rail-check').check();
  await other.locator('.rail-check').uncheck();
  await checked.locator('.rail-item-body').click();

  let requestCount = 0;
  page.on('request', request => {
    if (new URL(request.url()).pathname === '/api/run-programs') requestCount++;
  });
  async function startRun(folder, confirmSave = false) {
    const pending = page.waitForRequest('**/api/run-programs');
    const before = requestCount;
    await runButton.click();
    if (confirmSave) {
      const save = page.locator('#saveDialog');
      await save.waitFor();
      assert.equal(requestCount, before, 'Run waits for the metadata save');
      await save.locator('#saveConfirm').click();
    }
    const request = await pending;
    assert.equal(request.postDataJSON().folder, folder);
    assert.deepEqual(request.postDataJSON().programs, [program]);
    assert.equal(request.postDataJSON().regenerate, true);
    assert.equal(request.postDataJSON().protocolNumber, 'TEST-001');
    await page.waitForFunction(() =>
      document.querySelector('#runProgramsStatus').textContent.includes('1 OK'));
  }

  async function runAndDownload(folder, confirmSave = false) {
    await page.locator('#tabPreview').click();
    assert.equal(await page.locator('#panelReport #btnDownloadRtf').count(), 0);
    const panel = page.locator('#panelPreview');
    const shell = page.locator('#shellPreview');
    const button = panel.getByRole('button', { name: 'Download Output', exact: true });
    const note = panel.locator('.preview-head .panel-note');
    const startsWithoutOutput = !(await button.isVisible());
    let phoneShellBefore;
    if (startsWithoutOutput) {
      await page.setViewportSize(phone);
      phoneShellBefore = await shell.boundingBox();
      await page.setViewportSize(desktop);
    }
    const shellBefore = await shell.boundingBox();
    await startRun(folder, confirmSave);
    assert.doesNotMatch(await page.locator('#runProgramsStatus').textContent(), /is open but not checked/);
    assert.match(fs.readFileSync(path.join(folder, 't_pop_001.log'), 'utf8'), /Writing RTF/);
    await button.waitFor();
    const buttonBox = await button.boundingBox();
    const noteBox = await note.boundingBox();
    assert.ok(buttonBox.x > noteBox.x + noteBox.width, 'Download Output sits to the right of the note');
    assert.ok(buttonBox.y >= noteBox.y - 8 && buttonBox.y + buttonBox.height <= noteBox.y + noteBox.height + 8,
      'Download Output aligns vertically with the note');
    assert.ok(Math.abs((await shell.boundingBox()).y - shellBefore.y) <= 1,
      'The shell stays in place when Download Output appears');
    if (phoneShellBefore) {
      await page.setViewportSize(phone);
      const phoneNote = await note.boundingBox();
      assert.ok((await button.boundingBox()).y > phoneNote.y + phoneNote.height,
        'Download Output wraps below the note on a phone');
      assert.ok(await panel.evaluate(element => element.scrollWidth <= element.clientWidth),
        'The Preview tab fits without horizontal scrolling on a phone');
      assert.ok(Math.abs((await shell.boundingBox()).y - phoneShellBefore.y) <= 1,
        'The shell stays in place when Download Output wraps');
      await page.setViewportSize(desktop);
    }
    const [download] = await Promise.all([
      page.waitForEvent('download'),
      button.click()
    ]);
    assert.equal(download.suggestedFilename(), reportRtf);
    assert.equal(fs.readFileSync(await download.path(), 'ascii'), `{\\rtf1 ${path.basename(folder)}}`);
  }

  await page.locator('#tabReport').click();
  const title = page.locator('#reportFields [data-field="title_text"]').first();
  await title.fill('Updated title before Run Programs');
  await title.press('Tab');
  await runAndDownload(generated, true);
  assert.match(fs.readFileSync(generatedProgram, 'utf8'), /Updated title before Run Programs/);
  assert.match(fs.readFileSync(path.join(generated, 't_pop_001.log'), 'utf8'), /Updated title before Run Programs/);
  console.log('PASS First Run Programs uses the saved edit and produces an RTF without a prior generation');

  const selected = fs.mkdtempSync(path.join(temp, 'selected-'));
  fs.copyFileSync(generatedProgram, path.join(selected, program));
  await workPath.fill(selected);
  await workPath.press('Enter');
  await page.waitForFunction(expected => document.querySelector('#workPath').value === expected,
    path.join(selected, program));
  await runAndDownload(selected);
  console.log('PASS Run and download from a folder chosen in the program path');

  await workPath.fill('');
  await workPath.press('Enter');
  await page.locator('#reportFilter').fill(otherProgram);
  await other.locator('.rail-item-body').click();
  await page.locator('#reportFilter').fill('');
  await startRun(selected);
  const status = await page.locator('#runProgramsStatus').textContent();
  assert.ok(status.includes(otherNumber + ' (' + otherProgram + ') is open but not checked, so it was not run.'));

  await checked.locator('.rail-check').uncheck();
  await other.locator('.rail-item-body').click();
  const before = requestCount;
  await runButton.click();
  await page.locator('#toast').filter({ hasText: 'Check ' + otherNumber + ' in the list to run it.' }).waitFor();
  assert.equal(requestCount, before, 'nothing runs when no reports are checked');
  console.log('PASS Run Programs identifies the open unchecked report');

  const standalone = await browser.newPage();
  await standalone.route('**/api/state', route => route.abort());
  await standalone.goto(url);
  await standalone.locator('#appFrame').waitFor();
  assert.equal(await standalone.locator('#btnRunPrograms').isVisible(), false);
  await standalone.close();
  console.log('PASS Run Programs stays hidden in standalone mode');
}

withApp(test, { prepareData, pageOptions: { viewport: desktop } }).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
