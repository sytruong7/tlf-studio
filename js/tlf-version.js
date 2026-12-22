// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
//
// The one place the release version lives. The About dialog, exported files,
// `python tlf_studio.py --version`, /api/state, the manual build and
// tests/test_version.py all read it from here. To release, change only this
// file, then CHANGELOG.md and CITATION.cff (RELEASING.md).
(function (g) {
  'use strict';
  g.TLF_VERSION = {
    version: '1.0.0-beta.2',      // SemVer, the same as the Git tag without "v"
    released: '2026-12-21',       // ISO date of that release
    repository: 'https://github.com/sytruong7/tlf-studio'
  };
})(typeof window !== 'undefined' ? window : globalThis);
