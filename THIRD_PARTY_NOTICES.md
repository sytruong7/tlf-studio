# Third-party notices

TLF Studio is licensed under the Apache License 2.0 (see [LICENSE](LICENSE)).
It bundles, depends on or refers to the components below. Each keeps its own
license.

## Bundled in this repository

| Component | Location | License | Notes |
|---|---|---|---|
| fflate | `js/vendor/fflate.min.js` | MIT | License text: [`js/vendor/fflate.LICENSE`](js/vendor/fflate.LICENSE). Upstream: https://github.com/101arrowz/fflate |
| JSON Schema validator | `js/vendor/json-schema-draft.min.js` | Apache-2.0 (first-party) | A small validator written for TLF Studio. Despite living in `vendor/`, it is original project code. |

## Python runtime dependencies (installed with `requirements.txt`, not bundled)

| Package | License | Upstream |
|---|---|---|
| openpyxl | MIT | https://foss.heptapod.net/openpyxl/openpyxl |
| python-docx | MIT | https://github.com/python-openxml/python-docx |
| lxml (dependency of python-docx) | BSD-3-Clause | https://lxml.de |
| et_xmlfile (dependency of openpyxl) | MIT | https://foss.heptapod.net/openpyxl/et_xmlfile |
| typing_extensions (dependency of python-docx) | PSF-2.0 | https://github.com/python/typing_extensions |

The optional ADaM import uses pyreadstat (Apache-2.0), available from
https://github.com/Roche/pyreadstat.

## Development-only dependencies (not distributed)

| Package | License | Used for |
|---|---|---|
| Playwright (`playwright`, `playwright-core`) | Apache-2.0 | Browser UI test (`npm run test:ui`) |
| PyInstaller (optional) | GPL-2.0 with the PyInstaller bootloader exception | Building the stand-alone desktop bundle from `TLFStudio.spec` |

## Fonts

| Font | License | Notes |
|---|---|---|
| IBM Plex Sans, IBM Plex Mono | SIL Open Font License 1.1 | Bundled in `css/fonts/`; license text is in `css/fonts/OFL.txt`. Upstream: https://github.com/IBM/plex |

## Standards referenced

| Item | Location | Notes |
|---|---|---|
| CDISC Analysis Results Standard (ARS) | `schemas/cdisc/ars_ldm.json` | A locally written validation contract for the ARS `ReportingEvent` shape that TLF Studio exports. It is not a copy of the CDISC model. The public CDISC ARS repository (https://github.com/cdisc-org/analysis-results-standard) is published under the MIT license (code) and CC-BY-4.0 (content). CDISC does not endorse TLF Studio. |
| CDISC SDTM / ADaM variable names | throughout | Used as naming conventions only. |

## Trademarks

SAS is a registered trademark of SAS Institute Inc. CDISC is a trademark of
the Clinical Data Interchange Standards Consortium. Microsoft, Excel, Word and
Edge are trademarks of Microsoft Corporation. IBM Plex is a trademark of IBM
Corp. TLF Studio is not affiliated with or endorsed by any of these
organizations.
