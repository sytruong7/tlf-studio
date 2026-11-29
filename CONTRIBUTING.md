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

Optional, for the browser UI test:

```bash
npm ci
npx playwright install chromium
```

## Running the tests

```bash
python tests/test_tlf_studio.py            # full regression suite (no pytest needed)
python tests/test_tlf_studio.py --bless    # rewrite the SAS fixtures after an intentional change
npm run test:ui                            # browser selection/download checks
```

The suite checks normalization rules, validation severities, generated SAS for
every supported shell type against checked-in fixtures (byte for byte),
versioning, the server API and the exports.

**Fixture changes.** If your change alters generated SAS on purpose:

1. Run the suite and read every fixture diff it prints.
2. If each difference is intended, run `--bless`.
3. Mention the regenerated fixtures and the reason in your pull request.

`python tests/test_legacy_names.py --bless` rewrites the generated-SAS hash fixture after an intended change.

`tools/snapshot_generated.py <dir>` writes every report's program to a folder,
so you can `diff -r` two runs before and after a change.

Bump `GENERATOR_VERSION` in `python/tlf_generate_sas.py` when generated SAS
changes. This marks previously generated programs as stale.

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
* JavaScript: plain ES5-compatible browser code with no build step and no
  framework, matching the existing modules.
* SAS: keep the existing header block and modification-log style, and add a
  modification-log entry with your name when you change a macro or template.
* Every new first-party source file starts with an SPDX line, for example
  `# SPDX-License-Identifier: Apache-2.0`.

## Pull request checklist

- [ ] Tests pass locally (`python tests/test_tlf_studio.py`).
- [ ] Fixture changes, if any, are explained.
- [ ] Docs updated (README, `docs/USER_GUIDE.md`, `user_manual/`) when behaviour changes.
- [ ] No real study data, credentials or personal information.
- [ ] Commits are signed off (`git commit -s`).
- [ ] `CHANGELOG.md` has an entry under "Unreleased".
