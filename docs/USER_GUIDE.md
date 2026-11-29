# TLF Studio

A metadata editor for table, listing and figure shells, and a SAS generator
that consumes it.

It replaces two things:

| Was | Is now |
| --- | --- |
| `templates/TLF_Spec_Template.xlsx` — three sheets, edited in Excel | the TLF Studio file (`data/tlf_metadata.json`), edited in `index.html` |
| `macros/m_read_tlf_meta.sas` — reads that workbook at run time and generates code by parsing its own SAS log | `python/` — reads the TLF Studio file, resolves every branch up front and writes a plain SAS program |

The generated programs call the macros in `macros/` with unprefixed keyword parameters
(`M_BIGN`, `M_AVAL_COUNT`, `M_AVAL_SUM`, `M_PGBRK`, `M_AVAL_REPORT` and
the rest). None of the statistics moved to Python — only the metadata reading
and the code generation did.

---

## Quick start

```bash
cd TLF_Studio
python tlf_studio.py
```

That is the whole command. It starts the local server and opens the editor in
your browser. Edits write straight to `data/tlf_metadata.json`. The top-bar
**Save** button chooses a study program folder, records a version when there
are unsaved edits, generates the checked SAS programs, and writes them into
that folder. Ctrl/Cmd+S saves the TLF Studio file only.

Startup uses port `8770` when it is free. If that port is already in use, the
launcher checks `8771`, `8772`, and so on through `8819`, reporting each busy
port before starting on the first available one. An explicit `--port` value is
used as given.

The same script takes everything else:

```bash
python tlf_studio.py --port 9000                # serve on another port
python tlf_studio.py --no-open                  # serve without opening a browser
python tlf_studio.py import                     # workbook -> TLF Studio file
python tlf_studio.py list                       # inventory + validation state
python tlf_studio.py validate
python tlf_studio.py generate --all
python tlf_studio.py generate --report "t-teae-soc-saf"
python tlf_studio.py normalize --report "Table 9.1.1.1"
```

`tlf_studio.py` is a launcher over `python/tlf_cli.py`, which still works if
you prefer the explicit path — the only difference is that the launcher
defaults to `serve --open`.

On Windows, TLF Studio opens in a Microsoft Edge app window: no address bar, no
tabs, and its own taskbar entry. Use `Ctrl+R` or `F5` to reload, since there is
no reload button. Closing the window does not stop the server; the console still
needs `Ctrl+C`. On macOS and Linux the editor opens in your default browser as
before, and Windows machines without Edge fall back to the same behaviour.

Requirements: Python 3.9+. Git is recommended but not required — without it,
versions are kept as dated files instead (see below). Excel import/export and
TOC creation use `openpyxl`. Word TLF shell generation uses `python-docx`; the
launcher checks it at startup and, when needed, installs it into the same
Python interpreter with `python -m pip install python-docx`. The server is
`http.server` from the standard library; the browser side has no build step.

When running as `TLFStudio.exe`, bundled application files are read from the
PyInstaller resource folder, while user state is written to a durable work
folder. TLF Studio uses `%TLF_STUDIO_HOME%` when it is set, otherwise the
folder beside `TLFStudio.exe` when that is writable, otherwise
`%LOCALAPPDATA%\TLF Studio` on Windows (`~/Library/Application Support/TLF
Studio` on macOS, `~/.local/share/tlf-studio` on Linux). First launch seeds
`data/`, `generated/`, and `user-name.txt` into that work folder without
overwriting existing files. Logs, protocol number, versions, current
selections, edits, and generated SAS programs live there and survive restarts.

### If Git is missing

TLF Studio checks for Git at startup, not at the moment you press Save, and
says so in a banner:

> Git is not available here, so every save keeps a dated copy in
> `data/versions/` instead. History, compare and restore all work.

Nothing is lost and nothing is switched off: saves are still versioned, just as
files rather than commits (see
[Versions without Git](#versions-without-git)). The banner offers
**Install Git**, which runs the right thing for the machine (`brew` or
`xcode-select --install` on macOS, `winget` on Windows, `apt`/`dnf`/`yum`/`apk`
on Linux). When there is no package manager to drive, it shows the steps
instead. Once Git appears, TLF Studio turns version history on without losing
what you were editing.

Choosing **Continue without Git** remembers that acknowledgement in
`data/git_usage.json`, so the missing-Git banner does not reappear on later
TLF Studio launches or if the server starts on a different port. This does not
disable Git: if Git becomes available later, TLF Studio uses it automatically.
Delete `data/git_usage.json` to reset the acknowledgement and show the banner
again the next time Git is unavailable.

`python tlf_studio.py --install-git` does the same from the command line.

**Git never installs on its own.** Startup only *detects* Git; installing Git
always takes an explicit button press or that flag. System installers want the
network, and sometimes an administrator, and neither belongs in a side effect
of opening an editor. On Linux the Git installer uses `sudo -n` — if the
machine wants a password, TLF Studio hands you the exact command rather than
hanging while it waits for one it cannot collect. Python package dependencies
are different: the launcher may install `python-docx` automatically because it
is required for Word shell export and is installed into the Python interpreter
that is already running TLF Studio.

In the frozen `TLFStudio.exe` build, Git and Python packages are not installed
from inside the app. Bundle `python-docx` and `openpyxl` into the build; if Git
is missing, the app shows manual install steps instead of launching a package
manager.

### Running without the server

`index.html` still opens straight off disk or from any static server. In that
**standalone** mode everything loads and everything is editable, but the
browser cannot write to disk: Save downloads a copy instead, and there is no
version history. A banner says so, and points at `python tlf_studio.py`. It is
a fallback, not the way to work.

---

## Layout

```
TLF_Studio/
  tlf_studio.py         START HERE -- `python tlf_studio.py` opens the editor
  index.html            the editor
  css/
    tlf-studio.css      tokens, chrome, editor components
    theme.css           dark overrides (link after tlf-studio.css)
  js/
    tlf-studio.js       app: navigation, editing, saving, generation
    tlf-api.js          server client, and the standalone fallback
    tlf-fields.js       grouped, collapsible field containers
    tlf-grid.js         the row grid
    tlf-history.js      version list, diff and restore
    tlf-validation.js   validation, mirroring python/tlf_validate.py
    tlf-excel.js        .xlsx reading and writing
    tlf-workbook.js     metadata <-> worksheets, driven by the schema
    tlf-import-review.js the validate-and-confirm gate before an import
    vendor/fflate.min.js zip container for .xlsx (MIT), the only
                        third-party file in the tool
  favicon.svg         browser tab mark, same drawing as the nav logo
  apple-touch-icon.png the same mark as a raster, for iOS
  data/
    tlf_metadata.json   THE TLF STUDIO FILE -- the source of truth
    tlf_schema.json     field definitions, labels, defaults, editor types
    tlf_templates.json  shell template definitions and generator hints
    tlf_projects.json   available projects
    tlf_change_log.json import/edit history
    tlf_bootstrap.js    generated file:// fallback for the four files above
    versions/           dated copies, only when Git cannot be used
  python/
    tlf_schema.py       field definitions, defaults, allowed values
    tlf_import_excel.py workbook -> TLF Studio file
    tlf_validate.py     normalisation and validation
    tlf_generate_sas.py SAS generation
    tlf_git.py          Git versioning (modelled on DoLoup's), and detecting
                        or installing Git itself
    tlf_log.py          local task logging for debugging long operations
    tlf_versions.py     dated-file versioning, used when Git cannot be
    tlf_server.py       the local editing server
    tlf_cli.py          command line entry point (../tlf_studio.py wraps it)
  user-name.txt         version author: name on line 1, e-mail on line 2
  generated/            generated SAS, safe to delete and rebuild
  logs/                 local task logs, ignored by Git and not served
  tests/
    test_tlf_studio.py  regression tests
    fixtures/           sample metadata + expected SAS per shell type
  docs/                 user guide, decision records, GitHub setup
  macros/  templates/   unchanged; the generated programs call into these
```

In source mode, state stays inside `TLF_Studio/`. In the EXE build, state lives
in the work folder described above so it is not lost when PyInstaller removes
its temporary resource folder. The tool can be moved or served on its own.

## Building TLFStudio.exe

Use the spec file so bundled data stays intentional:

```bash
python tlf_studio.py generate --all
pyinstaller --clean TLFStudio.spec
```

`TLFStudio.spec` includes `tkinter`, `docx`, and `openpyxl`, bundles `schemas/`
only when it exists, and excludes `protocol.txt`, `logs/`, and
`data/versions/`. The bundled `generated/` folder is only a first-run seed; the
live generated programs and `tlf_generation_manifest.json` are kept in the
work folder. Build from a clean, current `generated/` folder with the protocol
number intended for the release so first launch does not need to regenerate
everything.

---

## Logs

The local server writes task logs to `logs/tlf_studio_server.log`. The log
records long-running work such as Generate SAS, saving programs to a folder,
downloads, restore, QC, and Git installation attempts: what ran, how many
items it touched, any failed item names, and how long the task took.

This file is local troubleshooting data, not a version record. It is ignored by
Git, not served by the browser, and may contain local file paths and SAS
program names. To include more per-item detail while debugging, start TLF
Studio with `TLF_STUDIO_LOG_LEVEL=DEBUG`.

---

## The metadata model

`Tab_Parameters` became `reports[]`, `Row_Parameters` became `reports[].rows[]`,
joined by nesting rather than by `Tab_Number`. Every original Excel column name
is preserved in `data/tlf_schema.json` so import and export round-trip.

```json
{
  "tab_number": "Table 9.3.1.2.1",
  "tab_program_name": "t-TEAE-SOC-SAF",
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
  report, edited at the bottom of the **Report** tab and carried on their own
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

`python tlf_studio.py normalize --report "…"` prints the defaulted view —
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
other.** `tests/test_tlf_studio.py` covers the Python side; a mismatch shows up
as the same report reporting different findings in the two places.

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

## The editor

The name beside **TLF Studio** in the top-left is yours: click it, type, press
Enter. It shows in the browser tab too — the tab reads `TLF Studio - <label>`,
or just `TLF Studio` if you clear it. Handy when two studies are open in two
windows. It defaults to `Meta-Xceed, Inc.` and is remembered per browser in
`localStorage`, deliberately **not** in the TLF Studio file — renaming a
caption should not dirty your metadata, trigger a save, or create a version.
The product name itself is fixed.

Three columns, and the layout follows from what you are doing:

**Left — the navigator.** Every report, searchable across TLF number, program
name, dataset and row text. Group by shell template, by dataset, by validation
state, or not at all. A coloured dot per report says whether it is ready to
generate. The footer counts reports, rows and open issues.

**Centre — the selected report,** in six tabs:

| Tab | What it holds |
| --- | --- |
| Report | Report metadata in collapsible labelled containers: Titles, Identification, Data and population, Treatment columns, Layout and reporting, Footnotes. Titles come first because it is what a new TLF is written around; footnotes sit last, where they sit on the page. Each header shows how many of its fields are filled, so a collapsed container still tells you something. |
| Rows | The Excel-like grid: inline editing, add / duplicate / delete, move, drag to reorder, filter, and a toggle between the working columns and all eighteen. |
| Preview | The approximate shell, with indentation and label lines resolved, laid out the way the page reads: title lines above, footnotes below. Both are the report's own titles and footnotes, following an edit as you make it. A report that defines none says so rather than showing a gap — the study TOC supplies them, and TLF Studio cannot see it. |
| Generated SAS | The generated program, with a button to regenerate it. |
| History | Every saved version. |
| File | This report as stored, plus import and export. |

**Right — what you need while editing.** On the Rows tab the top card is the
**row inspector**: the selected row's eighteen fields in their own containers
(Structure, Analysis, Display) with the help text from the workbook's Info
sheet, so nothing is reachable only by scrolling the grid sideways. Below it,
always: the report summary, the validation findings (click one to jump to the
field or row it is about), and the last few versions.

Below 1240px the right rail moves under the editor; below 1080px the navigator
becomes a drawer behind the burger; below 640px each grid row becomes a stacked
card so a phone can edit without a sideways scroll.

---

## Saving and version history

Saving the TLF Studio file writes `data/tlf_metadata.json`, then records that
as a version. Versions go to Git when Git can be used and to `data/versions/`
when it cannot; the rest of this section reads the same either way.

Press Ctrl/Cmd+S and a dialog asks what changed, pre-filled with a description
worked out by comparing what you have against what was last saved — *"edited
Table 9.3.1.2.1 (+1 row)"* — and listing each affected report. Accept it or
write your own; it becomes the version's message.

The top-bar **Save** button now does the study-program-folder workflow: choose
the folder, save/version unsaved metadata, generate the checked TLFs, and write
the SAS programs plus required support programs into that folder. Existing
programs are updated in their current subfolders, new programs land at the
selected root, duplicates are reported as ambiguous, and unchanged files keep
their modified time.

The **History** tab is the record. It is modelled directly on how DoLoup
presents Git history for the files it manages:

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
afterwards — the same three-step sequence DoLoup's rollback handler uses, and
the only version-control behaviour that is safe behind a one-click button.

Two more things the versioning does quietly:

- **It finds the right repository.** If `TLF_Studio/` already sits inside a Git
  repository, that one is used; otherwise one is created in `TLF_Studio/` on
  first save. A nested repo the outer one cannot see is how history goes
  missing without anyone noticing.
- **It refuses to clobber.** Each save carries the version the editor loaded.
  If the file moved on since — another tab, an import, a `git pull` — you are
  told and asked, rather than silently overwriting someone's work.

Versions are attributed to the name and e-mail in `user-name.txt` (full name on
the first line, e-mail on the second — DoLoup's convention), falling back to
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

## Import and export

In the **File** tab and the **⋯** menu. They are for moving metadata between
machines, bulk-editing it in Excel, or taking a copy — not for saving work,
which is why they are not on the toolbar.

Two formats. **Excel** is the interchange format, and the one to reach for when
a change is easier to make across forty rows than one field at a time. **JSON**
is the format on disk — export that to diff it, archive it, or hand-fix it.

### The Excel round trip

```
TLF Studio → Export a copy (Excel) → edit in Excel → Import → review → Save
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

Confirming an import records a version — `Imported from Excel — <file> —
18Aug2026 16:52` — so an Excel edit that turned out wrong is one Restore away.
Exporting and re-importing without editing reproduces a byte-identical metadata
file, which is also why an import's diff shows the edits and nothing else.

Unrecognised columns, and report keys the schema has never heard of, are
carried through rather than dropped, so a field added by hand survives a trip
through Excel.

The `.xlsx` handling is in `js/tlf-excel.js` (the file format) and
`js/tlf-workbook.js` (the mapping to metadata), with the review dialog in
`js/tlf-import-review.js`. The only third-party file in the tool is
`js/vendor/fflate.min.js`, the zip container, kept in the folder so Excel works
with no network and over `file://` like everything else.

Import still accepts a TLF Studio `.json` file, unchanged.

---

## Tests

```bash
python tests/test_tlf_studio.py          # run
python tests/test_tlf_studio.py --bless  # rewrite the SAS fixtures
npm install                             # once, installs Playwright
npm run test:ui                         # browser selection/download checks
```

No third-party runner, so it runs anywhere Python does. It covers the
defaulting rules, the validation severities, determinism, the generated SAS for
every supported shell type against a checked-in fixture, and a full versioning
round-trip (save, history, view-at-version, restore, and the pre-restore
snapshot) against a scratch repository. A generator change shows up as a
fixture diff — read it, then `--bless` it.

The browser test starts TLF Studio on a throwaway local port and verifies the
left-panel TLF checkboxes, row checkboxes, Download TOC, Download TLF Shells,
selected-row payloads, the all-rows-cleared message, and console cleanliness.
Set `PYTHON`, `TLF_TEST_PORT`, or `CHROME_PATH` if your environment needs a
specific runtime, port, or browser binary.

---

## Adding a study

`data/tlf_projects.json` lists the available projects and the TLF Studio file
each one points at. Today there is one; the project selector in the nav is
disabled until there is a second. Adding another study is a data change, not a
UI change.
