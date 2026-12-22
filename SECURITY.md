# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x betas (the latest release on `main`) | Yes |
| Older snapshots | No |

The current version is in `js/tlf-version.js` and in TLF Studio's About dialog.

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

Report them privately through GitHub's private vulnerability reporting:
<https://github.com/sytruong7/tlf-studio/security/advisories/new> (the
**Security** tab, then **Report a vulnerability**). If that page is not
available, e-mail <!-- OWNER: project security alias, not a personal address -->.
Include the version or commit, steps to reproduce, and the impact you observed.
We aim to acknowledge reports within 5 working days and to agree a disclosure
timeline with you.

## Security model

TLF Studio is a **local, single-user desktop tool**. Its design assumes the
machine and the person using it are trusted.

* **Loopback only.** `python tlf_studio.py` starts an HTTP server bound to
  `127.0.0.1` (default port 8770, or the next free port up to 8819). A
  non-loopback `--host` is refused unless `--allow-remote` is also given. Do
  not do that on a shared or networked host.
* **Session token.** Each start creates a random token. The server writes it
  into the editor page as `<meta name="tlf-token">`, and every `/api/` request
  must send it in the `X-TLF-Token` header.
* **Host and Origin checks.** Every request must carry a `Host` header for the
  bound loopback address and port (protection against DNS rebinding). POST
  requests with a foreign `Origin` are refused, and must be
  `application/json`, with a size limit.
* **Static allow-list.** Only the editor's own files are served: `index.html`
  and its icons, `css/`, `js/`, `schemas/`, the built manual pages and images
  in `user_manual/` (not its source), the sample data files the editor loads,
  generated `.sas` programs and the support programs. Python source, macros,
  logs and other work-folder files are not served.
* **Where data is written.** Metadata, version history, generated programs and
  logs go to a per-user work folder: `%LOCALAPPDATA%\TLF Studio` on Windows,
  `~/Library/Application Support/TLF Studio` on macOS,
  `~/.local/share/tlf-studio` on Linux. `TLF_STUDIO_HOME` or `--portable`
  changes it. SAS programs and macros are written only into folders you choose
  in the editor.
* **No network calls, no telemetry.** The editor and server make no outbound
  requests; fonts are bundled. Nothing is reported anywhere.
* **Installs only on request.** The launcher never runs `pip`. It reports a
  missing package and the command to install it. `--install-git` and
  `--install-pyreadstat` (and the editor's **Install Git** button) run a
  package manager only when you ask for it.
* Generated SAS programs execute in your SAS session with your permissions.
  Review generated code before running it, as you would any program.

## Implemented protections

The hardening items planned for the first public release are built:

1. Host and Origin validation and a per-session token on every `/api/` request.
2. A static-file allow-list; source, template, macro and log files are not
   served.
3. A per-user work folder outside the source checkout.
4. No automatic `pip install`; missing packages are reported with instructions.
5. Fonts bundled locally, so the editor makes no third-party requests.

## Known limitations

* Any process running as you on the same machine can read the token from the
  editor page and call the API. The server protects against web pages and
  other machines, not against local software.
* There are no user accounts or permissions: whoever can reach the editor can
  change and save the study.
* Traffic is plain HTTP over the loopback interface.
