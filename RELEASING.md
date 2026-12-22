# Releasing TLF Studio

For maintainers. Contributors do not need this page.

## Each release

1. Bump `js/tlf-version.js` (`version` and `released`). It is the single
   version source: About, `tlf_studio.py --version`, the manual and the
   server all read it.
2. Move the `[Unreleased]` entries in `CHANGELOG.md` under a heading
   `## [X.Y.Z] - YYYY-MM-DD`, add its compare link at the bottom, and set
   `version` and `date-released` in `CITATION.cff`. `tests/test_version.py`
   checks that all three agree.
3. Run every test (see CONTRIBUTING.md), then the pre-publish check with the
   private term list:
   ```bash
   TLF_PRIVATE_TERMS=/path/outside/the/repo/terms.txt python3 tools/prepublish_check.py
   ```
4. Rebuild the manual and check it: `python3 user_manual/source/build.py`,
   then `python3 user_manual/source/build.py --check`. If the UI changed,
   retake the screenshots first: `node tools/capture_manual_screenshots.js`.
5. Commit with a sign-off, then tag: `git tag -s vX.Y.Z -m "TLF Studio X.Y.Z"`
   and `git push origin main vX.Y.Z`.
6. Create the GitHub Release from the tag, with the changelog section as its
   notes.
7. Optional: attach a PyInstaller build (`pyinstaller --clean
   TLFStudio.spec`) with a notices file for everything it bundles (for
   example from `pip-licenses`).

## One-time repository settings

These live on GitHub, not in the repository.

- [ ] **About:** description ("Metadata editor and deterministic SAS generator
      for clinical-trial TLF shells"), topics (`clinical-trials`, `sas`,
      `cdisc`, `tlf`, `statistical-programming`, `pharma`), website (the
      manual on GitHub Pages).
- [ ] **Features:** Issues on, Wiki off; Discussions and Projects optional.
- [ ] **Branch protection for `main`:** pull request with 1 approval; the CI
      jobs and the DCO check required; linear history; no force pushes or
      deletions.
- [ ] **DCO:** install the [DCO GitHub App](https://github.com/apps/dco).
- [ ] **Code security:** Dependabot alerts and security updates, secret
      scanning, push protection, and private vulnerability reporting (which
      SECURITY.md relies on).
- [ ] **Actions secret** `TLF_PRIVATE_TERMS`: the private term list, used by
      the CI pre-publish job.
- [ ] **Actions → General:** workflow permissions "Read repository contents".
- [ ] **Pages:** deploy from `main`, folder `/`; the manual is at
      `/user_manual/index.html`.
