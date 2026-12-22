# TLF Studio

[![CI](https://github.com/sytruong7/tlf-studio/actions/workflows/ci.yml/badge.svg)](https://github.com/sytruong7/tlf-studio/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![REUSE status](https://api.reuse.software/badge/github.com/sytruong7/tlf-studio)](https://api.reuse.software/info/github.com/sytruong7/tlf-studio)
![Python 3.9+](https://img.shields.io/badge/python-3.9%2B-blue.svg)

**A metadata editor for clinical-trial table, listing and figure (TLF) shells,
and a deterministic SAS program generator that works from that metadata.**

TLF Studio replaces an Excel TLF specification workbook, plus a SAS macro that
read the workbook at run time, with:

* a browser-based editor for the TLF metadata (report attributes, titles,
  footnotes and row definitions), stored as one JSON file; and
* a Python generator that resolves every metadata choice up front and writes a
  plain, readable SAS program per TLF. The program calls the `M_*` SAS macros
  (`M_BIGN`, `M_AVAL_COUNT`, `M_AVAL_SUM`, `M_PGBRK`, `M_AVAL_REPORT` and
  others) with unprefixed keyword parameters.

No statistics are reimplemented in Python. Python handles only reading the
metadata and generating the code.

> **Status: beta.** Interfaces and file formats can still change. The current
> version is in About and in [CHANGELOG.md](CHANGELOG.md).

![TLF Studio report editor](user_manual/img/tab-report.png)

## Features

* **Metadata editor.** A three-pane browser UI with a report navigator, a
  report/row editor with inline validation, a preview of the shell, the
  generated SAS, the analysis specification and version history.
* **Deterministic SAS generation.** The same metadata always gives
  byte-identical SAS. Every value in a generated program traces back to a
  metadata field, a documented default, or a named setting in the generation
  profile.
* **Supported shells.** Generic count and summary tables, system organ class /
  preferred term (SOC/PT), preferred term only, adverse events by maximum
  severity, and descriptive statistics by parameter and visit (rows or
  columns layout).
* **Validation.** Report and row rules run in both the browser and Python, so
  broken metadata produces a clearly marked stub program instead of plausible
  but wrong SAS.
* **Version history.** Every save records a version, using Git when it is
  available and file snapshots otherwise. Versions can be viewed, compared
  and restored.
* **Exports.** Excel workbook round-trip, a TOC workbook, Word TLF shells, a
  CDISC ARS `ReportingEvent` JSON export, and a ZIP of SAS programs.
* **Save Programs.** Changed files and Studio-generated programs for deleted TLFs are moved to `archive/`; support programs and files for existing reports remain protected from deleted-report cleanup.
* **Command line.** `import`, `list`, `validate`, `generate`, `normalize`,
  `analysis-spec`, and several metadata migration commands.

## Requirements

| | |
|---|---|
| Python | 3.9 or newer. CI tests 3.9, 3.11 and 3.12 on Windows and Linux, and 3.11 and 3.12 on macOS |
| Python packages | `openpyxl`, `python-docx` (see [requirements.txt](requirements.txt)) |
| Browser | Any current Chromium, Firefox or Safari. The editor opens in Google Chrome when installed, otherwise in the system default browser. |
| Git | Optional. Enables Git-backed version history; without it, versions are kept as file snapshots. |
| Node.js | Optional, 18 or newer. Only needed for the browser UI tests (`npm run test:ui`). |
| SAS | Needed only to **run** the generated programs; see [SAS macro dependency](#sas-macro-dependency). |

ADaM dataset import needs the optional `pyreadstat` package:
`python3 tlf_studio.py --install-pyreadstat` installs it and starts the server.

## Quick start

```bash
git clone https://github.com/sytruong7/tlf-studio.git
cd tlf-studio
python3 -m pip install -r requirements.txt
python3 tlf_studio.py
```

On Windows, use `py` instead of `python3` (`py -m pip install -r
requirements.txt`, then `py tlf_studio.py`): the `python` command on a fresh
Windows machine is often the Microsoft Store stub, which opens the Store
instead of running Python.

This starts a local server on `http://127.0.0.1:8770` (the next free port up to
8819 if that one is busy) and opens the editor in Google Chrome, or in your
default browser. A sample study is included so there is something to explore
immediately. `python3 tlf_studio.py --help` lists the options; the
[user manual](user_manual/index.html#command-line) lists the commands.

## Windows desktop shortcut

From the unzipped folder, run once in PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

It finds Python 3.9 or newer, installs `requirements.txt` if needed, and puts a
**TLF Studio** shortcut with the TLF Studio icon on your desktop. Options:
`-StartMenu`, `-WithAdam` (installs `pyreadstat` for ADaM import),
`-NoConsole`, `-Portable`, `-Python <path>` and `-Remove`. Run
`Get-Help .\setup.ps1 -Detailed` for details. If you move the folder, run
`setup.ps1` again.

## Where your data is kept

Your metadata, version history, generated programs, logs and user profile are
kept in a per-user work folder, not in the application folder:

| System | Work folder |
|---|---|
| Windows | `%LOCALAPPDATA%\TLF Studio` |
| macOS | `~/Library/Application Support/TLF Studio` |
| Linux | `~/.local/share/tlf-studio` |

Set `TLF_STUDIO_HOME` to use another folder, or start with `--portable` to keep
the data next to `tlf_studio.py`. About in the editor shows the folder and the
log path.

TLF Studio is a **local, single-user tool**. The server binds to `127.0.0.1`,
fonts are bundled, and nothing is sent to an external service. Read
[SECURITY.md](SECURITY.md) for the security model.

## Configuration

| Setting | What it does |
|---|---|
| `--port <number>` | Uses a specific port. By default, the launcher picks the first free port from `8770` through `8819`. |
| `--host <address>` | Sets the address the server listens on. The default is `127.0.0.1`. |
| `--allow-remote` | Allows a non-loopback address with `--host`. Use only on a trusted network because the server has no authentication. |
| `--portable` | Keeps the work folder next to the launcher. An explicit `TLF_STUDIO_HOME` takes precedence. |
| `TLF_STUDIO_HOME` | Sets the writable folder for metadata, versions, generated programs and logs. |
| `TLF_STUDIO_CONTENT` | Points to an alternate content folder containing `templates/` and `macros/`. |

Pass flags on the command line and set environment variables in your shell. TLF Studio does not read a `.env` file.

## Example

1. In the sample study, choose **Import Metadata…** and open [TLF_Spec_Template.xlsx](templates/TLF_Spec_Template.xlsx). Review the changes and confirm the import.
2. Search the report navigator for `t_ae_pt_001.sas`. Open **Preview** to see the shell for the adverse events table by preferred term.
3. Open **Generated SAS** and click **Generate this report** to generate and inspect the SAS program.

[Template_programs_User_guide.xlsx](templates/Template_programs_User_guide.xlsx) lists the template programs and the ADaM datasets and variables each needs.

## Troubleshooting

| Problem | What to do |
|---|---|
| Ports `8770` through `8819` are in use | Start with a free port, for example `python3 tlf_studio.py --port 8820`. |
| The browser did not open | Open the URL printed in Terminal or Command Prompt. |
| ADaM import reports a missing reader | Start with `python3 tlf_studio.py --install-pyreadstat` to install the optional reader. |
| Windows rejects a UNC program folder | Map the network share to a drive letter and select the mapped path, for example `W:\Study\Programs`. |

## Known limitations

- TLF Studio is in beta and file formats may change.
- Previewing and generating SAS works with the sample metadata. Running the programs requires SAS and your study’s ADaM data. The project ships no sample ADaM datasets.
- TLF Studio is designed for one local user.
- TLF Studio has not been validated for regulatory submissions. See the [regulatory disclaimer](#regulatory-disclaimer).

## Documentation

| Document | For |
|---|---|
| [User manual](user_manual/index.html) | Everyone using the editor: every screen, dialog and command |
| [docs/REFERENCE.md](docs/REFERENCE.md) | Developers: metadata model, generator, file formats, building, tests |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Contributors |
| [SECURITY.md](SECURITY.md) | Security model and reporting |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each version |

### How it works

```
 Excel spec workbook ──import──►  data/tlf_metadata.json  ◄──edit──  browser editor (index.html)
                                         │
                                         ▼
                           python/tlf_generate_sas.py  (+ generation profile)
                                         │
                                         ▼
                         generated/<program>.sas  ──run in SAS──►  RTF/PDF outputs
                                                   (needs the M_* macro library)
```

| Path | What it is |
|---|---|
| `index.html`, `js/`, `css/` | The browser editor (no build step, no framework) |
| `python/` | Local server, validation, analysis specification, SAS/R generation, exports, versioning |
| `tlf_studio.py` | Launcher over `python/tlf_cli.py` |
| `data/` | The TLF Studio metadata file, schema and sample project |
| `macros/` | The `M_*` SAS macro library called by generated programs (see below) |
| `templates/` | Reference SAS template programs, the Excel specification template and TOC workbooks |
| `schemas/` | Local JSON schema for the CDISC ARS export |
| `tests/` | Python and browser tests (see [Running the tests](#running-the-tests)) |
| `user_manual/` | Illustrated HTML user manual |

### SAS macro dependency

The core `M_*` macros, including `%M_INIT`, `%M_TF`, `%M_DATAPREP`, `%m_gen_trt_fmt`
and `%m_utl_varcheck`, are in `macros/`.
Study support programs are `templates/m_tlf_pre.sas`, `templates/rk_ds_post*.sas` and
`templates/setup.sas`. The oncology efficacy macros (`%jm_sum_*`, `%jm_fig_*`) are not included.
See the [generation profile](python/tlf_generation_profile.py) for configurable macro calls.

## Running the tests

```bash
python3 -m pip install -r requirements-dev.txt
```

| Command | What it covers | Needs |
|---|---|---|
| `python3 tests/test_tlf_studio.py` | Server, paths, validation and API | Python |
| `python3 tests/test_legacy_names.py`, `test_macro_names.py`, `test_sci_format.py` | Generated SAS, pinned by digest | Python |
| `python3 tests/test_legacy_prefix.py`, `test_version.py` | Naming and version consistency | Python |
| `node tests/test_api_load.js`, `node tests/test_sci_format.js` | Browser modules without a browser | Node.js 18+ |
| `npm ci && npm run test:ui` | The editor in a real browser | Node.js 18+, Playwright, Chrome or Chromium |
| `python3 tools/prepublish_check.py` | No private terms or files | Python |
| `python3 user_manual/source/build.py --check` | The built manual matches its source | Python |

On Windows use `py` instead of `python3`.

## Contributing

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) and
the [Code of Conduct](CODE_OF_CONDUCT.md). Commits must be signed off under
the [Developer Certificate of Origin](https://developercertificate.org/)
(`git commit -s`).

Report security issues privately as described in [SECURITY.md](SECURITY.md),
not in public issues.

## License

Copyright © 2026 Sy Truong and Meta-Xceed, Inc.

Licensed under the [Apache License, Version 2.0](LICENSE). See [NOTICE](NOTICE)
and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for bundled components
and attributions.

SAS is a registered trademark of SAS Institute Inc. CDISC is a trademark of
the Clinical Data Interchange Standards Consortium. TLF Studio is not
affiliated with or endorsed by either.

## Citing

If you use TLF Studio in a paper or presentation, please cite it using
[CITATION.cff](CITATION.cff). GitHub shows a "Cite this repository" button.

## Regulatory disclaimer

TLF Studio is provided **as is**, without warranty of any kind (see
[LICENSE](LICENSE)). It is **not validated** for use in a GxP-regulated
environment. If you use it, or programs generated by it, for regulated work
(for example, under 21 CFR Part 11 or EU Annex 11, following GAMP 5), you are
responsible for installation, operational and performance qualification, and
for independent verification of all outputs in your own environment.
