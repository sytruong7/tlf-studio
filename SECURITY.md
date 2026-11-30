# Security policy

## Supported versions

| Version | Supported |
|---|---|
| Latest release on `main` (1.0.0-beta.1) | Yes |
| Older snapshots | No |

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

Report them privately through GitHub's
[private vulnerability reporting](../../security/advisories/new): the
**Security** tab, then **Report a vulnerability**. Include the version or
commit, steps to reproduce, and the impact you observed. We aim to acknowledge
reports within 5 working days and to agree a disclosure timeline with you.

## Security model

TLF Studio is a **local, single-user desktop tool**. Its design assumes the
machine and its browser are trusted.

* `python tlf_studio.py` starts an HTTP server bound to **127.0.0.1**
  (default port 8770). It is not intended to be reachable from other
  machines. Do not run it with `--host 0.0.0.0`, or behind a reverse proxy,
  on a shared or networked host.
* The server reads and writes files in the application folder: metadata,
  generated SAS, version snapshots, logs and `user-name.txt`. It writes SAS
  programs only into a folder the user chooses in the editor.
* The server has **no authentication**. Until request-origin and session-token
  checks are added (see the roadmap below), any web page open in the same
  browser could, in principle, send requests to the local server while it
  is running. Stop the server when you are not using it.
* `python tlf_studio.py --install-git` (and the matching button in the editor)
  runs your operating system's package manager (`winget`, `brew`, `apt` and
  similar, non-interactively) to install Git. It runs **only** when you ask
  for it explicitly.
* Generated SAS programs execute in your SAS session with your permissions.
  Review generated code before running it, as you would any program.

## Hardening roadmap

These items are planned before the first stable release:

1. Validate `Host` and `Origin` headers and require a per-session token on
   every `/api/` request (protection against CSRF and DNS rebinding).
2. Serve only the editor's static assets. Stop serving source, template,
   macro and log files over HTTP.
3. Keep user data and version history in a per-user data directory, outside
   the source checkout.
4. Remove the automatic `pip install` of `python-docx` at startup and print
   installation instructions instead.
5. Bundle the fonts locally so the editor makes no third-party network
   requests.
