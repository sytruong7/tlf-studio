// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Sy Truong and Meta-Xceed, Inc.
(function (global) {
  'use strict';

  var RTF_FIELDS = Object.freeze([
    'tab_box', 'tab_span_header', 'tab_total_trtlab', 'tab_club_trtlab',
    'tab_by_label', 'tab_subgrp_label', 'row_text', 'row_col_label',
    'title_text', 'footnote_text'
  ]);
  var SYMBOLS = Object.freeze('± ≤ ≥ ≠ ≈ × ÷ ° µ ‰ → † ‡ § α β γ δ ε κ λ μ π σ τ χ'.split(' '));

  function insert(value, start, end, text) {
    return { value: value.slice(0, start) + text + value.slice(end),
      caret: start + text.length };
  }

  function wrap(value, start, end, kind) {
    var edit = insert(value, start, end, '^{' + kind + ' ' + value.slice(start, end) + '}');
    if (start === end) edit.caret -= 1;
    return edit;
  }

  function inlineToken(body) {
    var script = /^(super|sub) ([\s\S]*)$/i.exec(body);
    if (script) return { t: script[1].toLowerCase(), v: script[2] };
    var unicode = /^unicode ([\da-f]{4,6})$/i.exec(body);
    if (unicode) {
      var point = parseInt(unicode[1], 16);
      if (point <= 0x10FFFF && (point < 0xD800 || point > 0xDFFF)) {
        return { t: 'text', v: String.fromCodePoint(point) };
      }
    }
    var spaces = /^nbspace (\d+)$/i.exec(body);
    if (spaces && Number(spaces[1]) <= 65535) {
      return { t: 'text', v: '\u00a0'.repeat(Number(spaces[1])) };
    }
    return null;
  }

  function tokens(text) {
    text = text == null ? '' : String(text);
    var result = [];

    function append(token) {
      var previous = result[result.length - 1];
      if (token.t !== 'text') result.push(token);
      else if (previous && previous.t === 'text') previous.v += token.v;
      else if (token.v) result.push(token);
    }

    var start = 0;
    while (start < text.length) {
      var caret = text.indexOf('^', start);
      if (caret === -1) break;
      append({ t: 'text', v: text.slice(start, caret) });
      if (text[caret + 1] === 'n') {
        append({ t: 'br', v: '' });
        start = caret + 2;
      } else if (text[caret + 1] === '{') {
        var end = caret + 2;
        var depth = 1;
        while (end < text.length && depth) {
          if (text[end] === '{') depth += 1;
          else if (text[end] === '}') depth -= 1;
          end += 1;
        }
        var token = depth ? null : inlineToken(text.slice(caret + 2, end - 1));
        append(token || { t: 'text', v: text.slice(caret, end) });
        start = end;
      } else {
        append({ t: 'text', v: '^' });
        start = caret + 1;
      }
    }
    append({ t: 'text', v: text.slice(start) });
    return result;
  }

  function render(node, text) {
    var doc = node.ownerDocument;
    tokens(text).forEach(function (token) {
      if (token.t === 'text') node.appendChild(doc.createTextNode(token.v));
      else if (token.t === 'br') node.appendChild(doc.createElement('br'));
      else {
        var script = doc.createElement(token.t === 'super' ? 'sup' : 'sub');
        render(script, token.v);
        node.appendChild(script);
      }
    });
  }

  function isField(node) {
    return node && (node.tagName === 'INPUT' || node.tagName === 'TEXTAREA') &&
      !node.disabled && !node.readOnly && typeof node.selectionStart === 'number' &&
      RTF_FIELDS.indexOf(node.dataset.field) !== -1;
  }

  function fieldSelector(control) {
    var field = '[data-field="' + control.dataset.field + '"]';
    var line = control.closest('.line-row');
    if (line) {
      return '.line-row[data-list="' + line.dataset.list + '"][data-index="' +
        line.dataset.index + '"] ' + field;
    }
    var row = control.closest('tr[data-order]');
    if (row) return 'tr[data-order="' + row.dataset.order + '"] ' + field;
    return (control.closest('#inspectorFields') ? '#inspectorFields ' : '#reportFields ') + field;
  }

  function bindToolbar(doc) {
    var anchor;
    var toolbar = doc.createElement('div');
    toolbar.className = 'sci-format-toolbar';
    toolbar.hidden = true;
    toolbar.setAttribute('role', 'toolbar');
    toolbar.setAttribute('aria-label', 'Scientific formatting');

    function button(label, name, action) {
      var control = doc.createElement('button');
      control.type = 'button';
      control.className = 'btn btn-xs';
      control.textContent = label;
      control.title = name;
      control.setAttribute('aria-label', name);
      control.addEventListener('mousedown', function (event) { event.preventDefault(); });
      control.addEventListener('click', action);
      return control;
    }

    var palette = doc.createElement('div');
    palette.id = 'sciFormatSymbols';
    palette.className = 'sci-format-symbols';
    palette.hidden = true;
    var toggle = button('Symbols', 'Scientific symbols', function () {
      setPalette(palette.hidden);
      position();
    });
    toggle.setAttribute('aria-controls', palette.id);
    toggle.setAttribute('aria-expanded', 'false');
    toolbar.append(
      button('x²', 'Superscript', function () { applyEdit('super'); }),
      button('x₂', 'Subscript', function () { applyEdit('sub'); }),
      toggle, palette
    );
    SYMBOLS.forEach(function (symbol) {
      palette.appendChild(button(symbol, 'Insert ' + symbol, function () {
        applyEdit(null, symbol);
      }));
    });

    function setPalette(open) {
      palette.hidden = !open;
      toggle.setAttribute('aria-expanded', String(open));
    }

    function hide() {
      toolbar.hidden = true;
      anchor = null;
      setPalette(false);
    }

    function position() {
      if (!anchor || toolbar.hidden) return;
      if (!anchor.isConnected || !anchor.getClientRects().length) {
        hide();
        return;
      }
      var margin = 8;
      var gap = 4;
      var rect = anchor.getBoundingClientRect();
      var width = doc.documentElement.clientWidth;
      var height = doc.documentElement.clientHeight;
      var bottom = rect.bottom + gap;
      var above = rect.top - gap - toolbar.offsetHeight;
      toolbar.style.left = Math.max(margin, Math.min(rect.left, width - toolbar.offsetWidth - margin)) + 'px';
      toolbar.style.top = (bottom + toolbar.offsetHeight <= height - margin ? bottom
        : Math.max(margin, above)) + 'px';
    }

    function show(control) {
      if (control !== anchor || !toolbar.isConnected) {
        setPalette(false);
        // Place the toolbar next in the tab order after the field it acts on.
        control.after(toolbar);
      }
      anchor = control;
      toolbar.hidden = false;
      position();
    }

    function applyEdit(kind, symbol) {
      if (!anchor || !anchor.isConnected) return;
      var control = anchor;
      var selector = fieldSelector(control);
      var start = control.selectionStart;
      var end = control.selectionEnd;
      var edit = kind ? wrap(control.value, start, end, kind)
        : insert(control.value, start, end, symbol);
      control.value = edit.value;
      control.setSelectionRange(edit.caret, edit.caret);
      control.dispatchEvent(new global.Event('change', { bubbles: true }));
      if (!control.isConnected) control = doc.querySelector(selector);
      if (!isField(control)) {
        hide();
        return;
      }
      control.focus({ preventScroll: true });
      control.setSelectionRange(edit.caret, edit.caret);
      setPalette(false);
      show(control);
    }

    doc.addEventListener('focusin', function (event) {
      if (isField(event.target)) show(event.target);
    });
    doc.addEventListener('focusout', function (event) {
      if (!anchor || (event.target !== anchor && !toolbar.contains(event.target))) return;
      if (event.relatedTarget !== anchor && !toolbar.contains(event.relatedTarget)) hide();
    });
    doc.addEventListener('keydown', function (event) {
      var field = isField(event.target) ? event.target : null;
      var inToolbar = toolbar.contains(event.target);
      if (event.key === 'Escape' && !toolbar.hidden && (field || inToolbar)) {
        if (inToolbar && anchor && anchor.isConnected) anchor.focus({ preventScroll: true });
        hide();
      } else if (field && (event.ctrlKey || event.metaKey) && !event.altKey &&
                 (event.key === '=' || (event.shiftKey && event.key === '+'))) {
        event.preventDefault();
        show(field);
        applyEdit(event.shiftKey ? 'super' : 'sub');
      }
    });
    global.addEventListener('resize', position);
    global.addEventListener('scroll', position, true);
  }

  var api = { RTF_FIELDS: RTF_FIELDS, SYMBOLS: SYMBOLS, wrap: wrap, insert: insert,
    tokens: tokens, render: render };
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (global) {
    global.TLFSciFormat = api;
    bindToolbar(global.document);
  }
})(typeof window !== 'undefined' ? window : null);
