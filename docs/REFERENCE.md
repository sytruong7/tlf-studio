# TLF Studio reference

For developers and anyone who needs to know how TLF Studio works underneath.
How to use the editor is in the [user manual](../user_manual/index.html);
installing and running it is in the [README](../README.md).

TLF Studio replaces two things:

| Was | Is now |
| --- | --- |
| `templates/TLF_Spec_Template.xlsx`: three sheets, edited in Excel | the TLF Studio file (`data/tlf_metadata.json`), edited in `index.html` |
| `macros/m_read_tlf_meta.sas`: reads that workbook at run time and generates code by parsing its own SAS log | `python/`: reads the TLF Studio file, resolves every branch up front and writes a plain SAS program |

The generated programs call the macros in `macros/` with unprefixed keyword
parameters (`M_BIGN`, `M_AVAL_COUNT`, `M_AVAL_SUM`, `M_PGBRK`,
`M_AVAL_REPORT` and the rest). None of the statistics moved to Python: only the
metadata reading and the code generation did.

---

## Layout

| Path | What it is |
|---|---|
| `tlf_studio.py` | Launcher over `python/tlf_cli.py`; with no command it runs `serve --open` |
| `index.html`, `css/`, `js/` | The browser editor (no build step, no framework). `js/tlf-version.js` is the single version source |
| `js/vendor/` | Vendored third-party files (see THIRD_PARTY_NOTICES.md) |
| `python/` | Local server, paths, validation, analysis specification, SAS generation, exports, versioning, logging |
| `data/` | The sample study: metadata, schema, templates, projects, study formats, data dictionary and `tlf_bootstrap.js` (the `file://` fallback) |
| `macros/` | The `M_*` SAS macro library the generated programs call |
| `templates/` | Reference SAS template programs, support programs, the Excel specification template, TOC workbooks and Word shell templates |
| `schemas/` | JSON schema for the CDISC ARS export |
| `user_manual/` | The user manual; edit `source/body.html` and run `source/build.py` |
| `tools/` | Maintainer tools: pre-publish check, placeholder filler, manual screenshots |
| `tests/` | Python and browser tests |

### The work folder

The application folder is read-only at run time. Everything the editor writes
goes to a per-user work folder (`python/tlf_paths.py`):

1. `TLF_STUDIO_HOME`, when set (`--portable` sets it to the application folder);
2. in a frozen build, the folder beside `TLFStudio.exe` when it is writable;
3. otherwise `%LOCALAPPDATA%\TLF Studio` on Windows,
   `~/Library/Application Support/TLF Studio` on macOS and
   `~/.local/share/tlf-studio` on Linux.

On first start the sample study files in `data/` are copied there without
overwriting anything. User state (change log, current selections, generated
programs, versions) is never seeded. State from an older install that kept data
beside the application is moved only when `TLF_STUDIO_MIGRATE=1` is set or a
`.tlf-legacy-install` marker exists; otherwise the log says what would have
been copied.

The work folder holds `data/` (including `versions/` when Git is not used),
`generated/`, `logs/`, `protocol.txt` and `user-name.txt`.

### Running without the server

`index.html` still opens straight off disk or from any static server. In that
**standalone** mode everything loads and everything is editable, but the
browser cannot write to disk: Save downloads a copy instead, and there is no
version history. A banner says so.

---

## The metadata model

`Tab_Parameters` became `reports[]`, `Row_Parameters` became `reports[].rows[]`,
joined by nesting rather than by `Tab_Number`. Every original Excel column name
is preserved in `data/tlf_schema.json` so import and export round-trip.

```json
{
  "tab_number": "Table 9.10.02.17",
  "tab_program_name": "t_ae_soc_001.sas",
  "tab_datasets": ["ADSL", "ADAE"],
  "tab_pop": ["BLMEDGRN in (1,2,3,4) and SAFFL='Y'", "... and TRTEMFL='Y'"],
  "tab_shell_template": "SOC_PT",
  "rows": [
    { "order": 1, "row_block": 1, "row_text": "Number of Subjects…",
      "row_var": "trtemfl", "row_summary": "count",
      "row_bign_where": "saffl='Y'" }
  ]
}
```

Three things to know about the shape:

- **`order` is explicit.** Row order is meaningful — it becomes `BLOCK_NUM`,
  which is passed as the `BLOCK=` parameter of `%M_AVAL_COUNT` / `%M_AVAL_SUM`
  and stored in the output variable `JM_BLOCK`, which decides reporting order.
  It is stored rather than inferred from array position so an edit cannot
  silently renumber a table.
- **Blank fields are omitted.** The TLF Studio file stays readable; both the
  Python and the JavaScript fill the gaps before reading a report.
- **`titles` and `footnotes` are optional.** Both are ordered lists on the
  report, edited first (titles) and last (footnotes) on the **Report** screen and carried on their own
  worksheets in the Excel export. See below for how they meet the study TOC.

### Titles and footnotes

Generated SAS gets its titles and footnotes from the study TOC through
`%M_TF`. The TOC supplies the printed title block, including the table number,
the `^n` split between number and title text, the population line and any
additional title lines. The title text stored in TLF Studio is used for Preview,
shells, Excel/TOC interchange and traceability, but generated SAS does not
re-issue literal `TITLE` statements after `%M_TF`. If the printed title is
wrong, correct the study TOC.

`%M_TF` publishes the highest title line it used in `&lasttitlenum.`. Any
generated title that truly needs to appear below the TOC title block must be
numbered at run time from that macro variable, for example
`title%eval(&lasttitlenum.+1)`. Generation rejects literal `TITLEn` statements
after `%M_TF` because redefining `TITLE3` would replace the TOC line that
carries the table number and clear every title below it.

For footnotes, `FOOTNOTE1` is reserved by the standard macro header. TLF Studio
footnotes, when present, are written below that reserved block.

---

## Defaulting

The generator applies exactly what `m_read_tlf_meta.sas` applied. These rules
change numbers on a report, so they are worth knowing:

| Rule | Behaviour |
| --- | --- |
| `Tab_FirstCol_NChar` | blank → `55` |
| `Tab_Page_Size` | blank → `14` (M_PGBRK's own fallback) |
| `Tab_Sort_Trt` | blank with `FREQ` → `99` if there is a total column, else `1` |
| `Tab_Pop` | one filter for several datasets → reused for each, with a warning |
| `Row_BIGN_Where` | **carried forward** from the last non-blank row in the report |
| denominator order | distinct conditions numbered **alphabetically**, not first-seen |
| `Row_Indent` | blank → `0`; blank on a label line *with* a format → `2` |
| `Row_Count_Var` | blank → `usubjid` when `Row_Var` is set |
| `Row_PCT` | blank → `Y` for count rows |
| `Row_Decimal` | blank → `0` for summary rows |

The alphabetical denominator numbering is the one that surprises people. The
SAS macro built the list with `select distinct … order by row_bign_where`, and
that order is what maps each count row to its `jm_bign<n>` dataset, so it is
reproduced exactly rather than tidied up.

`python3 tlf_studio.py normalize --report "Table 9.10.02.67"` prints the defaulted view —
what the generator actually sees, as opposed to what is stored.

---

## Validation

Errors block generation; warnings do not. Drafting incomplete metadata is
expected, so the bar for an error is "the generated SAS would be wrong or would
not run", never "a field is empty".

The rules live in `python/tlf_validate.py` and `js/tlf-validation.js`. They are
duplicated on purpose — the browser needs feedback as you type, the generator
needs enforcement without a browser — and the rule ids are identical on both
sides so the two lists can be diffed. **Change a rule in one, change it in the
other.** The Python tests cover the Python side; a mismatch shows up
as the same report reporting different findings in the two places.

---

---

## Shell templates

| `Tab_Shell_Template` | Covers | Reference |
| --- | --- | --- |
| *(blank)* | simple counts, disposition, mixed count/summary | `t_demog_001.sas`, `t_pop_001.sas` |
| `SOC_PT` | group/term counts (SOC/PT, ATC/drug, body system/term) | `t_ae_soc_pt_001.sas` |
| `PT_ONLY` | flat term counts | `t_ae_pt_001.sas` |
| `AE_SOC_PT_MAXSEV` | AE by maximum severity/toxicity/relationship | `t_ae_soc_pt_sev_001.sas` |
| `DESC_PARAM_VISIT` | descriptive statistics by parameter and visit | `t_lab_dsum_001.sas` |

`DESC_PARAM_VISIT` is marked `partial` in `data/tlf_templates.json`: it
generates, and it warns in the program header that the parameter/visit page
handling still wants a read against the reference template. Adding a template
means one entry there and one branch in `tlf_generate_sas.py`.

One deliberate difference from `t_ae_soc_pt_sev_001.sas`: that standalone
template swaps the treatment axis for the severity variable. The metadata path
keeps treatment on the columns, matching `m_read_tlf_meta.sas`, and says so in
a comment in the generated program.

---

---

## Generated SAS

Deterministic: the same TLF Studio file produces byte-identical SAS. There is
no timestamp unless you ask for one with `--timestamp`, so `generated/` diffs
cleanly in git and regenerating without changing metadata is a no-op.

A generated program is a normal SAS program — no `%m_read_tlf_meta` call, no
Excel dependency, every macro-variable branch already resolved. Row attributes
are still written as a small `row_meta` dataset, because the presentation step
ported from `%update_trans` merges them by block number and inlining that merge
would be far less readable than the table it replaces.

If a report does not validate, the generator writes a **stub** naming the
problems rather than plausible-looking SAS. A stub contains no analysis calls,
so it cannot be run by mistake.

Regenerate rather than hand-editing. Anything you change in `generated/` is
lost on the next run.

---

---

## The version store

Saving the TLF Studio file writes `data/tlf_metadata.json` in the work folder,
then records that as a version. Versions go to Git when Git can be used and to `data/versions/`
when it cannot; the rest of this section reads the same either way.

Edits stay in the editor until you save. Press Ctrl/Cmd+S and a dialog asks what changed, pre-filled with a description
worked out by comparing what you have against what was last saved — *"edited
Table 9.3.1.2.1 (+1 row)"* — and listing each affected report. Accept it or
write your own; it becomes the version's message.

The top-bar **Save** button now does the study-program-folder workflow: choose
the folder, save/version unsaved metadata, generate the checked TLFs, and write
the SAS programs plus required support programs into that folder. Existing
programs are updated in their current subfolders, new programs land at the
selected root, duplicates are reported as ambiguous, and unchanged files keep
their modified time.

The **History** tab is the record:

- versions numbered `v1`…`vN` from the oldest, so a version's name never
  changes as new ones arrive;
- newest first, the current one marked, each with its message, author,
  relative age and added/removed line counts;
- expand a version for its full timestamp, author e-mail, commit sha and
  actions;
- **View this version** shows the whole file as it was; **Compare** diffs it
  against the current file, or tick any two versions to diff them against each
  other;
- **Restore** brings a version back.

**Restore is not an undo.** It commits whatever is currently on disk first,
then checks the old version out, then commits that as a new version. History
only ever moves forward, so the state you restored away from is still there
afterwards. It is the only version-control behaviour that is safe behind a one-click
button.

Two more things the versioning does quietly:

- **It finds the right repository.** If the work folder already sits inside a
  Git repository, that one is used; otherwise one is created in the work
  folder on first save. A nested repo the outer one cannot see is how history goes
  missing without anyone noticing.
- **It refuses to clobber.** Each save carries the version the editor loaded.
  If the file moved on since — another tab, an import, a `git pull` — you are
  told and asked, rather than silently overwriting someone's work.

Versions are attributed to the name and e-mail in `user-name.txt` in the work folder (full name on
the first line, e-mail on the second), falling back to
your Git config. Set it from **⋯ → User Profile**. After a profile is saved,
that menu item displays the saved user's name.

### Versions without Git

Git is the primary store, and when it is usable nothing about the above
changes. But "usable" is more than "installed": Git can be present and still
unable to make a repository here — a read-only checkout, a network mount that
will not let Git clear its own index lock, a folder policy nobody local
controls. Both cases look identical to the person saving, so TLF Studio treats
them the same way.

When Git cannot be used, each save also writes a copy to:

```
data/versions/tlf_metadata_YYYYMMDD_HHMMSS_<seq><hash>.json
```

The timestamp is UTC, so the names sort chronologically on any machine; the
three digits after it separate saves made within the same second, and the last
three characters tie the name to the file's contents. `data/versions/index.json`
holds the descriptions, authors and line counts that a filename cannot carry —
it is a convenience, not the source of truth, and losing it does not lose the
history.

Everything else is the same. The History tab lists these versions as `v1`…`vN`
exactly as it lists commits; View, Compare and Restore all work; Restore still
snapshots what is on disk before replacing it, so history only moves forward.
The footer says `versions: local snapshots` rather than `versions on`, and the
Save dialog says where the copy goes. There is no Git-versus-files choice to
make — the editor picks, every time, and tells you which it picked.

The last 100 versions are kept, and anything older than a year is pruned after
a successful save. Installing Git later does not migrate them: new saves start
committing, and the older snapshots stay in `data/versions/` where you can
still read them.

Whichever store is in use, the live file is written first and atomically. If
versioning then fails, the save has already happened — you are told the version
did not record, never handed a half-written metadata file.

---

---

## File formats

The TLF Studio file (`data/tlf_metadata.json`) is the format on disk; export it
from History to diff, archive or hand-fix it. Excel is the interchange format.
The ARS export (`schemas/`) and the TOC workbook are outputs only.

### The Excel workbook

```
TLF Studio → Export Metadata → edit in Excel → Import Metadata… → review → (Save)
```

Eight sheets, joined on `Tab_Number`:

| Sheet | What is in it |
| --- | --- |
| `TLFs` | one row per report, one column per `Tab_*` field |
| `Rows` | every row record, keyed by its TLF |
| `Titles` | title and subtitle lines |
| `Footnotes` | footnote lines |
| `Datasets` | input datasets paired with their population filters |
| `Code Lists` | the controlled values, as a reference |
| `Study` | study-level metadata |
| `File_Info` | format, versions, counts, export time |

Nested structures get a sheet rather than a cell full of JSON, so `Row_Where`
is a cell you can edit and not a string you have to escape. Controlled-value
columns carry dropdowns; import re-checks them anyway, because Excel will let a
pasted value through a validation list without a word.

**Nothing is applied until it validates.** On import TLF Studio checks the
sheets, columns, format and schema versions, TLF identifiers, cross-sheet
references, duplicates, controlled values and data types, then shows what would
change — how many TLFs and rows are added, modified or removed — before
anything is touched. A problem is reported where it is, in terms you can act
on:

```
Rows / Excel row 18 / Row_Summary: Expected count, summ. Found "SummaryX".
```

Errors are a hard stop, not a warning to click past. Cancel leaves the study
that is open exactly as it was.

With the server running, confirming an Excel import records a version — `Imported from Excel — <file> —
18Aug2026 16:52` — so an Excel edit that turned out wrong is one Restore away.
Exporting and re-importing without editing reproduces a byte-identical metadata
file, which is also why an import's diff shows the edits and nothing else.

Unrecognised columns, and report keys the schema has never heard of, are
carried through rather than dropped, so a field added by hand survives a trip
through Excel.

The `.xlsx` handling is in `js/tlf-excel.js` (the file format) and
`js/tlf-workbook.js` (the mapping to metadata), with the review dialog in
`js/tlf-import-review.js`. The zip container is the vendored
`js/vendor/fflate.min.js` (see THIRD_PARTY_NOTICES.md), kept in the folder so
Excel works with no network and over `file://` like everything else.

**Import Metadata…** also accepts a TLF Studio `.json` file. It goes through
the same review, and is applied to the open study without saving: click Save
to keep it.

---

---

## Logs

The server writes task logs to `logs/tlf_studio_server.log` in the work folder;
About shows the path, with **Copy path**. The log records long-running work
such as Generate SAS, saving programs to a folder, downloads, restore, QC and
Git installation attempts: what ran, how many items it touched, any failed item
names, and how long the task took.

It is local troubleshooting data, not a version record. It is not served to the
browser and may contain local file paths and program names: remove those before
sharing it. Start with `TLF_STUDIO_LOG_LEVEL=DEBUG` for per-item detail.

---

## Command line reference

`python3 tlf_studio.py <command> --help` gives each command's options. The
commands an end user needs are in the manual's Command line section. The rest
are maintenance commands: `normalize`, `analysis-spec`, `toc`, `toc-check`, the
`migrate-*` commands and `set-study-status`.

`set-study-status --missing-library-datasets` marks every report whose input
datasets are missing from the library inventory. It is a developer check: it
compares the selection with `tests/fixtures/expected/template_unavailable_programs.json`,
so it needs a source checkout.

---

## Building TLFStudio.exe

```bash
python3 -m pip install -r requirements-dev.txt
pyinstaller --clean TLFStudio.spec
```

`TLFStudio.spec` bundles the application files, the shared sample-study seeds
in `data/`, the built manual pages and images (not `user_manual/source/`),
`tkinter`, `docx`, `openpyxl` and `pyreadstat`. It bundles no user state: no `generated/`,
change log, current selections, `protocol.txt`, logs or versions. In the frozen
build, Git and Python packages are never installed from inside the app; bundle
`python-docx`, `openpyxl` and `pyreadstat` at build time.

---

## Tests

The commands and what each needs are in the README's
[Running the tests](../README.md#running-the-tests). Three tests pin SHA-256
digests of the generated programs: `tests/test_legacy_names.py`,
`tests/test_macro_names.py` and `tests/test_sci_format.py`. A generator change
shows up as a digest change. Re-bless (`python3 tests/test_legacy_names.py
--bless`) only when the sample study or a template changed on purpose, and say
so in the commit message.

The browser tests (`npm run test:ui`) start TLF Studio from a temporary work
folder (`tests/ui/harness.js`) on a free local port. Set `PYTHON` if your
environment needs a specific interpreter.

---

## Adding a study

A study is registered when you save programs for it with **Save Study
Programs**; its name and program folder are kept in the work folder's
`data/studies.json`. When two or more studies are registered, a **Study Name**
list appears in the top bar to switch between them. `data/tlf_projects.json`
lists the available project metadata files.
