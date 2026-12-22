# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.

<#
.SYNOPSIS
    Sets up TLF Studio on Windows and creates a "TLF Studio" desktop shortcut.

.DESCRIPTION
    Run once from the unzipped TLF Studio folder (the folder holding
    tlf_studio.py):

        powershell -ExecutionPolicy Bypass -File .\setup.ps1

    The script:
      1. finds Python 3.9 or newer (py launcher, then python on PATH);
      2. installs the runtime packages from requirements.txt (openpyxl,
         python-docx) into that Python if they are missing;
      3. creates a desktop shortcut that runs `python tlf_studio.py` from this
         folder with the tlf_studio.ico icon.

    Double-click the shortcut to start TLF Studio. It starts a local server on
    http://127.0.0.1:8770 (or the next free port up to 8819) and opens the
    editor in Chrome, or your default browser. Closing the browser does not stop
    the server: press Ctrl+C in the TLF Studio window, or use ... > Log Out in
    the editor.

.PARAMETER Name
    Shortcut name. Default: "TLF Studio".

.PARAMETER Python
    Full path to python.exe to use. Default: found automatically
    (py launcher, then python on PATH). Needs Python 3.9 or newer.

.PARAMETER NoConsole
    Start without a console window (uses pythonw.exe). Stop the server with
    ... > Log Out in the editor.

.PARAMETER StartMenu
    Also add the shortcut to the Start menu.

.PARAMETER Portable
    Start TLF Studio with --portable, which keeps its data next to
    tlf_studio.py instead of in your user profile.

.PARAMETER WithAdam
    Also install the optional pyreadstat package, which enables ADaM dataset
    (.sas7bdat / .xpt) import.

.PARAMETER SkipInstall
    Do not install or check Python packages; only create the shortcut.

.PARAMETER Remove
    Delete the shortcut(s) this script created, and exit. Installed Python
    packages are left in place.

.EXAMPLE
    .\setup.ps1
.EXAMPLE
    .\setup.ps1 -StartMenu -WithAdam
.EXAMPLE
    .\setup.ps1 -NoConsole -Portable
.EXAMPLE
    .\setup.ps1 -Python "C:\Python312\python.exe"
.EXAMPLE
    .\setup.ps1 -Remove
#>
[CmdletBinding()]
param(
    [string]$Name = "TLF Studio",
    [string]$Python = "",
    [switch]$NoConsole,
    [switch]$StartMenu,
    [switch]$Portable,
    [switch]$WithAdam,
    [switch]$SkipInstall,
    [switch]$Remove
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

function Write-Step([string]$Text) { Write-Host "  $Text" }
function Fail([string]$Text) {
    Write-Host ""
    Write-Host "TLF Studio setup: $Text" -ForegroundColor Red
    exit 1
}

# --- Locations ---------------------------------------------------------------

$AppDir = $PSScriptRoot
if (-not $AppDir) { $AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$Script       = Join-Path $AppDir "tlf_studio.py"
$Icon         = Join-Path $AppDir "tlf_studio.ico"
$Requirements = Join-Path $AppDir "requirements.txt"

$Desktop     = [Environment]::GetFolderPath("Desktop")        # follows OneDrive redirection
$StartFolder = [Environment]::GetFolderPath("Programs")       # per-user Start menu
if (-not $Desktop)     { $Desktop = Join-Path $HOME "Desktop" }
if (-not $StartFolder) { $StartFolder = Join-Path $HOME "AppData\Roaming\Microsoft\Windows\Start Menu\Programs" }
$Targets = @(Join-Path $Desktop "$Name.lnk")
if ($StartMenu -or $Remove) { $Targets += (Join-Path $StartFolder "$Name.lnk") }

Write-Host ""
Write-Host "TLF Studio setup"

# --- Remove ------------------------------------------------------------------

if ($Remove) {
    $removed = 0
    foreach ($lnk in $Targets) {
        if (Test-Path -LiteralPath $lnk) {
            Remove-Item -LiteralPath $lnk -Force
            Write-Step "Removed $lnk"
            $removed++
        }
    }
    if (-not $removed) { Write-Step "No TLF Studio shortcut found." }
    exit 0
}

# --- Checks ------------------------------------------------------------------

if (-not (Test-Path -LiteralPath $Script)) {
    Fail "tlf_studio.py was not found in $AppDir. Put setup.ps1 in the TLF Studio folder and run it from there."
}

# Explorer lets you open a .zip like a folder and run files from it; those
# files live in a temporary folder that Windows cleans up, so a shortcut to
# them would break. Insist on a real extracted folder.
$TempDir = [System.IO.Path]::GetTempPath().TrimEnd('\')
if ($AppDir.StartsWith($TempDir, [System.StringComparison]::OrdinalIgnoreCase) -or $AppDir -match '\.zip(\\|$)') {
    Fail ("TLF Studio is running from inside the .zip or a temporary folder ($AppDir). " +
          "Right-click the .zip > Extract All..., choose a permanent folder such as " +
          "$HOME\TLF-Studio, and run setup.ps1 from there.")
}

function Get-PythonInfo([string]$Exe, [string[]]$PreArgs = @()) {
    # Returns @{ Path; Version; InVenv } for a working Python 3, or $null.
    # Running it (not just finding it) skips the Microsoft Store "python.exe"
    # alias in WindowsApps, which opens the Store instead of running Python.
    try {
        $code = "import sys; print(sys.executable); print('%d.%d' % sys.version_info[:2]); print(int(sys.prefix != getattr(sys, 'base_prefix', sys.prefix)))"
        $out = & $Exe @PreArgs -c $code 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $out) { return $null }
        $lines = @($out)
        if ($lines.Count -lt 3) { return $null }
        $path = $lines[0].Trim()
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        return @{ Path = $path; Version = [version]$lines[1].Trim(); InVenv = ($lines[2].Trim() -eq "1") }
    } catch {
        return $null
    }
}

$info = $null
if ($Python) {
    if (-not (Test-Path -LiteralPath $Python)) { Fail "Python not found at $Python." }
    $info = Get-PythonInfo $Python
    if (-not $info) { Fail "$Python did not run as Python." }
} else {
    if (Get-Command py -ErrorAction SilentlyContinue) { $info = Get-PythonInfo "py" @("-3") }
    if (-not $info -and (Get-Command python -ErrorAction SilentlyContinue)) { $info = Get-PythonInfo "python" }
    if (-not $info -and (Get-Command python3 -ErrorAction SilentlyContinue)) { $info = Get-PythonInfo "python3" }
    if (-not $info) {
        Fail ("Python 3.9 or newer was not found. Install it from https://www.python.org/downloads/ " +
              "(tick 'Add python.exe to PATH'), or pass -Python 'C:\path\to\python.exe'.")
    }
}
if ($info.Version -lt [version]"3.9") {
    Fail "TLF Studio needs Python 3.9 or newer; $($info.Path) is $($info.Version)."
}
Write-Step "Python $($info.Version): $($info.Path)"

# --- Python packages ---------------------------------------------------------

function Test-Modules([string[]]$Modules) {
    # True when every module imports in the chosen Python.
    $code = "import importlib, sys`nfor m in sys.argv[1:]: importlib.import_module(m)"
    & $info.Path -c $code @Modules 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Install-Packages([string[]]$PipArgs, [string]$What) {
    $userFlag = @()
    if (-not $info.InVenv) { $userFlag = @("--user") }   # no admin rights needed
    Write-Step "Installing $What ..."
    & $info.Path -m pip install --disable-pip-version-check @userFlag @PipArgs
    if ($LASTEXITCODE -ne 0) {
        Fail ("pip could not install $What. Check your internet or proxy settings, then run:`n" +
              "    `"$($info.Path)`" -m pip install $($PipArgs -join ' ')")
    }
}

if ($SkipInstall) {
    Write-Step "Skipping package checks (-SkipInstall)."
} else {
    if (Test-Modules @("openpyxl", "docx")) {
        Write-Step "Packages: openpyxl and python-docx already installed."
    } elseif (Test-Path -LiteralPath $Requirements) {
        Install-Packages @("-r", $Requirements) "openpyxl and python-docx (requirements.txt)"
    } else {
        Install-Packages @("openpyxl>=3.1", "python-docx>=1.1") "openpyxl and python-docx"
    }
    if ($WithAdam) {
        if (Test-Modules @("pyreadstat")) {
            Write-Step "Optional pyreadstat already installed (ADaM import enabled)."
        } else {
            Install-Packages @("pyreadstat") "pyreadstat (optional ADaM dataset import)"
        }
    }
}

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Step "Git not found: versions will be kept as file snapshots. Install Git from https://git-scm.com/ for Git-backed history (optional)."
}

# --- Shortcut target ---------------------------------------------------------

$Exe = $info.Path
if ($NoConsole) {
    $windowless = Join-Path (Split-Path -Parent $Exe) "pythonw.exe"
    if (Test-Path -LiteralPath $windowless) {
        $Exe = $windowless
    } else {
        Write-Warning "pythonw.exe not found next to python.exe; the shortcut will open a console window."
    }
}

$Arguments = "`"$Script`""
if ($Portable) { $Arguments += " --portable" }

if (Test-Path -LiteralPath $Icon) {
    $IconLocation = "$Icon,0"
    Write-Step "Icon: $Icon"
} else {
    $IconLocation = "$($info.Path),0"
    Write-Warning "tlf_studio.ico not found in $AppDir; using the Python icon."
}

# --- Shortcut(s) -------------------------------------------------------------

$shell = New-Object -ComObject WScript.Shell
try {
    foreach ($lnk in $Targets) {
        $folder = Split-Path -Parent $lnk
        if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder | Out-Null }
        $shortcut = $shell.CreateShortcut($lnk)
        $shortcut.TargetPath       = $Exe
        $shortcut.Arguments        = $Arguments
        $shortcut.WorkingDirectory = $AppDir
        $shortcut.IconLocation     = $IconLocation
        $shortcut.Description      = "Start TLF Studio (local server + editor in your browser)"
        $shortcut.WindowStyle      = 1        # normal window: shows the server address and Ctrl+C to stop
        $shortcut.Save()
        Write-Step "Created $lnk"
    }
} finally {
    [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
}

Write-Host ""
Write-Host "Done. Double-click '$Name' on your desktop to start TLF Studio." -ForegroundColor Green
if ($NoConsole) {
    Write-Host "It runs without a window; stop it with ... > Log Out in the editor."
} else {
    Write-Host "Closing the browser leaves the server running; press Ctrl+C in the TLF Studio window, or use ... > Log Out."
}
Write-Host "If you move the TLF Studio folder, run setup.ps1 again from its new location."
