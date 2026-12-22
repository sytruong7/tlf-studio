// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
'use strict';

const assert = require('node:assert/strict');
const { insert, render, tokens, wrap } = require('../js/tlf-sci-format.js');

assert.deepEqual(wrap('p a', 2, 3, 'super'), { value: 'p ^{super a}', caret: 12 });
assert.deepEqual(wrap('x', 1, 1, 'sub'), { value: 'x^{sub }', caret: 7 });
assert.deepEqual(insert('p  0.05', 2, 2, '≤'), { value: 'p ≤ 0.05', caret: 3 });
assert.deepEqual(tokens('kg/m^{super 2}'), [
  { t: 'text', v: 'kg/m' }, { t: 'super', v: '2' }
]);
assert.deepEqual(tokens('^{unicode 03B1} x^{sub 1}'), [
  { t: 'text', v: 'α x' }, { t: 'sub', v: '1' }
]);
assert.deepEqual(tokens('a ^{foo} b'), [{ t: 'text', v: 'a ^{foo} b' }]);
assert.deepEqual(tokens('^{super a'), [{ t: 'text', v: '^{super a' }]);
assert.deepEqual(tokens('A^{nbspace 2}B^nC'), [
  { t: 'text', v: 'A\u00a0\u00a0B' }, { t: 'br', v: '' }, { t: 'text', v: 'C' }
]);
assert.deepEqual(tokens('^{super x^{sub 1}}'), [{ t: 'super', v: 'x^{sub 1}' }]);

const document = {
  createTextNode: text => text,
  createElement: tag => ({
    tag, children: [], ownerDocument: document,
    appendChild(child) { this.children.push(child); }
  })
};
const preview = document.createElement('span');
render(preview, '<b>kg/m</b>^{super 2}^nx^{sub 1}');
assert.deepEqual(preview.children.map(child => child.tag || child), ['<b>kg/m</b>', 'sup', 'br', 'x', 'sub']);
assert.deepEqual(preview.children[1].children, ['2']);
assert.deepEqual(preview.children[4].children, ['1']);
console.log('Scientific formatting helpers passed.');
