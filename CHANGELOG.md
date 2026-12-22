# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/). The SAS generator also has its own
`GENERATOR_VERSION` (in `python/tlf_generate_sas.py`), which changes whenever
generated SAS changes.

## [Unreleased]

## [1.0.0-beta.2] - 2026-12-21

### Added
- **Quit TLF Studio** replaces Log Out. With unsaved edits it offers Save and
  quit, Quit without saving, or Cancel.
- Importing a TLF Studio JSON file goes through the same import review as an
  Excel workbook, and is not saved until you click Save.
- Theme choice (System, Light or Dark) in the ⋯ menu. System follows the
  computer's appearance setting.
- Settings show a plain label, help text, the default and the key for every
  generation setting.
- About shows the version, release date, work folder and log path, all read
  from one version file (`js/tlf-version.js`). `tlf_studio.py --version`
  prints them.
- Every dialog has a `?` help button that opens its section of the manual.
- History explains where Save writes.
- Changing Decimal places offers to apply the new value to every row in the table with the same old value and summary type.

### Changed
- Save Programs shows an example path to the study TOC relative to the program folder.
- Download the report's generated RTF from **Download Output** in the Preview tab.
- Generated SAS for decimal places and scientific format. Generator version 1.20.
- The navigator group for reports with no shell template is called **No
  shell template** and is listed last.
- Duplicating a report names the copy `<program>_copy.sas`, then `_copy2`.
- Higher-contrast violet and red text in both themes.
- The user manual was updated throughout and its screenshots retaken.
- The ARS export schema moved to `schemas/ars_export.schema.json`, with a
  resolvable `$id`.
- `python python/tlf_import_excel.py --schema-only` refreshes the field
  descriptions from the spec workbook.

### Fixed
- Run Programs and Download RTF use the generated SAS folder when no study program folder is set.
- Save SAS Macros copies only m_*.sas macro programs; client jm_*.sas and other .sas files are skipped.
- The editor starts and saves when Git is not installed; `/api/state` no longer fails with `FileNotFoundError`.
- When the server reports an error, the editor says so and points to the server log, instead of saying the server is not running.
- A first start no longer copies user state (change log, current selection,
  generated programs) into the new work folder; only the sample study is
  seeded. Moving state from an old install is opt-in.
- The sample study no longer contains a stray `.orig` report.
- The server serves only the built manual pages and images from
  `user_manual/`, not its source.

### Removed
- The unused Microsoft Edge app-window launcher code.

## [1.0.0-beta.1] - 2026-11-29

### Fixed
- Save SAS Macros reports how many files were added or replaced and refuses destinations inside the app’s macro folder.
- AESI and lab CTCAE reports with template-only preprocessing now bind template parameters to metadata, omit demo-data helpers, and report required study variables. AESI zero-fill covers every treatment arm. Generator version 1.12.
- Values under a label-line heading (screen-failure reasons, cause of death, disposition status) are indented beneath the heading. Generator version 1.11.
- Repeated title/footnote lines are omitted from the TOC, program header, shells and ARS export. Added duplicate warnings and `migrate-dedupe-titles` to repair metadata.
- Count rows listing values grouped by the same variable now infer Label line = Y and indent each value beneath its heading; pinned flag counts and dictionary terms retain their label rules. Generator version 1.9.
- Tab_Box indentation uses `byte(160)` and generated programs remain ASCII; lost import characters are repaired or rejected. Templates decode with a Windows-1252 fallback. Added `migrate-lost-characters` and a workbook repair tool; generator version 1.8.
- Reports whose count rows all count `Tab_AE_MaxVar` within `Row_Byvar`
  groups now use the AE_SOC_PT_MAXSEV layout and transpose by GRPVAR. The
  generic layout previously failed in PROC TRANSPOSE with duplicate ID values;
  it now refuses incomplete versions of that shape. `GENERATOR_VERSION` 1.7.

### Added
- `migrate-variables` renames whole-word source variable references and rebuilds each affected analysis specification.
- Generated programs guard against repeated TOC title lines (`toc.title_guard`). Generator version 1.10.
- Added `toc` for whole-study TOC builds and master title/footnote refresh, and `toc-check` for repeats, drift, overflow and missing reports.
- Added “Download TOC (all TLFs)” and “Refresh existing TOC…” to the editor. Refresh preserves master rows, other columns, sheets and styles.
- Added a one-time reminder after saving title or footnote edits to refresh the TOC used by SAS. Generator version remains 1.9.
- First public release preparation: Apache-2.0 license, NOTICE,
  third-party notices, contribution guide (DCO), code of conduct, security
  policy, citation file, GitHub issue/PR templates and CI workflow.
- `requirements.txt` / `requirements-dev.txt` declaring the Python
  dependencies (`openpyxl`, `python-docx`).

### Changed
- Demo data uses neutral variable names.
- SAS output uses neutral styles and the title macro prefers TLF_TOC.xlsx. Generator version 1.19.
- Generated SAS and generation messages use unprefixed identifiers. Generator version 1.18.
- Macro library drops the legacy jm_ prefix from datasets, variables and macro variables.
- Renamed the study preprocessing macro and its exported support program to m_tlf_pre. Generator version 1.17.
- Generated SAS calls the M_ macros with unprefixed keyword parameters. Generator version 1.16. Comments and messages name the M_ macros.
- Generated SAS no longer re-pads percentages or rewrites `100.0` as `100`
  after `%JM_AVAL_ALLDATA`; percentage alignment is owned by the macro.
  Profile flags `display.short_100` and `display.pad_percent` are retired and
  ignored. `GENERATOR_VERSION` 1.6.
- SAS macros and template programs scrubbed of client- and study-specific
  details (site paths, product and study codes, sponsor names, individual
  names). Replacements use neutral placeholders and existing setup macro
  variables (`&anapath.`, `&tocpath.`, `&macpath.`).
- The alternate ODS style in `jm_templates.sas` / `jm_odsopen.sas` is now
  named `TLFStyle`.
- The sample TOC workbook was rebuilt from the blank TOC with fictional outputs.
- Test fixtures use fictional protocol numbers and people.
- The CDISC ARS export schema `$id` now points to this project instead of
  cdisc.org.

### Removed
- Removed legacy TOC, Word-style and ODS-style name fallbacks.
- Client-supplied documents.

## [1.0.0-beta] - 2026-09-26

Internal beta: metadata editor, deterministic SAS generator (generator 1.5)
with SOC/PT hierarchy ordering, record-expansion preprocessing, generation
profile, analysis specification, versioning, and Excel/TOC/ARS/ZIP exports.

[Unreleased]: https://github.com/sytruong7/tlf-studio/compare/v1.0.0-beta.2...HEAD
[1.0.0-beta.2]: https://github.com/sytruong7/tlf-studio/compare/v1.0.0-beta.1...v1.0.0-beta.2
[1.0.0-beta.1]: https://github.com/sytruong7/tlf-studio/compare/v1.0.0-beta...v1.0.0-beta.1
[1.0.0-beta]: https://github.com/sytruong7/tlf-studio/releases/tag/v1.0.0-beta
