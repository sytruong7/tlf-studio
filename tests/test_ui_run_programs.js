// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { withApp } = require('./ui/harness');

const program = 't_pop_001.sas';
const reportRtf = 'output.rtf';

function prepareData(data) {
  const temp = path.dirname(data);
  const metadata = path.join(data, 'tlf_metadata.json');
  const document = JSON.parse(fs.readFileSync(metadata, 'utf8'));
  document.reports = document.reports.filter(report => report.tab_program_name === program);
  assert.equal(document.reports.length, 1);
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
log.write_text("NOTE: Writing RTF Body file: output.rtf\n", encoding="ascii")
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

  await page.locator('#btnGenerate').click();
  await page.getByText('Generated 1 program', { exact: true }).waitFor({ timeout: 15000 });
  const generatedProgram = path.join(generated, program);
  assert.ok(fs.statSync(generatedProgram).isFile());
  await page.locator('.rail-item[data-program="' + program + '"] .rail-check').check();

  async function runAndDownload(folder) {
    const [request] = await Promise.all([
      page.waitForRequest('**/api/run-programs'),
      runButton.click()
    ]);
    assert.equal(request.postDataJSON().folder, folder);
    assert.deepEqual(request.postDataJSON().programs, [program]);
    await page.waitForFunction(() =>
      document.querySelector('#runProgramsStatus').textContent.includes('1 OK'));
    assert.match(fs.readFileSync(path.join(folder, 't_pop_001.log'), 'utf8'), /Writing RTF/);
    await page.locator('#tabReport').click();
    const [download] = await Promise.all([
      page.waitForEvent('download'),
      page.getByRole('button', { name: 'Download RTF' }).click()
    ]);
    assert.equal(download.suggestedFilename(), reportRtf);
    assert.equal(fs.readFileSync(await download.path(), 'ascii'), `{\\rtf1 ${path.basename(folder)}}`);
  }

  await runAndDownload(generated);
  console.log('PASS Generate SAS, Run Programs and Download RTF without a saved folder');

  const selected = fs.mkdtempSync(path.join(temp, 'selected-'));
  fs.copyFileSync(generatedProgram, path.join(selected, program));
  await workPath.fill(selected);
  await workPath.press('Enter');
  await page.waitForFunction(expected => document.querySelector('#workPath').value === expected,
    path.join(selected, program));
  await runAndDownload(selected);
  console.log('PASS Run and download from a folder chosen in the program path');

  const standalone = await browser.newPage();
  await standalone.route('**/api/state', route => route.abort());
  await standalone.goto(url);
  await standalone.locator('#appFrame').waitFor();
  assert.equal(await standalone.locator('#btnRunPrograms').isVisible(), false);
  await standalone.close();
  console.log('PASS Run Programs stays hidden in standalone mode');
}

withApp(test, { prepareData }).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
