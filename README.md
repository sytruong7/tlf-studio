# TLF Studio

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

> **Status: Beta (v1.0).** Interfaces and file formats can still change. See
> [CHANGELOG.md](CHANGELOG.md).

![TLF Studio report editor](user_manual/img/tab-report.png)

---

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

ADaM dataset import requires the optional `pyreadstat` package.
Run `python tlf_studio.py --install-pyreadstat` to install it and start the server,
or run `python -m pip install pyreadstat` using the same interpreter.
For desktop builds, bundle `python-docx`, `openpyxl` and `pyreadstat` at build time.

| | |
|---|---|
| Python | 3.9 or newer (CI tests 3.9, 3.11 and 3.12) |
| Python packages | `openpyxl`, `python-docx` (see [requirements.txt](requirements.txt)) |
| Browser | Any current Chromium, Firefox or Safari. The editor opens in Google Chrome when installed, otherwise in the system default browser. |
| Git | Optional. Enables Git-backed version history; without it, versions are kept as file snapshots. |
| Node.js | Optional. Only needed for the browser UI test (`npm run test:ui`). |
| SAS | Needed only to **run** the generated programs; see [SAS macro dependency](#sas-macro-dependency). |

## Quick start

```bash
git clone https://github.com/sytruong7/tlf-studio.git
cd tlf-studio
python -m pip install -r requirements.txt
python tlf_studio.py
```

This starts a local server on `http://127.0.0.1:8770`. If that port is busy it
tries 8771–8819. It then opens the editor. The repository ships with a sample
metadata file (`data/tlf_metadata.json`) so there is something to explore
immediately.

Other commands use the same launcher:

```bash
python tlf_studio.py --port 9000                # serve on another port
python tlf_studio.py --no-open                  # serve without opening a browser
python tlf_studio.py import                     # Excel workbook -> TLF Studio file
python tlf_studio.py list                       # inventory and validation state
python tlf_studio.py validate
python tlf_studio.py generate --all             # write generated/*.sas
python tlf_studio.py generate --report t_demog_001
```

The full guide to the editor, generator, file formats and CLI is in
[docs/USER_GUIDE.md](docs/USER_GUIDE.md). An illustrated user manual is in
[user_manual/](user_manual/index.html).

## How it works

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
| `tests/` | Regression suite (`python tests/test_tlf_studio.py`) and browser UI test |
| `user_manual/` | Illustrated HTML user manual |

## SAS macro dependency

The core `M_*` macros, including `%M_INIT`, `%M_TF`, `%M_DATAPREP`, `%m_gen_trt_fmt`
and `%m_utl_varcheck`, are in `macros/`.
Study support programs are `templates/m_tlf_pre.sas`, `templates/rk_ds_post*.sas` and
`templates/setup.sas`. The oncology efficacy macros (`%jm_sum_*`, `%jm_fig_*`) are not included.
See the [generation profile](python/tlf_generation_profile.py) for configurable macro calls.

## Data and privacy

TLF Studio is a **local, single-user tool**.

* The server binds to `127.0.0.1` by default.
* Metadata, generated programs, version snapshots, logs and your user profile
  (`user-name.txt`) are written next to the application.
* IBM Plex fonts are bundled and loaded locally. The editor sends no data
  to an external service during local use.

Treat the local server as trusted-machine software and read
[SECURITY.md](SECURITY.md) before exposing it beyond your own computer.

## Regulatory disclaimer

TLF Studio is provided **as is**, without warranty of any kind (see
[LICENSE](LICENSE)). It is **not validated** for use in a GxP-regulated
environment. If you use it, or programs generated by it, for regulated work
(for example, under 21 CFR Part 11 or EU Annex 11, following GAMP 5), you are
responsible for installation, operational and performance qualification, and
for independent verification of all outputs in your own environment.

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

## Selected Excel imports

Excel exports record `Export Scope` in `File_Info`. Exporting a subset of checked
TLFs marks the workbook `selected`: importing it merges those TLFs into the open
study and keeps reports omitted from the workbook. Matching uses TLF number,
then program name, so changing a TLF number replaces the same program rather
than creating a duplicate. Deleting a row from a selected export does not delete
the report from the study. For bulk deletion, export all TLFs, then remove the
reports and their child-sheet rows from that full-study workbook before import.
Older workbooks without `Export Scope` retain full-study replacement behavior.
Imports still save a version automatically after confirmation when connected.
