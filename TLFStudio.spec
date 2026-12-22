# -*- mode: python ; coding: utf-8 -*-

from pathlib import Path

block_cipher = None
ROOT = Path.cwd()


def add_tree(name):
    path = ROOT / name
    return [(str(path), name)] if path.exists() else []


datas = [
    (str(ROOT / "index.html"), "."),
    (str(ROOT / "favicon.ico"), "."),
    (str(ROOT / "favicon.svg"), "."),
    (str(ROOT / "favicon-16.png"), "."),
    (str(ROOT / "favicon-32.png"), "."),
    (str(ROOT / "apple-touch-icon.png"), "."),
    (str(ROOT / "tlf_studio.ico"), "."),
]
datas += add_tree("css")
datas += add_tree("js")
datas += add_tree("templates")
datas += add_tree("macros")
datas += add_tree("schemas")
# The manual's built pages and images only, not its source/ or README.
for path in sorted((ROOT / "user_manual").rglob("*")):
    rel = path.relative_to(ROOT / "user_manual")
    if (path.is_file() and rel.parts[0] != "source"
            and path.suffix.lower() in {".html", ".css", ".png", ".svg", ".jpg", ".woff2"}):
        datas.append((str(path), str(Path("user_manual") / rel.parent)))
# Shared first-run seeds only (python/tlf_paths.py SEED_DATA_FILES). Never
# bundle user state: user-name.txt, protocol.txt, generated/, the change log
# or current selections.
for name in (
    "tlf_metadata.json",
    "tlf_schema.json",
    "tlf_templates.json",
    "tlf_projects.json",
    "tlf_study_formats.json",
    "tlf_data_dictionary.json",
    "tlf_bootstrap.js",
):
    path = ROOT / "data" / name
    if path.exists():
        datas.append((str(path), "data"))

version_file = ROOT / "version_info.txt"

a = Analysis(
    ["tlf_studio.py"],
    pathex=[str(ROOT), str(ROOT / "python")],
    binaries=[],
    datas=datas,
    hiddenimports=["tkinter", "docx", "openpyxl", "pyreadstat"],
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[],
    win_no_prefer_redirects=False,
    win_private_assemblies=False,
    cipher=block_cipher,
    noarchive=False,
)
pyz = PYZ(a.pure, a.zipped_data, cipher=block_cipher)

exe = EXE(
    pyz,
    a.scripts,
    a.binaries,
    a.zipfiles,
    a.datas,
    [],
    name="TLFStudio",
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=True,
    upx_exclude=[],
    runtime_tmpdir=None,
    console=False,
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
    icon=str(ROOT / "tlf_studio.ico"),
    version=str(version_file) if version_file.exists() else None,
)
