# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow the
application's release label. The SAS generator also has its own
`GENERATOR_VERSION`, which changes whenever generated SAS
changes.

## [Unreleased]

### Fixed
- Save SAS Macros copies only m_*.sas macro programs; client jm_*.sas and other .sas files are skipped.
- The editor starts and saves when Git is not installed; `/api/state` no longer fails with `FileNotFoundError`.
- When the server reports an error, the editor says so and points to the server log, instead of saying the server is not running.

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
- Client-supplied Word shell templates (`template_shells.docx`,
  `template_shells_blank.docx`) and other client documents. Until neutral
  replacements are added, **Download TLF Shells** reports that the Word
  template is missing.

## [v1.0 Beta] - 2026-09-26

Internal beta: metadata editor, deterministic SAS generator (generator 1.5)
with SOC/PT hierarchy ordering, record-expansion preprocessing, generation
profile, analysis specification, versioning, and Excel/TOC/ARS/ZIP exports.
