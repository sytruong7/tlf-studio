# TLF Studio User Manual — package contents

Version and release date: see About in TLF Studio (they come from `js/tlf-version.js`, and `build.py` writes them into the manual). Meta-Xceed, Inc.

## What is in this folder

| Path | What it is |
| --- | --- |
| `index.html` | The manual's front door: cover, how to read it, contents, and the anchor router. Start here. |
| `part1-start.html` | Part 1 — Start here (getting started, help-link anchor index). |
| `part2-shell.html` | Part 2 — Orientation: top bar, TLFs navigator, report header, Details rail. |
| `part3-screens.html` | Part 3 — The six editor screens, plus scientific formatting and ADaM Datasets. |
| `part4-dialogs.html` | Part 4 — Menus and dialogs. |
| `part5-reference.html` | Part 5 — Visual language, keyboard, troubleshooting. |
| `manual.css` | The stylesheet, shared by every page and cached across them. |
| `img/` | The 19 screenshots at 2x, taken by `tools/capture_manual_screenshots.js`. Referenced, not embedded. Replace these and rebuild when the UI changes. |
| `TLF_Studio_User_Manual.html` | Kept as a redirect. Links written against the old single-file manual still resolve; anchors are forwarded to the part file that now owns them. |
| `source/head.html` | Stylesheet and document head, kept separate for editing. |
| `source/body.html` | Manual content, with screenshots referenced as `IMG:filename.png` placeholders. |
| `source/build.py` | Splits the source at the `PART` markers, extracts the stylesheet, rewrites cross-references, and writes the files above. Run `python source/build.py` from this folder; `python source/build.py --check` fails if the built files are out of date. |

### Why it is split

It was one 1.8 MB self-contained file, which is a good thing to hand someone and a poor
target for a help link — every deep link paid for the whole document before it could
scroll to its anchor. Now `manual.css` and `img/` are fetched once and cached, and a help
link loads only the part it needs. The manual is no longer
droppable as a single file, which is the trade: it needs its folder around it.

## Wiring in-app help links

The app's help controls are wired declaratively. Put `data-help="<anchor>"` on any element
and `js/tlf-help.js` opens the manual at that section, in one reusable window:

```html
<a class="help-btn" data-help="save-dialog"
   href="user_manual/index.html#save-dialog" target="_blank" rel="noopener">?</a>
```

Keep the `href` in step with `data-help` so middle-click and "open in new tab" work; for
the tab strip, `TlfHelp.point(el, anchor)` sets both.

For the six editor tabs the anchor **is** the `data-tab` value already on the segmented
control, so a single line still covers all of them:

```js
TlfHelp.point(btn, tabName);      // -> user_manual/index.html#<tabName>
```

Anchors did not change when the manual was split. Link to `index.html#<anchor>` and the
router forwards it to the part file that owns that section; the address bar ends up on the
part file, so a reader who bookmarks it gets a direct link.

| Screen | Anchor | Now lives in |
| --- | --- | --- |
| Preview | `#preview` | `part3-screens.html` |
| Report | `#report` | `part3-screens.html` |
| Rows | `#rows` | `part3-screens.html` |
| Analysis Spec | `#analysis` (alias `#analysis-spec`) | `part3-screens.html` |
| Generated SAS | `#sas` (alias `#generated-sas`) | `part3-screens.html` |
| History | `#history` (aliases `#version-history`, `#import-export`, `#tlf-studio-json-file`) | `part3-screens.html` |
| Scientific formatting toolbar | `#sci-format` | `part3-screens.html` |
| ADaM Datasets | `#adam-datasets` | `part3-screens.html` |
| Top bar | `#top-bar` | `part2-shell.html` |
| TLFs navigator | `#tlfs` (alias `#tlf-navigator`) | `part2-shell.html` |
| Report header | `#report-header` | `part2-shell.html` |
| Run Programs | `#run-programs` | `part2-shell.html` |
| Study Name | `#study-select` | `part2-shell.html` |
| Program path | `#program-path` | `part2-shell.html` |
| Details rail | `#details` (alias `#details-rail`) | `part2-shell.html` |
| File actions menu | `#file-menu` | `part4-dialogs.html` |
| Save a version | `#save-dialog` | `part4-dialogs.html` |
| Save programs to a folder | `#save-programs-folder` (alias `#save-programs-results`) | `part4-dialogs.html` |
| Save SAS TLF Macros | `#save-macros` | `part4-dialogs.html` |
| Settings | `#settings` | `part4-dialogs.html` |
| Confirmation dialogs | `#confirm-dialogs` | `part4-dialogs.html` |
| Import review | `#import-review` | `part4-dialogs.html` |
| User Profile | `#user-profile` | `part4-dialogs.html` |
| CDISC ARS Mapping Warnings | `#ars-warnings` | `part4-dialogs.html` |
| About TLF Studio | `#about` | `part4-dialogs.html` |
| Getting started | `#getting-started` | `part1-start.html` |
| Help-link anchor index | `#anchor-index` | `part1-start.html` |
| Visual language | `#visual-language` | `part5-reference.html` |
| Keyboard | `#keyboard` | `part5-reference.html` |
| Troubleshooting | `#troubleshooting` | `part5-reference.html` |

Aliases are permanent. Every form above will keep resolving; the "now lives in" column is
for readers of this file, not something a help link needs to know.

### Where the links are in the app

| Surface | Control | Anchor |
| --- | --- | --- |
| Three-dot menu | **User Manual**, above User Profile | contents |
| Editor tab strip | one `?` at the right, following the active tab | `#preview` … `#history` |
| TLFs navigator | `?` beside **+ New** | `#tlfs` |
| Save a version | `?` in the dialog heading | `#save-dialog` |
| Import review | `?` in the dialog heading | `#import-review` |
| User Profile, Settings, About and the other dialogs | `?` beside the dialog title | the dialog's own section |
| ARS mapping warnings | `?` in the dialog heading | `#ars-warnings` |

Deployment: the `user_manual` folder sits inside `tlf-studio/`, so it is served by the same
local server as the app and reachable at
`http://127.0.0.1:<port>/user_manual/index.html#<anchor>`, with no CORS or file-path
issues.

## Structure

The manual follows a three-tier progressive-disclosure pattern. Each task carries a
workflow diagram for orientation, numbered imperative steps for execution, and a tightly
cropped screenshot with numbered callout badges for validation. Edge cases and background
sit inside collapsed `<details>` blocks so the primary path stays short.

Accessibility and searchability: every screenshot has descriptive `alt` text, every
diagram is an inline SVG with `<title>` and `<desc>` and is accompanied by matching
plain-text steps, and no instruction exists only inside an image.

## Maintenance

When the UI changes, recapture the affected file in `img/` at the same crop and rerun
`python source/build.py`. Callout badges are positioned as percentages in `body.html`, so
they survive a recapture at a different resolution but need adjusting if the crop
boundaries move. Badges sit one badge-diameter above the control they mark — that offset
is `.cal`'s `translateY(-26px)` in `source/head.html`, not per-badge, so a badge that needs
to sit somewhere else carries its own inline `transform`.

Adding a part means adding a `<!-- ==== PART n ==== -->` marker to `body.html` and a row to
`PARTS` in `build.py`. Anchors are discovered from the source, so new sections need no
registration anywhere.

Screenshots were taken in the light palette. TLF Studio switches to its dark palette from
18:00 Pacific, so a reader working in the evening will see the same layout in different
colours; this is noted in the manual under Visual language.
