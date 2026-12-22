# Contributing to TLF Studio

Thank you for considering a contribution. Bug reports, documentation fixes,
new validation rules, shell types and macro improvements are all welcome.

By participating you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Ground rules

* **Discuss larger changes first.** Open an issue describing the problem and
  your proposed approach before investing in a big pull request.
* **No real study data.** Never commit sponsor names, protocol or product
  codes, subject identifiers, site paths, or anyone else's personal
  information. Use fictional values such as `DEMO-2026-001`, in fixtures
  too.
* **Keep generation deterministic.** The same metadata must always produce
  byte-identical SAS. Do not add timestamps, random values or
  machine-specific paths to generated output.
* **Traceability.** Every attribute in a generated program must come from a
  metadata field, a documented default, or a named generation-profile
  setting. Do not add hard-coded literals to emitters, and do not read
  `templates/` at generation time.

## Developer Certificate of Origin (DCO)

This project uses the [Developer Certificate of Origin 1.1](https://developercertificate.org/)
instead of a CLA. Every commit must carry a sign-off line certifying that you
wrote the change, or otherwise have the right to submit it, under the
project's license (Apache-2.0):

```
Signed-off-by: Your Name <your.email@example.com>
```

`git commit -s` adds it automatically. Pull requests with unsigned commits
cannot be merged. To fix the last commit, run `git commit --amend -s`; to fix
a branch, run `git rebase --signoff main`.

## Development setup

```bash
git clone https://github.com/sytruong7/tlf-studio.git
cd tlf-studio
python -m venv .venv
source .venv/bin/activate            # Windows: .venv\Scripts\activate
python -m pip install -r requirements-dev.txt
python tlf_studio.py                 # run the editor
```

Optional, for the browser UI tests (Node.js 18 or newer):

```bash
npm ci
npx playwright install chromium
```

## Running the tests

| Command | What it covers | Needs |
|---|---|---|
| `python tests/test_tlf_studio.py` | Server, paths, validation and API | Python |
| `python tests/test_legacy_names.py` | Generated SAS for every report, pinned by SHA-256 digest | Python |
| `python tests/test_macro_names.py`, `tests/test_sci_format.py` | Macro names and scientific formatting in generated SAS, pinned by digest | Python |
| `python tests/test_legacy_prefix.py`, `tests/test_version.py` | Naming and version consistency | Python |
| `node tests/test_api_load.js`, `node tests/test_sci_format.js` | Browser modules without a browser | Node.js 18+ |
| `npm run test:ui` | The editor in a real browser | Node.js 18+, Playwright, Chrome or Chromium |
| `python tools/prepublish_check.py` | No private terms or files | Python |
| `python user_manual/source/build.py --check` | The built manual matches its source | Python |

On Windows use `py` instead of `python`.

**Digest changes.** `test_legacy_names.py`, `test_macro_names.py` and
`test_sci_format.py` pin digests of the generated programs. If your change
alters generated SAS:

1. Use `tools/snapshot_generated.py` (below) to diff the programs before and
   after, and read every difference.
2. Re-bless (`python tests/test_legacy_names.py --bless`) only when the sample
   study or a template changed on purpose.
3. Say so, and why, in the commit message and the pull request.

`tools/snapshot_generated.py <dir>` writes every report's program to a folder,
so you can `diff -r` two runs before and after a change.

Bump `GENERATOR_VERSION` in `python/tlf_generate_sas.py` when generated SAS
changes. This marks previously generated programs as stale.

## Privacy

* No real names, e-mails, client or sponsor names, server names, paths or
  protocol numbers in code, tests, fixtures, screenshots or commit messages.
* Synthetic data uses `DEMO-…` identifiers and people such as Jane Doe
  (`jane.doe@example.com`).
* Run `python tools/prepublish_check.py` before opening a pull request.
  Maintainers also run it with the private term list (`TLF_PRIVATE_TERMS`).

## Adding a report or row field

A new metadata field must be wired through every layer:

1. Add it to `TAB_FIELDS` or `ROW_FIELDS` in `python/tlf_schema.py`, with
   `excel`, `label`, `type`, `group`, `help` and a `sas_note` that says
   exactly what it drives in generated SAS.
2. Add it to normalization in `python/tlf_validate.py`
   (`normalize_report` / `_normalize_rows` rebuild rows key by key, so a
   missing key is silently dropped) and to its browser mirror in
   `js/tlf-validation.js`.
3. Add validation rules in both places when the field has constraints.
4. Regenerate `data/tlf_schema.json` and `data/tlf_bootstrap.js`, keeping
   the existing descriptions.
5. Check that Excel import and export round-trip the new column.
6. Add a test.

## Coding style

* Python: standard library first. Keep runtime dependencies to
  `requirements.txt`. Use type hints and follow PEP 8 (4-space indent,
  lines of about 100 characters or fewer).
* Run `ruff check <changed files>` before opening a pull request.
* Format new Python code with `ruff format` using the 100-character line length in `pyproject.toml`.
* JavaScript: plain ES5-compatible browser code with no build step and no
  framework, matching the existing modules.
* SAS: keep the existing header block and modification-log style, and add a
  modification-log entry with your name when you change a macro or template.
<!-- REUSE-IgnoreStart -->
* Every new first-party source file starts with an SPDX line and a copyright
  line, for example `# SPDX-License-Identifier: Apache-2.0` and
  `# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.`.
<!-- REUSE-IgnoreEnd -->

## Pull request checklist

- [ ] The tests in the table above pass locally (the browser tests too if the UI changed).
- [ ] Digest changes, if any, are intended and explained.
- [ ] Docs updated (README, `docs/REFERENCE.md`, the manual source, rebuilt) when behaviour changes.
- [ ] `python tools/prepublish_check.py` passes.
- [ ] No real study data, credentials or personal information.
- [ ] Commits are signed off (`git commit -s`).
- [ ] `CHANGELOG.md` has an entry under "Unreleased".

## Releasing

Maintainers: see [RELEASING.md](RELEASING.md).
