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
datas += add_tree("user_manual")
datas += add_tree("generated")
for name in (
    "tlf_metadata.json",
    "tlf_schema.json",
    "tlf_study_formats.json",
    "tlf_templates.json",
    "tlf_projects.json",
    "tlf_bootstrap.js",
    "tlf_change_log.json",
    "current_selections.json",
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
