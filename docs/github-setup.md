# Maintainer checklist: publishing and configuring the GitHub repository

This page records the one-time steps for publishing TLF Studio on GitHub.
These settings live on GitHub, not in the repository files.

## 1. Replace placeholders

| File | Placeholder | Replace with |
|---|---|---|
| `README.md`, `CONTRIBUTING.md`, `index.html`, `CITATION.cff`, `.github/ISSUE_TEMPLATE/config.yml`, `schemas/cdisc/ars_ldm.json` (`$id`) | `<owner>` | GitHub user or organization that owns the repository |
| `CODE_OF_CONDUCT.md` | `<CONDUCT-CONTACT-EMAIL>` | A monitored e-mail address for conduct reports |
| `.github/CODEOWNERS` | `<github-username>` | Maintainer handle, then uncomment the line |

In the public export, run `python3 tools/fill_placeholders.py --owner ORG --email CONDUCT_EMAIL --username HANDLE` to set the publishing values, or add `--dry-run` to preview the changed files.

## 1b. Review the GitHub configuration

The CI workflow, issue and pull request templates, CODEOWNERS and Dependabot
configuration live in [\`.github/\`](../.github/README.md).

## 2. First commit (DCO sign-off, public identity)

Use a public commit identity. GitHub's private noreply address
(`<id>+<username>@users.noreply.github.com`, shown under **Settings → Emails**)
keeps a personal e-mail out of the history.

```bash
cd /path/to/tlf-studio-public
python3 tools/prepublish_check.py
git config user.name  "Sy Truong"
git config user.email "<id>+<username>@users.noreply.github.com"
git add -A
git status                      # review: no logs/, generated/, data/versions/, user-name.txt, *.zip
git commit -s -m "Initial public import of TLF Studio"
```

## 3. Create the repository private first

1. On GitHub, create `tlf-studio` as **Private**, with no README, license or
   .gitignore (they already exist here).
2. Push the code:
   ```bash
   git remote add origin https://github.com/sytruong7/tlf-studio.git
   git branch -M main
   git push -u origin main
   ```

## 4. Repository settings

* **About:** set the description ("Metadata editor and deterministic SAS
  generator for clinical-trial TLF shells"), topics (`clinical-trials`,
  `sas`, `cdisc`, `tlf`, `statistical-programming`, `pharma`), and the
  website (the manual, once GitHub Pages is on).
* **Features:** Issues on, Discussions optional, Wiki off, Projects optional.
* **Branches → Branch protection for `main`:**
  * require a pull request before merging, with 1 approval;
  * require status checks to pass: the *CI* jobs, once they are green (see
    step 6);
  * require linear history;
  * do not allow force pushes or deletions.
* **DCO:** install the [DCO GitHub App](https://github.com/apps/dco) and add
  its check to the required status checks.
* **Code security:** enable Dependabot alerts and security updates, secret
  scanning, push protection, and private vulnerability reporting (which
  SECURITY.md relies on).
* **Actions → General:** set workflow permissions to "Read repository
  contents".
* **Pages (optional):** deploy from branch `main`, folder `/` (the manual is
  at `/user_manual/index.html`), or move it to `docs/` first.

## 5. Final pre-publication checks

Run the release checker from the root of the fresh export. Review every
warning and resolve every failure before the first commit.

\`\`\`bash
python3 tools/prepublish_check.py
\`\`\`

Maintainers keep client-specific terms in the git-ignored `tools/prepublish_terms.txt`.

Run a secret scan before the private push, and confirm the signed-off first
commit uses the intended public identity.

\`\`\`bash
gitleaks detect --source . --no-banner
git log --format='%an <%ae>' | sort -u
\`\`\`

## 6. Before making the repository public

Complete the code-change phase:

* the local server hardening described in SECURITY.md;
* neutral names for the TOC workbooks and the Word heading style;
* neutral Word shell templates;
* no automatic `pip install`;
* user data kept outside the checkout;
* bundled fonts;
* a test suite that passes without the excluded client files.

Then confirm CI is green on `main`, mark the CI and DCO checks as required,
switch the repository to **Public**, and create the first GitHub Release
(tag `v1.0.0-beta.1`). Optionally, attach a PyInstaller build made from
`TLFStudio.spec`.
