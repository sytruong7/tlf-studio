#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
"""Assemble the TLF Studio user manual into a small set of linked HTML files.

The manual used to be one 1.8 MB file with every screenshot base64-embedded.
That is a fine artefact to hand someone, but a poor target for in-application
help links: every deep link paid the cost of the whole document before it could
scroll to its anchor.

Run `python source/build.py` from the user_manual folder. Output, written
beside img/:

    index.html            cover, how to read, contents, anchor router
    part1-start.html      Part 1  Start here
    part2-shell.html      Part 2  Orientation - the application shell
    part3-screens.html    Part 3  The six editor screens
    part4-dialogs.html    Part 4  Menus and dialogs
    part5-reference.html  Part 5  Reference
    manual.css            the stylesheet, shared and cached across all of them

`python source/build.py --check` builds into a temporary folder and fails if
the result differs from the files checked in, so a hand-edited part file or a
forgotten rebuild is caught. The version shown in the footer and wherever the
source says {{version}} comes from js/tlf-version.js. Output is written with
LF line endings on every operating system.

Anchors are unchanged. Every section keeps the id it always had, so a link
written as `#report` still resolves - it simply lives in part3-screens.html
now. Cross-references inside the manual are rewritten automatically, and both
index.html and the old TLF_Studio_User_Manual.html carry a router that forwards
any anchor to the file that now owns it, so every link ever published keeps
working.
"""
import argparse
import filecmp
import pathlib
import re
import sys
import tempfile

HERE = pathlib.Path(__file__).parent      # user_manual/source
ROOT = HERE.parent                        # user_manual (output folder; --check moves it)
SOURCE_ROOT = ROOT
IMG = SOURCE_ROOT / "img"
APP_ROOT = SOURCE_ROOT.parent             # the TLF Studio folder


def read_version():
    """Version and release date from js/tlf-version.js (the single source)."""
    text = (APP_ROOT / "js" / "tlf-version.js").read_text(encoding="utf-8")
    found = {key: re.search(rf"\b{key}\s*:\s*'([^']*)'", text)
             for key in ("version", "released")}
    return {key: (m.group(1) if m else "") for key, m in found.items()}


VERSION = read_version()
VERSION_TEXT = (f"Version {VERSION['version']} · released {VERSION['released']}"
                if VERSION["version"] else "Version unknown")
BODY = (HERE / "body.html").read_text(encoding="utf-8").replace(
    "{{version}}", VERSION_TEXT)
HEAD = (HERE / "head.html").read_text(encoding="utf-8")

# --------------------------------------------------------------------------
# The parts, in order. Position matches the PART markers in body.html.
# --------------------------------------------------------------------------
PARTS = [
    ("part1-start.html",     "1", "Start here"),
    ("part2-shell.html",     "2", "Orientation — the application shell"),
    ("part3-screens.html",   "3", "The six editor screens"),
    ("part4-dialogs.html",   "4", "Menus and dialogs"),
    ("part5-reference.html", "5", "Reference"),
]
INDEX = "index.html"
LEGACY = "TLF_Studio_User_Manual.html"


# --------------------------------------------------------------------------
# Source splitting and anchor bookkeeping
# --------------------------------------------------------------------------
def split_source(body):
    """Return (front matter, {part file: html}) split on the PART markers."""
    hits = list(re.finditer(r"<!-- =+ PART (\d) =+ -->", body))
    if len(hits) != len(PARTS):
        raise SystemExit(f"expected {len(PARTS)} part markers, found {len(hits)}")
    front = body[: hits[0].start()]
    chunks = {}
    for i, hit in enumerate(hits):
        end = hits[i + 1].start() if i + 1 < len(hits) else len(body)
        chunks[PARTS[i][0]] = body[hit.end(): end]
    return front, chunks


ID_RE = re.compile(r'<(?:section|span|div)[^>]*\bid="([A-Za-z0-9_-]+)"')


def anchor_map(front, chunks):
    """anchor id -> file that now contains it (section ids and alias spans)."""
    amap = {aid: INDEX for aid in ID_RE.findall(front)}
    for fname, _, _ in PARTS:
        for aid in ID_RE.findall(chunks[fname]):
            amap.setdefault(aid, fname)
    return amap


def retarget(html, amap, self_file):
    """Rewrite in-document href="#x" to point at whichever file now holds x."""
    def sub(match):
        aid = match.group(1)
        target = amap.get(aid)
        if target is None or target == self_file:
            return f'href="#{aid}"'
        return f'href="{target}#{aid}"'
    return re.sub(r'href="#([A-Za-z0-9_-]+)"', sub, html)


def js_map(amap):
    """The anchor table the router ships, minus anchors that live on index."""
    body = ",".join(f'"{k}":"{v}"' for k, v in sorted(amap.items())
                    if v != INDEX)
    return "{" + body + "}"


# --------------------------------------------------------------------------
# Page chrome
# --------------------------------------------------------------------------
def extract_css(head):
    m = re.search(r"<style>(.*?)</style>", head, re.S)
    if not m:
        raise SystemExit("no <style> block in head.html")
    return m.group(1).strip() + "\n"


EXTRA_CSS = """
/* ---- multi-file chrome ------------------------------------------------- */
/* Added by build.py. The manual is a set of linked files rather than one
   document, so it needs a way back to the contents and on to the next part. */
.partnav{display:flex;justify-content:space-between;gap:16px;flex-wrap:wrap;
  margin:44px 0 0;padding-top:20px;border-top:1px solid var(--line);
  font-size:14px;font-weight:600}
.partnav a{color:var(--muted);text-decoration:none}
.partnav a:hover{color:var(--ink)}
.partnav-next{margin-left:auto;text-align:right}
.toc a.is-here{color:var(--ink);font-weight:600;
  border-left:2px solid var(--pink);margin-left:-9px;padding-left:7px}
.partlist a{display:block;padding:7px 0;border-bottom:1px solid var(--line);
  color:var(--ink);text-decoration:none;font-size:14.5px}
.partlist a:last-child{border-bottom:0}
.partlist a:hover{color:var(--pink)}
.partlist b{font-family:'IBM Plex Mono',monospace;font-size:12.5px;
  letter-spacing:.04em;color:var(--muted);margin-right:10px}
@media print{.partnav{display:none}}
"""

HEAD_TMPL = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{desc}">
<link rel="stylesheet" href="../css/fonts.css">
<link rel="stylesheet" href="manual.css">
{extra}</head>
<body>
"""

ROUTER = """<script>
/* Section anchors moved into part files when the manual was split. Any link
   that still names this page with a section anchor is forwarded to the file
   that now owns that section, so every anchor ever published keeps resolving.
   replace() rather than assign() so the reader's Back button is not trapped. */
(function () {
  var MAP = __MAP__;
  function route() {
    var id = decodeURIComponent(location.hash.replace(/^#/, ''));
    if (!id || document.getElementById(id)) return;
    var target = MAP[id];
    if (target) location.replace(target + '#' + id);
  }
  route();
  window.addEventListener('hashchange', route);
})();
</script>
"""

FOOTER_TMPL = """<footer>
  <span>TLF Studio User Manual · __VERSION__</span>
  <span>© 2026 Sy Truong and Meta-Xceed, Inc.</span>
</footer>
"""
FOOTER = FOOTER_TMPL.replace("__VERSION__", VERSION_TEXT)


def toc_for(amap, self_file):
    """The contents rail, every entry pointed at its owning file."""
    nav = re.search(r'<nav class="toc".*?</nav>', BODY, re.S).group(0)
    nav = retarget(nav, amap, self_file)
    # Mark the entries that live on this page, so the rail shows where you are.
    nav = re.sub(r'<a href="#([A-Za-z0-9_-]+)">',
                 lambda m: f'<a class="is-here" href="#{m.group(1)}">'
                 if self_file != INDEX else m.group(0), nav)
    return nav


def part_nav(i):
    """Previous / next strip at the foot of a part file."""
    if i == 0:
        prev = ("index.html", "Contents")
    else:
        f, n, t = PARTS[i - 1]
        prev = (f, f"Part {n} · {t}")
    if i + 1 < len(PARTS):
        f, n, t = PARTS[i + 1]
        nxt = (f, f"Part {n} · {t}")
    else:
        nxt = ("index.html", "Contents")
    return ('<nav class="partnav" aria-label="Manual parts">\n'
            f'  <a class="partnav-prev" href="{prev[0]}">‹ {prev[1]}</a>\n'
            f'  <a class="partnav-next" href="{nxt[0]}">{nxt[1]} ›</a>\n'
            '</nav>')


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------
def build():
    (ROOT / "manual.css").write_text(extract_css(HEAD) + EXTRA_CSS,
                                     encoding="utf-8", newline="\n")
    print(f"  {'manual.css':<24} "
          f"{len((ROOT / 'manual.css').read_text(encoding='utf-8')) // 1024:>5} KB")

    front, chunks = split_source(BODY)
    amap = anchor_map(front, chunks)
    router = ROUTER.replace("__MAP__", js_map(amap))

    # ---- index.html: masthead, how to read, contents, part list ----
    front = retarget(front, amap, INDEX)
    nav = re.search(r'<nav class="toc".*?</nav>', front, re.S).group(0)
    inner = front.split("<main>", 1)[1].replace(nav, "", 1)

    partlist = "\n".join(
        f'    <a href="{f}"><b>Part {n}</b>{t}</a>' for f, n, t in PARTS)
    html = HEAD_TMPL.format(
        title="TLF Studio — User Manual",
        desc="Task-based user manual for TLF Studio, with per-screen anchors "
             "for in-application help links.",
        extra=router,
    )
    html += ('<div class="wrap">\n' + toc_for(amap, INDEX) + "\n<main>\n"
             + inner
             + '\n<section id="parts">\n  <div class="screen">\n'
               '    <div class="eyebrow"><span class="dot"></span>The manual</div>\n'
               '    <h3>Five parts</h3>\n'
               '    <p class="lede">Each part is its own file, so a help link\n'
               '      opens only the pages it needs.</p>\n'
               '    <div class="partlist">\n' + partlist + "\n    </div>\n"
               "  </div>\n</section>\n"
             + FOOTER + "</main>\n</div>\n</body>\n</html>\n")
    write(ROOT / INDEX, html)

    # ---- the five part files ----
    for i, (fname, num, title) in enumerate(PARTS):
        html = HEAD_TMPL.format(
            title=f"Part {num} · {title} — TLF Studio User Manual",
            desc=f"Part {num} of the TLF Studio user manual: {title}.",
            extra="",
        )
        html += ('<div class="wrap">\n' + toc_for(amap, fname) + "\n<main>\n"
                 + '<div class="part"><div class="part-num">'
                 + f'Part {num}</div><h2 class="part-t">{title}</h2></div>\n'
                 + strip_part_header(retarget(chunks[fname], amap, fname))
                 + "\n" + part_nav(i) + "\n" + FOOTER
                 + "</main>\n</div>\n</body>\n</html>\n")
        write(ROOT / fname, html)

    # ---- legacy single-file name kept as a router ----
    html = HEAD_TMPL.format(
        title="TLF Studio — User Manual",
        desc="The TLF Studio user manual has moved to index.html.",
        extra=router + "<script>\n"
        "/* No anchor at all: this is someone opening the old file directly. */\n"
        "if (!location.hash) location.replace('index.html');\n</script>\n",
    )
    html += ('<div class="wrap"><main>\n<section><div class="screen">\n'
             '  <h3>The manual has moved</h3>\n'
             '  <p class="lede">It is now a set of linked files, so a help link\n'
             '    opens in a fraction of the time. Every anchor still works and\n'
             '    is forwarded automatically. Continue to the\n'
             '    <a class="link" href="index.html">contents</a>.</p>\n'
             "</div></section>\n</main></div>\n</body>\n</html>\n")
    write(ROOT / LEGACY, html)


def strip_part_header(chunk):
    """The part banner is re-emitted by build(); drop the one in the source."""
    return re.sub(r'\s*<div class="part">.*?</div></div>\s*', "\n", chunk,
                  count=1, flags=re.S)


def write(path, html):
    """Point IMG: placeholders at the img/ folder and write the file."""
    missing = []

    def ref(match):
        name = match.group(1)
        if not (IMG / name).exists():
            missing.append(name)
        return f"img/{name}"

    html = re.sub(r"IMG:([A-Za-z0-9_.-]+)", ref, html)
    if missing:
        raise SystemExit(f"missing images: {', '.join(sorted(set(missing)))}")
    path.write_text(html, encoding="utf-8", newline="\n")
    print(f"  {path.name:<24} {len(html) // 1024:>5} KB")


OUTPUTS = ["manual.css", INDEX, LEGACY] + [name for name, _n, _t in PARTS]


def check():
    """Build into a temporary folder and compare with the checked-in files."""
    global ROOT
    with tempfile.TemporaryDirectory() as temp:
        ROOT = pathlib.Path(temp)
        build()
        stale = [name for name in OUTPUTS
                 if not (SOURCE_ROOT / name).is_file()
                 or not filecmp.cmp(ROOT / name, SOURCE_ROOT / name, shallow=False)]
    ROOT = SOURCE_ROOT
    if stale:
        print("The built manual is out of date: " + ", ".join(stale) +
              ". Run python user_manual/source/build.py and commit the result.")
        return 1
    print("The built manual matches its source.")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Build the TLF Studio user manual.")
    parser.add_argument("--check", action="store_true",
                        help="fail if the checked-in output differs from a fresh build")
    if parser.parse_args().check:
        sys.exit(check())
    build()
