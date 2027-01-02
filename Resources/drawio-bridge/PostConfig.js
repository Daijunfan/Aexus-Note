/**
 * Aexus Notes × Draw.io v32.7.4 Native Bridge & Organic Node-Note Fusion Engine
 * Loaded automatically right after app.min.js and before App.main().
 */
window.ICONSEARCH_PATH = null;
window.ICON_SERVICE_PATH = null;

(function () {
  'use strict';

  var DEFAULT_NODE_FONT = (
    window.DRAWIO_CONFIG &&
    window.DRAWIO_CONFIG.defaultVertexStyle &&
    window.DRAWIO_CONFIG.defaultVertexStyle.fontFamily
  ) || (navigator.platform && /win/i.test(navigator.platform) ? 'Microsoft YaHei' : 'PingFang SC');

  function postMessageToNative(type, payload) {
    try {
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.aexusDrawio;
      if (handler) {
        handler.postMessage({
          type: type,
          payload: payload || {},
          ts: Date.now()
        });
      }
    } catch (err) {
      if (window.console) console.error('[AexusDrawioBridge] postMessage error:', err);
    }
  }

  function generateUUIDv4() {
    if (window.crypto && typeof window.crypto.randomUUID === 'function') {
      return window.crypto.randomUUID().toUpperCase();
    }
    return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
      var r = (Math.random() * 16) | 0;
      var v = c === 'x' ? r : (r & 0x3) | 0x8;
      return v.toString(16).toUpperCase();
    });
  }

  // =========================================================================
  // 1. HTML Label <-> Clean Note Title Sanitizer (Preserves Rich Styling & Spec Cards!)
  // =========================================================================
  function decodeEntities(str) {
    if (!str || str.indexOf('&') === -1) return str || '';
    var txt = document.createElement('textarea');
    txt.innerHTML = str;
    return txt.value;
  }

  function plainTitleFromHtml(raw) {
    if (!raw) return '';
    var s = String(raw);
    s = s.replace(/<\s*(br\s*\/?|hr\b[^>]*\/?|\/div|\/p|\/li|\/tr|\/h[1-6])\s*>/gi, ' ');
    s = s.replace(/<[^>]+>/g, '');
    s = decodeEntities(s);
    return s.replace(/\s+/g, ' ').trim();
  }

  function escapeHtml(raw) {
    return String(raw || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // Safe HTML parser using DOMParser + tag/attribute whitelist (never executes scripts or inline handlers via live innerHTML).
  var SAFE_HTML_DROP_TAGS = { SCRIPT: 1, IFRAME: 1, OBJECT: 1, EMBED: 1, STYLE: 1, LINK: 1, META: 1, BASE: 1, FORM: 1 };
  function parseSafeHtmlBody(rawHtml) {
    var doc = new DOMParser().parseFromString(String(rawHtml || ''), 'text/html');
    var body = doc.body || doc.createElement('body');
    var nodes = body.querySelectorAll('*');
    for (var i = nodes.length - 1; i >= 0; i--) {
      var el = nodes[i];
      if (SAFE_HTML_DROP_TAGS[String(el.tagName || '').toUpperCase()]) {
        if (el.parentNode) el.parentNode.removeChild(el);
        continue;
      }
      var attrs = Array.prototype.slice.call(el.attributes || []);
      for (var j = 0; j < attrs.length; j++) {
        var aname = String(attrs[j].name || '').toLowerCase();
        var aval = String(attrs[j].value || '').trim();
        if (aname.indexOf('on') === 0 || ((aname === 'href' || aname === 'src' || aname === 'xlink:href') && /^(?:javascript|vbscript|data):/i.test(aval))) {
          el.removeAttribute(attrs[j].name);
        }
      }
    }
    return body;
  }

  // Extracts ONLY the primary title portion of a cell label, stripping projected Spec/LaTeX blocks
  // ([data-aexus-spec="1"] or legacy <hr.../>$$...$$) while keeping normal multi-line labels intact.
  function extractPrimaryNoteTitle(raw) {
    if (!raw) return '';
    var str = String(raw);
    if (str.indexOf('data-aexus-spec') !== -1) {
      var tmp = parseSafeHtmlBody(str);
      var specs = tmp.querySelectorAll('[data-aexus-spec="1"]');
      for (var i = 0; i < specs.length; i++) {
        if (specs[i].parentNode) specs[i].parentNode.removeChild(specs[i]);
      }
      return plainTitleFromHtml(tmp.innerHTML);
    }
    var legacyHrMatch = str.match(/<hr\b[^>]*>\s*\$\$[\s\S]*$/i);
    if (legacyHrMatch) {
      str = str.substring(0, legacyHrMatch.index);
    }
    return plainTitleFromHtml(str);
  }

  // Updates the primary title inside a rich HTML label while preserving [data-aexus-spec="1"] blocks
  // and preserving existing inline wrapper styles (<b>, <i>, <u>, <font>, <span>).
  function rebuildRichLabelWithNewTitle(currentRaw, newPlainTitle) {
    var raw = String(currentRaw || '');
    var specSuffix = '';
    var headHtml = raw;

    if (raw.indexOf('data-aexus-spec') !== -1) {
      var holder = parseSafeHtmlBody(raw);
      var specNodes = holder.querySelectorAll('[data-aexus-spec="1"]');
      var specParts = [];
      for (var i = 0; i < specNodes.length; i++) {
        specParts.push(specNodes[i].outerHTML);
        if (specNodes[i].parentNode) specNodes[i].parentNode.removeChild(specNodes[i]);
      }
      specSuffix = specParts.join('');
      headHtml = holder.innerHTML;
    } else {
      var hrMatch = raw.match(/<hr\b[^>]*>\s*\$\$[\s\S]*$/i);
      if (hrMatch) {
        headHtml = raw.substring(0, hrMatch.index);
        specSuffix = hrMatch[0];
      }
    }

    var trimmedHead = headHtml.trim();
    var rebuiltHead = '';
    if (!trimmedHead) {
      rebuiltHead = specSuffix ? ('<b>' + escapeHtml(newPlainTitle) + '</b>') : escapeHtml(newPlainTitle);
    } else if (trimmedHead.indexOf('<') === -1) {
      rebuiltHead = escapeHtml(newPlainTitle);
    } else {
      var dom = parseSafeHtmlBody(trimmedHead);
      var hasBlockBreak = dom.querySelector('br, hr, div, p, ul, ol, table') != null;
      if (!hasBlockBreak && dom.childNodes.length === 1 && dom.firstChild.nodeType === 1) {
        var leaf = dom.firstChild;
        while (leaf.childNodes.length === 1 && leaf.firstChild.nodeType === 1) {
          leaf = leaf.firstChild;
        }
        leaf.textContent = newPlainTitle;
        rebuiltHead = dom.innerHTML;
      } else if (specSuffix) {
        rebuiltHead = '<b>' + escapeHtml(newPlainTitle) + '</b>';
      } else {
        rebuiltHead = escapeHtml(newPlainTitle);
      }
    }
    return rebuiltHead + specSuffix;
  }

  // =========================================================================
  // 2. CJK IME Composition & HTML Input Focus Guards
  // =========================================================================
  var isIMEComposing = false;
  var lastCompositionEndAt = -Infinity;

  function inIMEProtectionWindow() {
    return isIMEComposing || (performance.now() - lastCompositionEndAt < 45);
  }

  function isHtmlTextInputFocused() {
    var el = document.activeElement;
    // The invisible typing shim owns canvas focus until Draw.io starts editing.
    if (!el || el === document.body || el.classList.contains('mxTypingShim')) return false;
    var tag = (el.tagName || '').toUpperCase();
    if (tag === 'TEXTAREA' || tag === 'SELECT') return true;
    if (tag === 'INPUT') {
      var type = String(el.type || 'text').toLowerCase();
      var nonText = { button: 1, checkbox: 1, radio: 1, submit: 1, reset: 1, file: 1, color: 1, range: 1 };
      return !nonText[type];
    }
    return Boolean(el.isContentEditable);
  }

  var lastReportedHtmlInputFocused = false;
  function notifyHtmlInputFocusIfNeeded() {
    var focused = Boolean(isHtmlTextInputFocused());
    if (focused !== lastReportedHtmlInputFocused) {
      lastReportedHtmlInputFocused = focused;
      postMessageToNative('htmlInputFocusChanged', { focused: focused });
    }
  }
  window.addEventListener('focusin', notifyHtmlInputFocusIfNeeded, true);
  window.addEventListener('focusout', function () {
    setTimeout(notifyHtmlInputFocusIfNeeded, 0);
  }, true);

  var imeFlushTimer = null;
  function scheduleDeferredIMEFlush(bridge, delayMs) {
    if (!bridge || !bridge._pendingAfterIME) return;
    var expectedDiagram = bridge.diagramId;
    if (imeFlushTimer) clearTimeout(imeFlushTimer);
    imeFlushTimer = setTimeout(function () {
      imeFlushTimer = null;
      if (isIMEComposing) return;
      var current = window.AexusDrawioBridge;
      if (!current || current.diagramId !== expectedDiagram || !current._pendingAfterIME) return;
      current._pendingAfterIME = false;
      current.scheduleSnapshotSync();
    }, delayMs);
  }

  function finishIMEComposition(fromBlur) {
    var bridge = window.AexusDrawioBridge;
    if (fromBlur) {
      isIMEComposing = false;
      lastCompositionEndAt = -Infinity;
      if (imeFlushTimer) { clearTimeout(imeFlushTimer); imeFlushTimer = null; }
      if (bridge && bridge._pendingAfterIME) {
        bridge._pendingAfterIME = false;
        bridge.scheduleSnapshotSync();
      }
      return;
    }
    if (!isIMEComposing) return;
    isIMEComposing = false;
    lastCompositionEndAt = performance.now();
    scheduleDeferredIMEFlush(bridge, 50);
  }

  window.addEventListener('blur', function (event) {
    if (event && event.target !== window) return;
    finishIMEComposition(true);
  }, false);

  window.addEventListener('compositionstart', function (event) {
    isIMEComposing = true;
    if (imeFlushTimer) { clearTimeout(imeFlushTimer); imeFlushTimer = null; }
    var ui = window.AexusDrawioBridge && window.AexusDrawioBridge.ui;
    if (ui && ui.editor && ui.editor.graph && !isHtmlTextInputFocused() && event.target !== ui.typingShim) {
      var graph = ui.editor.graph;
      if (!graph.isEditing() && !graph.isSelectionEmpty()) {
        var cell = graph.getSelectionCell();
        if (cell && graph.isCellEditable(cell)) {
          graph.startEditingAtCell(cell);
        }
      }
    }
  }, true);

  window.addEventListener('compositionupdate', function () {
    isIMEComposing = true;
  }, true);

  window.addEventListener('compositionend', function () {
    finishIMEComposition();
  }, true);

  window.addEventListener('keydown', function (e) {
    var composing = e.isComposing || e.keyCode === 229 || inIMEProtectionWindow();
    if (!composing) return;
    var keys = {
      Enter: 1, Escape: 1, Tab: 1, Backspace: 1, Delete: 1, ' ': 1,
      ArrowUp: 1, ArrowDown: 1, ArrowLeft: 1, ArrowRight: 1
    };
    if (keys[e.key] || e.keyCode === 229) {
      e.stopPropagation();
    }
  }, true);

  // =========================================================================
  // 3. Cell Value & Primary Entity Vertex Helpers
  // =========================================================================
  function getCellNoteId(cell) {
    if (!cell || !cell.value || !mxUtils.isNode(cell.value)) return null;
    var val = cell.value.getAttribute('aexusNoteId');
    return val && val.trim().length > 0 ? val.trim().toUpperCase() : null;
  }

  function getCellLinkTarget(cell) {
    if (!cell || !cell.value || !mxUtils.isNode(cell.value)) return null;
    var val = cell.value.getAttribute('aexusLinkTarget');
    return val && val.trim().length > 0 ? val.trim() : null;
  }

  function createSubDiagramBadgeUri(isDark) {
    var fill = isDark ? '#1E3A5F' : '#EFF6FF';
    var stroke = isDark ? '#60A5FA' : '#3B82F6';
    var fg = isDark ? '#BFDBFE' : '#1D4ED8';
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20">'
      + '<rect x="1" y="1" width="18" height="18" rx="6" fill="' + fill + '" stroke="' + stroke + '" stroke-width="1.3"/>'
      + '<path d="M6.5 13.5L13.5 6.5M8.2 6.5H13.5V11.8" fill="none" stroke="' + fg + '" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/>'
      + '</svg>';
    return { url: 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg), width: 20, height: 20 };
  }

  function createElementBindingBadgeUri(elementKind, isDark) {
    var fill = isDark ? '#422006' : '#FEF3C7';
    var stroke = isDark ? '#F59E0B' : '#D97706';
    var fg = isDark ? '#FDE68A' : '#B45309';
    var glyph = elementKind === 'image'
      ? '<rect x="5" y="5.5" width="10" height="9" rx="1.6" fill="none" stroke="' + fg + '" stroke-width="1.4"/><circle cx="8" cy="8.5" r="1.1" fill="' + fg + '"/><path d="M5.6 13.2L8.6 10.4L11 12.6L12.6 11.2L14.4 13.2" fill="none" stroke="' + fg + '" stroke-width="1.2" stroke-linecap="round"/>'
      : '<path d="M6 7h8M6 10h8M6 13h5" fill="none" stroke="' + fg + '" stroke-width="1.5" stroke-linecap="round"/>';
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20">'
      + '<rect x="1" y="1" width="18" height="18" rx="6" fill="' + fill + '" stroke="' + stroke + '" stroke-width="1.3"/>'
      + glyph
      + '</svg>';
    return { url: 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg), width: 20, height: 20 };
  }

  function getCellRawLabel(graph, cell) {
    if (!cell) return '';
    if (cell.value != null && mxUtils.isNode(cell.value)) {
      return cell.value.getAttribute('label') || '';
    }
    return typeof cell.value === 'string' ? cell.value : (graph ? graph.convertValueToString(cell) : '');
  }

  function isTextCaptionCellStyle(style) {
    var st = String(style || '');
    var isTextPrimitive = st.indexOf('text;') === 0 || st.indexOf(';text;') !== -1 || st.indexOf('text=1') !== -1;
    var hasNoBox = st.indexOf('strokeColor=none') !== -1 && st.indexOf('fillColor=none') !== -1;
    return isTextPrimitive && hasNoBox;
  }

  // Extracts primary Note title for a cell, falling back to top-most child text caption cells when a composite
  // container vertex (e.g. container=1 in xhs.drawio) stores its title on an inner text child.
  function getSortedChildCaptionCells(cell) {
    if (!cell || !Array.isArray(cell.children) || cell.children.length === 0) return [];
    var caps = [];
    for (var i = 0; i < cell.children.length; i++) {
      var child = cell.children[i];
      if (child && child.vertex && isTextCaptionCellStyle(child.style)) {
        caps.push(child);
      }
    }
    caps.sort(function (a, b) {
      var ay = (a.geometry && typeof a.geometry.y === 'number') ? a.geometry.y : 0;
      var by = (b.geometry && typeof b.geometry.y === 'number') ? b.geometry.y : 0;
      if (Math.abs(ay - by) > 1) return ay - by;
      var ax = (a.geometry && typeof a.geometry.x === 'number') ? a.geometry.x : 0;
      var bx = (b.geometry && typeof b.geometry.x === 'number') ? b.geometry.x : 0;
      return ax - bx;
    });
    return caps;
  }

  function getCellEffectivePlainTitle(graph, cell) {
    var direct = extractPrimaryNoteTitle(getCellRawLabel(graph, cell));
    if (direct) return direct;
    var caps = getSortedChildCaptionCells(cell);
    for (var i = 0; i < caps.length; i++) {
      var childTitle = extractPrimaryNoteTitle(getCellRawLabel(graph, caps[i]));
      if (childTitle) return childTitle;
    }
    return '';
  }

  // Silently stamps aexusNoteId onto cell.value WITHOUT creating an extra UndoableEdit!
  function stampCellNoteIdSilently(cell, noteId, explicitLabel) {
    if (!cell || !noteId) return;
    var normalizedId = String(noteId).toUpperCase();
    if (getCellNoteId(cell) !== normalizedId && !cell.aexusNoteId) removeCellNoteIdSilently(cell);
    if (cell.value != null && mxUtils.isNode(cell.value)) {
      if (explicitLabel !== undefined && explicitLabel !== null) {
        cell.value.setAttribute('label', explicitLabel);
      }
      cell.value.setAttribute('aexusNoteId', normalizedId);
    } else {
      var doc = mxUtils.createXmlDocument();
      var obj = doc.createElement('UserObject');
      var existing = explicitLabel != null ? String(explicitLabel) : (cell.value != null ? String(cell.value) : '');
      obj.setAttribute('label', existing);
      obj.setAttribute('aexusNoteId', normalizedId);
      cell.value = obj;
    }
  }

  // A dangling title is a live DSL reference: compiling it would silently
  // rebind a note the user just removed. Clear both legacy storage locations.
  var bindingKeys = ['aexusNoteId', 'aexusNoteTitle', 'aexusLinkedNoteTitle', 'data-aexus-note-title'];
  function removeCellNoteIdSilently(cell) {
    var value = cell.value;
    for (var i = 0; i < bindingKeys.length; i++) {
      delete cell[bindingKeys[i]];
      if (value && mxUtils.isNode(value)) value.removeAttribute(bindingKeys[i]);
    }
  }

  // 8-Layer Primary Entity Vertex Classifier
  function isPrimaryEntityVertex(graph, model, cell) {
    if (!cell || !cell.vertex || cell.edge) return false;
    if (cell.id === '0' || cell.id === '1' || cell.id === '__figure_title__') return false;
    if (model && typeof model.isLayer === 'function' && model.isLayer(cell)) return false;
    if (cell.parent && cell.parent.id === '0') return false;
    if (cell.geometry && cell.geometry.relative) return false;

    var style = String(cell.style || '');
    if (style.indexOf('part=1') !== -1 ||
        style.indexOf('childLayout=') !== -1 ||
        style.indexOf('portConstraint=') !== -1 ||
        style.indexOf('shape=line') !== -1 ||
        style.indexOf('shape=partialRectangle') !== -1) {
      return false;
    }

    if (getCellNoteId(cell)) return true;

    if (isTextCaptionCellStyle(style)) {
      var hasConnectedEdges = Array.isArray(cell.edges) && cell.edges.length > 0;
      if (!hasConnectedEdges) {
        return false;
      }
    }

    var parent = cell.parent;
    if (parent && parent.vertex && parent.id !== '0' && parent.id !== '1') {
      var parentStyle = String(parent.style || '');
      var isGroup = parentStyle.indexOf('group') !== -1 || parentStyle.indexOf('container=1') !== -1;
      var isSwimlane = graph && typeof graph.isSwimlane === 'function'
        ? graph.isSwimlane(parent)
        : (parentStyle.indexOf('swimlane') !== -1);
      if (!isGroup && !isSwimlane) {
        return false;
      }
    }

    return true;
  }

  // =========================================================================
  // 4. Bilingual Helpers & Crisp Light/Dark SVG Link Badge Generator
  // =========================================================================
  function normalizeLangCode(code) {
    var raw = String(code || '').trim().toLowerCase();
    if (raw.indexOf('en') === 0) return 'en';
    if (raw.indexOf('zh') === 0) return 'zh';
    return 'zh';
  }

  function isEnglishLang() {
    return Boolean(window.AexusDrawioBridge && window.AexusDrawioBridge.language === 'en');
  }

  function L(zh, en) {
    return isEnglishLang() ? en : zh;
  }

  function estimateBadgeTextWidth(text) {
    var s = String(text || '');
    var px = 0;
    for (var i = 0; i < s.length; i++) {
      var code = s.charCodeAt(i);
      px += (code > 0x2E7F) ? 10.6 : 6.1;
    }
    return px;
  }

  function createBadgeDataUri(meta, heatmapMode, isDark, displayOptions) {
    var dark = Boolean(isDark);
    var opts = displayOptions || {};
    var isLockedBadge = Boolean(meta && meta.isLocked && (meta.isRedacted || meta.snippet === 'Locked Note'));
    var accentColor = (meta && meta.folderColorHex) ? meta.folderColorHex : (dark ? '#F59E0B' : '#D97706');

    // Normal mode: compact crisp floating corner badge with opaque backing so it never obscures inner text
    if (!heatmapMode) {
      var size = opts.isCompact ? 14 : 17;
      var chipFill = dark ? '#232326' : '#FFFFFF';
      var chipBorderOpacity = dark ? '0.52' : '0.42';
      var strokeOpacity = dark ? '0.94' : '0.90';
      var fillOpacity = dark ? '0.24' : '0.18';
      var glyphMarkup = isLockedBadge
        ? '<path d="M4.2 5.7V4.1a2.3 2.3 0 0 1 4.6 0v1.6" fill="none" stroke="' + accentColor + '" stroke-opacity="' + strokeOpacity + '" stroke-width="1.25" stroke-linecap="round" stroke-linejoin="round"/>' +
          '<rect x="2.6" y="5.7" width="7.8" height="5.8" rx="1.4" fill="' + accentColor + '" fill-opacity="' + fillOpacity + '" stroke="' + accentColor + '" stroke-opacity="' + strokeOpacity + '" stroke-width="1.25" stroke-linejoin="round"/>' +
          '<circle cx="6.5" cy="8.6" r="0.85" fill="' + accentColor + '" fill-opacity="' + strokeOpacity + '"/>'
        : '<rect x="1.6" y="2.0" width="9.8" height="8.8" rx="1.6" fill="' + accentColor + '" fill-opacity="' + fillOpacity + '" stroke="' + accentColor + '" stroke-opacity="' + strokeOpacity + '" stroke-width="1.18"/>' +
          '<path d="M1.9 3.4c0-.66.54-1.2 1.2-1.2h6.8c.66 0 1.2.54 1.2 1.2v1.25H1.9V3.4z" fill="' + accentColor + '" fill-opacity="' + strokeOpacity + '"/>' +
          '<path d="M3.5 6.6h6.0M3.5 8.5h4.0" fill="none" stroke="' + accentColor + '" stroke-opacity="' + strokeOpacity + '" stroke-width="1.05" stroke-linecap="round"/>';

      var iconSvg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="' + size + '" height="' + size + '" viewBox="0 0 18 18">' +
        '<rect x="0.9" y="0.9" width="16.2" height="16.2" rx="4.8" fill="' + chipFill + '" stroke="' + accentColor + '" stroke-opacity="' + chipBorderOpacity + '" stroke-width="1.15"/>' +
        '<g transform="translate(2.5 2.6)">' + glyphMarkup + '</g>' +
        '</svg>';
      return {
        url: 'data:image/svg+xml;utf8,' + encodeURIComponent(iconSvg),
        width: size,
        height: size,
        isHeatmap: false
      };
    }

    // Heatmap mode: compact interior numeric pill (16px height)
    var hasChecklist = Boolean(meta && meta.checklistTotal > 0);
    var pct = hasChecklist ? Math.round((meta.checklistDone / meta.checklistTotal) * 100) : -1;
    var badgeText = '0w';
    if (isLockedBadge) {
      badgeText = L('锁', 'Lock');
    } else if (hasChecklist) {
      badgeText = meta.checklistDone + '/' + meta.checklistTotal;
    } else if (meta && meta.wordCount > 0) {
      badgeText = meta.wordCount + 'w';
    }

    var bg = '#1E293B';
    var bgOpacity = dark ? '0.94' : '0.96';
    var border = '#475569';
    var textColor = '#F8FAFC';

    if (hasChecklist && pct === 100) {
      bg = '#065F46'; border = '#10B981'; accentColor = '#34D399';
    } else if (hasChecklist && pct > 0) {
      bg = '#92400E'; border = '#F59E0B'; accentColor = '#FBBF24';
    } else if (!meta || meta.wordCount < 5) {
      bg = '#334155'; border = '#94A3B8'; accentColor = '#CBD5E1';
    }

    var textW = estimateBadgeTextWidth(badgeText) * 0.92;
    var width = Math.max(36, Math.ceil(18 + textW + 5));
    var height = 16;

    var heatmapIcon = isLockedBadge
      ? '<rect x="5.6" y="7.4" width="5.2" height="4.4" rx="1.0" fill="' + accentColor + '"/>' +
        '<path d="M6.8 7.4V6.0a1.4 1.4 0 0 1 2.8 0v1.4" fill="none" stroke="' + accentColor + '" stroke-width="1.1" stroke-linecap="round"/>'
      : '<path d="M5.8 4.0h3.6l1.7 1.7v5.8a0.9 0.9 0 0 1-0.9 0.9H5.8a0.9 0.9 0 0 1-0.9-0.9V4.9a0.9 0.9 0 0 1 0.9-0.9z" fill="' + accentColor + '" fill-opacity="0.20" stroke="' + accentColor + '" stroke-width="1.05" stroke-linejoin="round"/>' +
        '<path d="M6.7 8.1h2.7M6.7 10.0h1.8" stroke="' + accentColor + '" stroke-width="0.95" stroke-linecap="round"/>';

    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height + '" viewBox="0 0 ' + width + ' ' + height + '">' +
      '<rect x="0.75" y="0.75" width="' + (width - 1.5) + '" height="' + (height - 1.5) + '" rx="7.25" fill="' + bg + '" fill-opacity="' + bgOpacity + '" stroke="' + border + '" stroke-width="1"/>' +
      heatmapIcon +
      '<text x="14.6" y="11.1" fill="' + textColor + '" font-family="-apple-system, BlinkMacSystemFont, Segoe UI, PingFang SC, Microsoft YaHei UI, sans-serif" font-size="9.0" font-weight="600">' +
      escapeHtml(badgeText) +
      '</text></svg>';
    return {
      url: 'data:image/svg+xml;utf8,' + encodeURIComponent(svg),
      width: Math.round(width),
      height: height,
      isHeatmap: true
    };
  }

  // =========================================================================
  // 5. Core AexusDrawioBridge Singleton
  // =========================================================================
  var Bridge = {
    ui: null,
    diagramId: null,
    language: normalizeLangCode((typeof urlParams !== 'undefined' && urlParams['lang']) || (typeof mxLanguage !== 'undefined' && mxLanguage) || 'zh'),
    autoBindNewNodes: false,
    heatmapMode: false,
    chromeStyle: 'freeformClean',
    toolMode: 'select',
    advancedShapesOpen: false,
    showGrid: true,
    gridSize: 10,
    noteMetadataMap: {},
    _hasMetadataSnapshot: false,
    _pendingCreatedNoteIds: {},
    isApplyingExternalSync: false,
    _snapshotTimer: null,
    _pendingAfterIME: false,
    _activeHighlights: [],
    _centerAnimRafId: null,
    _pinchInstalledForContainer: null,
    _freeformKeysInstalled: false,
    _spacePanActive: false,
    _toolBeforeSpace: null,
    _connectSourceCellId: null,
    _autoFitCanvas: false,
    _snapshotDirty: false,

    _markPendingBoundNoteId: function (nid) {
      if (!nid) return;
      if (!this._pendingCreatedNoteIds) this._pendingCreatedNoteIds = {};
      this._pendingCreatedNoteIds[String(nid).trim().toUpperCase()] = true;
    },

    _hasLiveBoundNote: function (nid) {
      if (!nid) return false;
      var norm = String(nid).trim().toUpperCase();
      if (this._pendingCreatedNoteIds && this._pendingCreatedNoteIds[norm]) {
        var pMeta = this.noteMetadataMap && this.noteMetadataMap[norm];
        return !(pMeta && pMeta.isDeleted);
      }
      var meta = this.noteMetadataMap && this.noteMetadataMap[norm];
      if (meta) {
        return !meta.isDeleted;
      }
      return !this._hasMetadataSnapshot;
    },

    _isKnownOrPendingNote: function (nid) {
      if (!nid) return false;
      var norm = String(nid).trim().toUpperCase();
      if (this._pendingCreatedNoteIds && this._pendingCreatedNoteIds[norm]) {
        return true;
      }
      if (this.noteMetadataMap && this.noteMetadataMap[norm]) {
        return true;
      }
      return !this._hasMetadataSnapshot;
    },

    isComposing: function () {
      return inIMEProtectionWindow();
    },

    attach: function (ui) {
      if (this.ui === ui) return;
      this.ui = ui;
      if (typeof Editor !== 'undefined') {
        Editor.compressXml = false;
        Editor.defaultCompressed = false;
        Editor.useCanvasForExport = true;
      }
      if (ui && ui.editor && ui.editor.graph) {
        ui.editor.graph.mathEnabled = true;
      }

      this._modernizeCanvasConstantsAndDotGrid(ui);
      this._injectCustomStyles();
      this.setChromeStyle(this.chromeStyle);
      this._installTrackpadPinchZoom(ui);
      this._installFreeformKeyboardShortcuts(ui);
      this._installNodeNesting(ui.editor.graph);
      this._installGraphListeners(ui);
      this._installContextMenuItems(ui);
      this._interceptSaveAndExport(ui);

      postMessageToNative('ready', {
        version: '32.7.4',
        chromeStyle: this.chromeStyle
      });
      this._emitChromeState();
    },

    _modernizeCanvasConstantsAndDotGrid: function (ui) {
      var self = this;
      if (typeof mxConstants !== 'undefined') {
        mxConstants.VERTEX_SELECTION_COLOR = '#007AFF';
        mxConstants.EDGE_SELECTION_COLOR = '#007AFF';
        mxConstants.VERTEX_SELECTION_STROKEWIDTH = 1.6;
        mxConstants.EDGE_SELECTION_STROKEWIDTH = 1.8;
        mxConstants.VERTEX_SELECTION_DASHED = false;
        mxConstants.EDGE_SELECTION_DASHED = false;
        mxConstants.HANDLE_FILLCOLOR = '#FFFFFF';
        mxConstants.HANDLE_STROKECOLOR = '#007AFF';
        mxConstants.HANDLE_SIZE = 7;
        mxConstants.LABEL_HANDLE_SIZE = 5;
        mxConstants.GUIDE_COLOR = '#0A84FF';
        mxConstants.GUIDE_STROKEWIDTH = 1;
        mxConstants.OUTLINE_COLOR = '#007AFF';
        mxConstants.OUTLINE_STROKEWIDTH = 2;
        mxConstants.VALID_COLOR = '#34C759';
        mxConstants.CONNECT_HANDLE_FILL = '#007AFF';
      }

      var graph = ui && ui.editor && ui.editor.graph;
      if (graph) {
        graph.defaultPageBackgroundColor = 'light-dark(#FAF9F6, #19191B)';
        if (graph.view) {
          graph.view.gridColor = '#D2D0C8';
        }
      }

      if (typeof mxGraphView !== 'undefined' && mxGraphView.prototype && !mxGraphView.prototype._aexusDotGridPatched) {
        var origCreateSvgGrid = mxGraphView.prototype.createSvgGrid;
        mxGraphView.prototype._aexusDotGridPatched = true;
        mxGraphView.prototype.createSvgGrid = function (color, scaleFactor) {
          if (self.chromeStyle === 'classicFull' && typeof origCreateSvgGrid === 'function') {
            return origCreateSvgGrid.apply(this, arguments);
          }
          var step = this.getGridLineDistance(scaleFactor);
          var tileSize = this.gridSteps * step;
          var isDark = (typeof Editor !== 'undefined' && typeof Editor.isDarkMode === 'function') ? Editor.isDarkMode() : false;
          var minorFill = isDark ? 'rgba(255,255,255,0.10)' : 'rgba(28,28,30,0.11)';
          var majorFill = isDark ? 'rgba(255,255,255,0.20)' : 'rgba(28,28,30,0.21)';
          var circles = [];
          for (var iy = 0; iy < this.gridSteps; iy++) {
            for (var ix = 0; ix < this.gridSteps; ix++) {
              var cx = Math.round(ix * step * 10) / 10;
              var cy = Math.round(iy * step * 10) / 10;
              var isMajor = (ix === 0 && iy === 0);
              var r = isMajor ? 1.35 : 0.85;
              var fill = isMajor ? majorFill : minorFill;
              circles.push('<circle cx="' + cx + '" cy="' + cy + '" r="' + r + '" fill="' + fill + '"/>');
            }
          }
          var scheme = isDark ? 'dark' : 'light';
          return '<svg style="color-scheme:' + scheme + ';" width="' + tileSize + '" height="' + tileSize +
            '" viewBox="0 0 ' + tileSize + ' ' + tileSize + '" xmlns="http://www.w3.org/2000/svg">' +
            circles.join('') + '</svg>';
        };
      }
    },

    _installFreeformKeyboardShortcuts: function (ui) {
      if (this._freeformKeysInstalled) return;
      this._freeformKeysInstalled = true;
      var self = this;

      window.addEventListener('keydown', function (e) {
        if (inIMEProtectionWindow() || e.isComposing || e.keyCode === 229) return;
        var graph = ui && ui.editor && ui.editor.graph;
        if (!graph) return;
        var inText = graph.isEditing() || isHtmlTextInputFocused();
        if (inText) return;

        // Space hold -> temporary Freeform grab-hand panning
        if (e.code === 'Space' && !e.metaKey && !e.ctrlKey && !e.altKey) {
          if (!self._spacePanActive) {
            self._spacePanActive = true;
            self._toolBeforeSpace = self.toolMode;
            self._applyToolModeInternal('pan', false);
          }
          e.preventDefault();
          return;
        }

        if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;

        if (e.key === 'Escape' && self.toolMode !== 'select') {
          self.setToolMode('select');
          return;
        }

        // Single-key tool switching ONLY when selection is empty so typing on a selected node still starts inline label edit
        if (graph.isSelectionEmpty()) {
          var k = (e.key || '').toLowerCase();
          if (k === 'v') {
            self.setToolMode('select');
            e.preventDefault();
          } else if (k === 'h') {
            self.setToolMode('pan');
            e.preventDefault();
          } else if (k === 'c') {
            self.setToolMode('connect');
            e.preventDefault();
          }
        }
      }, false);

      window.addEventListener('keyup', function (e) {
        if (e.code === 'Space' && self._spacePanActive) {
          self._spacePanActive = false;
          var restore = self._toolBeforeSpace || 'select';
          self._toolBeforeSpace = null;
          self._applyToolModeInternal(restore, true);
        }
      }, false);

      window.addEventListener('blur', function () {
        if (self._spacePanActive) {
          self._spacePanActive = false;
          var restore = self._toolBeforeSpace || 'select';
          self._toolBeforeSpace = null;
          self._applyToolModeInternal(restore, true);
        }
      });
    },

    _injectCustomStyles: function () {
      if (document.getElementById('aexus-drawio-custom-css')) return;
      var style = document.createElement('style');
      style.id = 'aexus-drawio-custom-css';
      style.textContent = [
        '/* Aexus Light Paper & Dark Aqua Embedded Chrome Harmony */',
        ':root, :root.geSystemColors {',
        '  --ge-panel-color: #F9F8F5 !important;',
        '  --toolbar-color: #F9F8F5 !important;',
        '  --workspace-color: #FAF9F6 !important;',
        '  --inactive-color: #EBE9E3 !important;',
        '  --border-color: rgba(28, 28, 30, 0.09) !important;',
        '  --dialog-color: #FAF9F6 !important;',
        '  --card-color: #FFFFFF !important;',
        '  --field-color: #FFFFFF !important;',
        '  --soft-color: #F3F2EE !important;',
        '  --soft-hover-color: #EAE8E2 !important;',
        '  --ge-dark-panel-color: #202022 !important;',
        '  --dark-toolbar-color: #202022 !important;',
        '  --dark-header-color: #202022 !important;',
        '  --dark-color: #19191B !important;',
        '  --dark-border-color: rgba(255, 255, 255, 0.09) !important;',
        '  --dark-dialog-color: #262629 !important;',
        '  --dark-card-color: #2C2C30 !important;',
        '  --dark-field-color: #1C1C1F !important;',
        '  --dark-soft-color: #323236 !important;',
        '  --dark-soft-hover-color: #3A3A3F !important;',
        '}',
        'div.mxTooltip {',
        '  background: rgba(255, 255, 255, 0.96) !important;',
        '  color: #1D1D1F !important;',
        '  border: 1px solid rgba(28, 28, 30, 0.12) !important;',
        '  border-radius: 7px !important;',
        '  padding: 5px 9px !important;',
        '  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei UI", sans-serif !important;',
        '  font-size: 11.5px !important;',
        '  line-height: 1.4 !important;',
        '  max-width: 340px !important;',
        '  white-space: normal !important;',
        '  word-break: break-word !important;',
        '  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.12) !important;',
        '  pointer-events: none !important;',
        '}',
        'body.geDarkMode div.mxTooltip {',
        '  background: rgba(38, 38, 41, 0.96) !important;',
        '  color: #F2F2F7 !important;',
        '  border-color: rgba(255, 255, 255, 0.14) !important;',
        '  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.42) !important;',
        '}',
        '.mxCellEditor {',
        '  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", "PingFang SC", "Microsoft YaHei UI", sans-serif;',
        '}',
        '.mxPopupMenu {',
        '  border-radius: 11px !important;',
        '  border: 1px solid light-dark(rgba(0,0,0,0.09), rgba(255,255,255,0.12)) !important;',
        '  box-shadow: 0 14px 34px rgba(0, 0, 0, 0.16), 0 2px 6px rgba(0, 0, 0, 0.06) !important;',
        '  padding: 5px !important;',
        '  backdrop-filter: blur(18px);',
        '  overflow: hidden;',
        '}',
        '.geDialog, .mxWindow {',
        '  border-radius: 12px !important;',
        '  box-shadow: 0 20px 48px rgba(0, 0, 0, 0.22), 0 2px 8px rgba(0, 0, 0, 0.08) !important;',
        '  overflow: hidden;',
        '}',
        '/* ===================================================================== */',
        '/* FREEFORM CLEAN MODE (Default): Figma / Apple Freeform Pure Canvas     */',
        '/* 100% eliminates web menubar, toolbar, format sidebar, and tab footer! */',
        '/* ===================================================================== */',
        '.geAppIcon, #geInfo, .geSplashLogo {',
        '  display: none !important;',
        '  width: 0 !important;',
        '  height: 0 !important;',
        '  overflow: hidden !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"].geEditor {',
        '  grid-template-rows: 0 0 1fr 0 !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"]:not([data-aexus-shapes-drawer="open"]).geEditor {',
        '  grid-template-columns: 0 0 1fr 0 !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"] .geAppIcon,',
        'body[data-aexus-chrome="freeformClean"] .geFilenameContainer,',
        'body[data-aexus-chrome="freeformClean"] .geButtonContainer,',
        'body[data-aexus-chrome="freeformClean"] .geNotification-button,',
        'body[data-aexus-chrome="freeformClean"].geEditor > .geMenubarContainer,',
        'body[data-aexus-chrome="freeformClean"].geEditor > .geToolbarContainer,',
        'body[data-aexus-chrome="freeformClean"].geEditor > .geSidebarContainer.geFormatContainer,',
        'body[data-aexus-chrome="freeformClean"].geEditor > .geTabContainer,',
        'body[data-aexus-chrome="freeformClean"] .geFooterContainer,',
        'body[data-aexus-chrome="freeformClean"] .geStatus {',
        '  display: none !important;',
        '  width: 0 !important;',
        '  height: 0 !important;',
        '  min-width: 0 !important;',
        '  min-height: 0 !important;',
        '  margin: 0 !important;',
        '  padding: 0 !important;',
        '  border: none !important;',
        '  overflow: hidden !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"]:not([data-aexus-shapes-drawer="open"]).geEditor > .geSidebarContainer:not(.geFormatContainer),',
        'body[data-aexus-chrome="freeformClean"]:not([data-aexus-shapes-drawer="open"]).geEditor > .geHsplit {',
        '  display: none !important;',
        '  width: 0 !important;',
        '  min-width: 0 !important;',
        '  margin: 0 !important;',
        '  border: none !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"][data-aexus-shapes-drawer="open"].geEditor > .geSidebarContainer:not(.geFormatContainer) {',
        '  width: 224px !important;',
        '  top: 0 !important;',
        '  bottom: 0 !important;',
        '  border-right: 1px solid light-dark(rgba(28, 28, 30, 0.09), rgba(255, 255, 255, 0.09)) !important;',
        '  background-color: light-dark(#F9F8F5, #202022) !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"][data-aexus-shapes-drawer="open"].geEditor > .geHsplit {',
        '  display: none !important;',
        '  width: 0 !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"].geEditor > .geDiagramContainer {',
        '  top: 0 !important;',
        '  right: 0 !important;',
        '  bottom: 0 !important;',
        '  margin: 0 !important;',
        '  border: none !important;',
        '  outline: none !important;',
        '  scrollbar-width: none !important;',
        '  background-color: light-dark(#FAF9F6, #19191B) !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"]:not([data-aexus-shapes-drawer="open"]).geEditor > .geDiagramContainer {',
        '  left: 0 !important;',
        '}',
        'body[data-aexus-chrome="freeformClean"] .geDiagramContainer::-webkit-scrollbar {',
        '  width: 0 !important;',
        '  height: 0 !important;',
        '  display: none !important;',
        '}',
        'body.geDarkMode[data-aexus-chrome="freeformClean"].geEditor > .geDiagramContainer {',
        '  background-color: #19191B !important;',
        '}',
        'body:not(.geDarkMode)[data-aexus-chrome="freeformClean"].geEditor > .geDiagramContainer {',
        '  background-color: #FAF9F6 !important;',
        '}',
        '/* Tool Mode Cursors */',
        'body[data-aexus-tool="pan"] .geDiagramContainer,',
        'body[data-aexus-tool="pan"] .geDiagramContainer svg {',
        '  cursor: grab !important;',
        '}',
        'body[data-aexus-tool="pan"]:active .geDiagramContainer,',
        'body[data-aexus-tool="pan"]:active .geDiagramContainer svg {',
        '  cursor: grabbing !important;',
        '}',
        'body[data-aexus-tool="connect"] .geDiagramContainer {',
        '  cursor: crosshair !important;',
        '}',
        '/* Subtle macOS-style scrollbars inside pure canvas */',
        '.geDiagramContainer::-webkit-scrollbar {',
        '  width: 7px;',
        '  height: 7px;',
        '}',
        '.geDiagramContainer::-webkit-scrollbar-track {',
        '  background: transparent;',
        '}',
        '.geDiagramContainer::-webkit-scrollbar-thumb {',
        '  background: rgba(128, 128, 134, 0.22);',
        '  border-radius: 4px;',
        '}',
        '.geDiagramContainer::-webkit-scrollbar-thumb:hover {',
        '  background: rgba(128, 128, 134, 0.38);',
        '}',
        '/* Legacy Modes Preserved for Explicit Override */',
        'body[data-aexus-chrome="compactClean"] .geAppIcon,',
        'body[data-aexus-chrome="compactClean"] .geFilenameContainer,',
        'body[data-aexus-chrome="compactClean"] .geButtonContainer {',
        '  display: none !important;',
        '}',
        'body[data-aexus-chrome="compactClean"].geEditor > .geMenubarContainer {',
        '  height: 30px !important;',
        '  margin-top: 0 !important;',
        '}',
        'body[data-aexus-chrome="minimalFloating"] .geAppIcon,',
        'body[data-aexus-chrome="minimalFloating"] .geFilenameContainer,',
        'body[data-aexus-chrome="minimalFloating"].geEditor > .geMenubarContainer {',
        '  display: none !important;',
        '  height: 0 !important;',
        '  margin: 0 !important;',
        '}',
        '/* Gentle 0.8s Return Landing Highlight Halo */',
        '@keyframes aexusReturnHaloPulse {',
        '  0%   { opacity: 0; stroke-width: 8px; }',
        '  18%  { opacity: 0.96; stroke-width: 5px; }',
        '  64%  { opacity: 0.82; stroke-width: 4px; }',
        '  100% { opacity: 0; stroke-width: 2px; }',
        '}',
        '.aexus-return-halo {',
        '  filter: drop-shadow(0 0 8px rgba(0, 122, 255, 0.52));',
        '  animation: aexusReturnHaloPulse 820ms cubic-bezier(0.22, 1, 0.36, 1) forwards;',
        '  pointer-events: none;',
        '}'
      ].join('\n');
      document.head.appendChild(style);
    },

    _enforceFreeformInfiniteCanvas: function (ui) {
      if (!ui || this.chromeStyle !== 'freeformClean') return;
      try {
        ui.menubarHeight = 0;
        ui.toolbarHeight = 0;
        ui.footerHeight = 0;
        ui.tabContainerHeight = 0;
        ui.formatWidth = 0;
        ui.hsplitPosition = this.advancedShapesOpen ? 224 : 0;
        var g = ui.editor && ui.editor.graph;
        if (g) {
          g.defaultPageVisible = false;
          if (g.pageVisible || g.pageBreaksVisible || g.preferPageSize) {
            if (typeof ui.setPageVisible === 'function') {
              ui.setPageVisible(false);
            }
            g.pageVisible = false;
            g.pageBreaksVisible = false;
            g.preferPageSize = false;
          }
          if (g.view) {
            if (g.view.backgroundPageShape) {
              try { g.view.backgroundPageShape.destroy(); } catch (_bp) {}
              g.view.backgroundPageShape = null;
            }
            if (typeof g.view.validateBackground === 'function') {
              g.view.validateBackground();
            }
            if (typeof g.view.validateBackgroundStyles === 'function') {
              g.view.validateBackgroundStyles();
            }
          }
          g.sizeDidChange();
        }
      } catch (_e) {}
    },

    setChromeStyle: function (styleName) {
      var valid = 'freeformClean';
      if (styleName === 'classicFull' || styleName === 'compactClean' || styleName === 'minimalFloating' || styleName === 'freeformClean') {
        valid = styleName;
      }
      this.chromeStyle = valid;
      if (document.body) {
        document.body.setAttribute('data-aexus-chrome', valid);
        document.body.setAttribute('data-aexus-shapes-drawer', this.advancedShapesOpen ? 'open' : 'closed');
        if (valid === 'compactClean') {
          document.body.classList.add('geCompactMode');
        } else {
          document.body.classList.remove('geCompactMode');
        }
      }
      if (this.ui) {
        try {
          if (valid === 'freeformClean') {
            this._enforceFreeformInfiniteCanvas(this.ui);
          }
          if (typeof this.ui.refresh === 'function') {
            this.ui.refresh(true);
          }
          if (valid === 'freeformClean') {
            this._enforceFreeformInfiniteCanvas(this.ui);
          } else if (this.ui.editor && this.ui.editor.graph) {
            var g = this.ui.editor.graph;
            if (g.view && typeof g.view.validateBackgroundStyles === 'function') {
              g.view.validateBackgroundStyles();
            }
            g.sizeDidChange();
          }
        } catch (_e) {}
      }
      this._emitChromeState();
    },

    _currentZoomPercent: function () {
      var g = this.ui && this.ui.editor && this.ui.editor.graph;
      var sc = (g && g.view && typeof g.view.scale === 'number') ? g.view.scale : 1;
      return Math.max(10, Math.min(400, Math.round(sc * 100)));
    },

    _emitChromeState: function () {
      if (this._deferChromeEmit) {
        this._chromeEmitPending = true;
        return;
      }
      postMessageToNative('chromeStateChanged', {
        diagramId: this.diagramId,
        chromeStyle: this.chromeStyle,
        toolMode: this.toolMode,
        advancedShapesOpen: Boolean(this.advancedShapesOpen),
        zoomPercent: this._currentZoomPercent(),
        showGrid: Boolean(this.showGrid)
      });
    },

    setGridPreferences: function (showGrid, gridSize) {
      var ui = this.ui;
      var graph = ui && ui.editor && ui.editor.graph;
      if (typeof showGrid === 'boolean') {
        this.showGrid = showGrid;
        if (graph && typeof graph.setGridEnabled === 'function') {
          graph.setGridEnabled(showGrid);
          graph.defaultGridEnabled = showGrid;
        }
      }
      if (typeof gridSize === 'number' && isFinite(gridSize)) {
        var clamped = Math.max(4, Math.min(64, Math.round(gridSize)));
        this.gridSize = clamped;
        if (graph && typeof graph.setGridSize === 'function') {
          graph.setGridSize(clamped);
        }
      }
      if (graph && graph.view) {
        try {
          if (typeof graph.view.validateBackground === 'function') {
            graph.view.validateBackground();
          }
          graph.sizeDidChange();
          if (ui && typeof ui.fireEvent === 'function' && typeof mxEventObject === 'function') {
            ui.fireEvent(new mxEventObject('gridEnabledChanged'));
          }
        } catch (_err) {}
      }
      this._emitChromeState();
    },

    // 120Hz ProMotion Cursor-Anchored MacBook Trackpad Pinch-to-Zoom (`gesturestart`/`gesturechange`/`gestureend`)
    _installTrackpadPinchZoom: function (ui) {
      var graph = ui && ui.editor && ui.editor.graph;
      var container = graph && graph.container;
      if (!graph || !container || this._pinchInstalledForContainer === container) return;
      this._pinchInstalledForContainer = container;

      var self = this;
      var pinchActive = false;
      var baseScale = 1;
      var targetScale = 1;
      var pointerClientX = 0;
      var pointerClientY = 0;
      var pendingRafId = null;

      var applyZoomFrame = function () {
        pendingRafId = null;
        if (!graph || !graph.view || !graph.container) return;
        if (graph.isEditing() || isHtmlTextInputFocused()) return;

        var prevScale = graph.view.scale || 1;
        var nextScale = Math.min(4.0, Math.max(0.15, Math.round(targetScale * 1000) / 1000));
        if (Math.abs(nextScale - prevScale) < 0.0008) return;

        self._cancelPostLoadTimer();
        self._autoFitCanvas = false;
        if (typeof ui.setFitWindowEnabled === 'function') {
          ui.setFitWindowEnabled(false);
        }

        var c = graph.container;
        var rect = c.getBoundingClientRect();
        var cursorX = (isFinite(pointerClientX) && pointerClientX !== 0)
          ? (pointerClientX - rect.left)
          : (c.clientWidth * 0.5);
        var cursorY = (isFinite(pointerClientY) && pointerClientY !== 0)
          ? (pointerClientY - rect.top)
          : (c.clientHeight * 0.5);

        var hasScroll = (typeof mxUtils !== 'undefined' && typeof mxUtils.hasScrollbars === 'function')
          ? mxUtils.hasScrollbars(c)
          : (c.scrollWidth > c.clientWidth || c.scrollHeight > c.clientHeight);

        if (hasScroll) {
          var prevScrollLeft = c.scrollLeft;
          var prevScrollTop = c.scrollTop;
          var prevTx = graph.view.translate.x;
          var prevTy = graph.view.translate.y;

          graph.view.setScale(nextScale);

          var ratio = nextScale / prevScale;
          var nextScrollLeft = Math.round(
            prevScrollLeft * ratio + cursorX * (ratio - 1) + (graph.view.translate.x - prevTx) * nextScale
          );
          var nextScrollTop = Math.round(
            prevScrollTop * ratio + cursorY * (ratio - 1) + (graph.view.translate.y - prevTy) * nextScale
          );
          c.scrollLeft = Math.max(0, nextScrollLeft);
          c.scrollTop = Math.max(0, nextScrollTop);
        } else {
          var prevTrX = graph.view.translate.x;
          var prevTrY = graph.view.translate.y;
          var worldX = cursorX / prevScale - prevTrX;
          var worldY = cursorY / prevScale - prevTrY;
          var nextTrX = cursorX / nextScale - worldX;
          var nextTrY = cursorY / nextScale - worldY;
          graph.view.scaleAndTranslate(nextScale, nextTrX, nextTrY);
        }
      };

      var opts = { capture: true, passive: false };
      container.addEventListener('gesturestart', function (evt) {
        if (graph.isEditing() || isHtmlTextInputFocused()) return;
        evt.preventDefault();
        evt.stopPropagation();
        pinchActive = true;
        baseScale = graph.view.scale || 1;
        targetScale = baseScale;
        pointerClientX = evt.clientX || 0;
        pointerClientY = evt.clientY || 0;
      }, opts);

      container.addEventListener('gesturechange', function (evt) {
        if (!pinchActive) return;
        if (graph.isEditing() || isHtmlTextInputFocused()) {
          pinchActive = false;
          return;
        }
        evt.preventDefault();
        evt.stopPropagation();
        var factor = (typeof evt.scale === 'number' && isFinite(evt.scale) && evt.scale > 0) ? evt.scale : 1;
        targetScale = Math.min(4.0, Math.max(0.15, baseScale * factor));
        if (typeof evt.clientX === 'number') pointerClientX = evt.clientX;
        if (typeof evt.clientY === 'number') pointerClientY = evt.clientY;
        if (pendingRafId == null) {
          pendingRafId = window.requestAnimationFrame(applyZoomFrame);
        }
      }, opts);

      container.addEventListener('gestureend', function (evt) {
        if (!pinchActive) return;
        evt.preventDefault();
        evt.stopPropagation();
        pinchActive = false;
        if (pendingRafId != null) {
          window.cancelAnimationFrame(pendingRafId);
          pendingRafId = null;
        }
        applyZoomFrame();
      }, opts);
    },

    _ensureAllPageRootsMaterialized: function () {
      var ui = this.ui;
      if (!ui || !Array.isArray(ui.pages) || typeof ui.updatePageRoot !== 'function') return;
      var prevExternal = this.isApplyingExternalSync;
      this.isApplyingExternalSync = true;
      try {
        for (var i = 0; i < ui.pages.length; i++) {
          var p = ui.pages[i];
          if (p && !p.root) {
            try {
              ui.updatePageRoot(p);
            } catch (_err) {}
          }
        }
      } finally {
        this.isApplyingExternalSync = prevExternal;
      }
    },

    _markPageDirty: function (pg) {
      var ui = this.ui;
      var target = pg || (ui && ui.currentPage);
      if (!target) return;
      var wasDirty = this._snapshotDirty;
      this._snapshotDirty = true;
      if (!wasDirty) postMessageToNative('canvasTouched', { diagramId: this.diagramId || null });
      if (ui && target === ui.currentPage) {
        if (typeof target.setDiagramModified === 'function') {
          target.setDiagramModified(true);
        } else {
          target.diagramModified = true;
        }
      } else {
        if (typeof target.invalidateNode === 'function') {
          target.invalidateNode();
        } else {
          target.needsUpdate = true;
        }
      }
    },

    _markInactivePageDirty: function (pg) {
      if (!pg || (this.ui && pg === this.ui.currentPage)) return;
      this._markPageDirty(pg);
    },

    _reencodeInactivePageNode: function (pg) {
      var ui = this.ui;
      if (!pg || !ui || pg === ui.currentPage) return;
      if (!pg.root && typeof ui.updatePageRoot === 'function') {
        var prevSync = this.isApplyingExternalSync;
        this.isApplyingExternalSync = true;
        try {
          ui.updatePageRoot(pg);
        } catch (_e) {} finally {
          this.isApplyingExternalSync = prevSync;
        }
      }
      if (pg.root && pg.node && typeof mxCodec === 'function' && typeof EditorUi !== 'undefined' && typeof EditorUi.removeChildNodes === 'function') {
        try {
          var graph = ui.editor && ui.editor.graph;
          var codec = new mxCodec(mxUtils.createXmlDocument());
          var encodedModel = codec.encode(new mxGraphModel(pg.root));
          if (pg.viewState && graph && typeof graph.saveViewState === 'function') {
            graph.saveViewState(pg.viewState, encodedModel);
          }
          EditorUi.removeChildNodes(pg.node);
          pg.node.appendChild(encodedModel);
        } catch (_encErr) {}
      }
      this._markInactivePageDirty(pg);
    },

    _collectSubtreeFromCell: function (rootCell, outList) {
      if (!rootCell) return;
      outList.push(rootCell);
      var kids = rootCell.children;
      if (Array.isArray(kids)) {
        for (var i = 0; i < kids.length; i++) {
          this._collectSubtreeFromCell(kids[i], outList);
        }
      }
    },

    // -----------------------------------------------------------------------
    // 5.1 Load Full Multi-Page Diagram XML + Optional Spotlight Jump
    // -----------------------------------------------------------------------
    loadDiagram: function (diagramId, xmlString, options) {
      var ui = this.ui;
      if (!ui) return false;
      if (this._cancelFirstFrame) this._cancelFirstFrame();
      options = options || {};
      this._autoFitCanvas = false;

      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }
      if (imeFlushTimer) {
        clearTimeout(imeFlushTimer);
        imeFlushTimer = null;
      }
      this._pendingAfterIME = false;
      this._snapshotDirty = false;

      if (typeof options.language === 'string' && options.language.length > 0) {
        this.setLanguage(options.language);
      }
      this.autoBindNewNodes = options.autoBindNewNodes === true;
      if (typeof options.heatmapMode === 'boolean') {
        this.heatmapMode = options.heatmapMode;
      }
      if (typeof options.darkMode === 'boolean' && typeof ui.setDarkMode === 'function') {
        if (Editor.isDarkMode() !== options.darkMode) {
          ui.setDarkMode(options.darkMode);
        }
      }
      this._pendingCreatedNoteIds = {};
      this.elementBindingsMap = {};
      var initialRedactedIds = [];
      if (Array.isArray(options.metadataOverlays)) {
        this._hasMetadataSnapshot = true;
        var nextMetaMap = {};
        for (var mi = 0; mi < options.metadataOverlays.length; mi++) {
          var mItem = options.metadataOverlays[mi];
          if (mItem && mItem.noteId) {
            nextMetaMap[String(mItem.noteId).toUpperCase()] = mItem;
            if (mItem.isRedacted) {
              initialRedactedIds.push(mItem.noteId);
            }
          }
        }
        this.noteMetadataMap = nextMetaMap;
      }

      var fallbackXml =
        '<mxfile host="AexusNotes" version="32.7.4" type="device">' +
        '<diagram id="page-1" name="Page-1">' +
        '<mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1600" pageHeight="1000" math="1" shadow="0">' +
        '<root><mxCell id="0"/><mxCell id="1" parent="0"/></root>' +
        '</mxGraphModel></diagram></mxfile>';

      var effectiveXml = (xmlString && String(xmlString).trim().length > 0) ? String(xmlString) : fallbackXml;
      var title = (options.title || 'Diagram') + '.drawio';

      this.isApplyingExternalSync = true;
      try {
        if (ui.editor.graph.isEditing()) {
          ui.editor.graph.stopEditing(false);
        }

        var localFile = new LocalFile(ui, effectiveXml, title, true);
        ui.fileLoaded(localFile);
        this._ensureAllPageRootsMaterialized();
        // Older diagrams stored the binding on mxCell itself. Keep a single
        // owner so editing or unbinding cannot resurrect the old attribute.
        if (effectiveXml.indexOf('aexusNoteId') !== -1) {
          var cells = [];
          if (ui.pages && ui.pages.length) {
            for (var p = 0; p < ui.pages.length; p++) this._collectSubtreeFromCell(ui.pages[p].root, cells);
          } else this._collectSubtreeFromCell(ui.editor.graph.model.root, cells);
          cells.forEach(function (cell) {
            if (!cell.vertex || !cell.aexusNoteId) return;
            if (!getCellNoteId(cell)) stampCellNoteIdSilently(cell, cell.aexusNoteId);
            delete cell.aexusNoteId;
          });
        }

        if (ui.editor && ui.editor.graph) {
          ui.editor.graph.mathEnabled = true;
        }

        if (options.targetPageId && Array.isArray(ui.pages)) {
          for (var i = 0; i < ui.pages.length; i++) {
            if (ui.pages[i].getId() === options.targetPageId && ui.pages[i] !== ui.currentPage) {
              ui.selectPage(ui.pages[i]);
              break;
            }
          }
        }

        ui.editor.undoManager.clear();
        ui.editor.setModified(false);
        this.diagramId = diagramId;
      } finally {
        this.isApplyingExternalSync = false;
      }

      if (initialRedactedIds.length > 0) {
        this.redactLockedNotesAcrossAllPages(initialRedactedIds);
      }

      if (options.autoBindImportedVertices) {
        this.autoBindAllUnboundPrimaryVertices();
      }

      this._connectSourceCellId = null;
      this._deferChromeEmit = true;
      this._chromeEmitPending = false;
      try {
        if (typeof options.chromeStyle === 'string') {
          this.setChromeStyle(options.chromeStyle);
        } else {
          this.setChromeStyle(this.chromeStyle);
        }
        if (typeof options.showGrid === 'boolean' || typeof options.gridSize === 'number') {
          this.setGridPreferences(options.showGrid, options.gridSize);
        } else {
          this.setGridPreferences(this.showGrid, this.gridSize);
        }
      } finally {
        this._deferChromeEmit = false;
        this._chromeEmitPending = false;
      }

      this._installTrackpadPinchZoom(ui);
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this._emitPagesChanged();
      this._emitChromeState();

      // WKWebView can lay out and snapshot a hidden SVG while suppressing all
      // rAF callbacks. In that state watch the actual drawing pane, not a clock.
      // A subsequent load (even of the same ID) owns a new pair of callbacks.
      var owner = this;
      var frame = 0;
      var timer = 0;
      var hiddenAttempts = 0;
      var disposed = false;
      if (this._postLoadTimer) {
        window.clearTimeout(this._postLoadTimer);
        this._postLoadTimer = 0;
      }
      function cancelReady() {
        disposed = true;
        if (frame) window.cancelAnimationFrame(frame);
        if (timer) window.clearTimeout(timer);
        document.removeEventListener('visibilitychange', observeLayout);
        if (owner._cancelFirstFrame === cancelReady) owner._cancelFirstFrame = null;
      }
      function ready(source) {
        if (disposed || owner.diagramId !== diagramId || owner.ui !== ui) return;
        cancelReady();
        postMessageToNative('firstFrameReady', { diagramId: diagramId, source: source });
      }
      function observeLayout() {
        if (disposed || !document.hidden || timer) return;
        timer = window.setTimeout(function () {
          timer = 0;
          if (disposed || !document.hidden || owner.diagramId !== diagramId || owner.ui !== ui) return;
          var graph = ui.editor.graph;
          var pane = graph.view && graph.view.drawPane;
          var host = graph.container;
          var notReady = !pane || !pane.isConnected || !host || !host.contains(pane) ||
            !host.clientWidth || !host.clientHeight || graph.model.updateLevel > 0;
          if (!notReady) {
            // A populated page needs rendered geometry. A truly empty page
            // needs the mounted SVG viewport but has no measurable shapes.
            var layer = graph.getDefaultParent();
            if (!layer || typeof pane.getBBox !== 'function') {
              notReady = true;
            } else {
              var bounds = pane.getBBox();
              if (graph.model.getChildCount(layer) && !(bounds.width > 0 || bounds.height > 0)) {
                notReady = true;
              }
            }
          }
          if (notReady) {
            if (hiddenAttempts < 15) {
              hiddenAttempts += 1;
              observeLayout();
            }
            return;
          }
          ready('hidden-svg-layout');
        }, 100);
      }
      this._cancelFirstFrame = cancelReady;
      if (typeof window.requestAnimationFrame === 'function') {
        frame = window.requestAnimationFrame(function () {
          if (!disposed) frame = window.requestAnimationFrame(function () { ready('animation-frame'); });
        });
        document.addEventListener('visibilitychange', observeLayout);
        observeLayout();
      } else {
        ready('synchronous');
      }

      if (options.focusAndSelectCellId) {
        var returnSelf = this;
        var haloMs = (typeof options.haloDurationMs === 'number' && options.haloDurationMs > 0)
          ? options.haloDurationMs
          : 820;
        this._postLoadTimer = window.setTimeout(function () {
          returnSelf._postLoadTimer = 0;
          if (returnSelf.diagramId !== diagramId) return;
          if (returnSelf.chromeStyle === 'freeformClean') {
            returnSelf.fitCanvas();
          }
          returnSelf.focusAndSelectCell(options.targetPageId, options.focusAndSelectCellId, haloMs);
        }, 80);
      } else if (options.spotlightCellId || options.spotlightNoteId) {
        var self = this;
        this._postLoadTimer = window.setTimeout(function () {
          self._postLoadTimer = 0;
          if (self.diagramId !== diagramId) return;
          var exactShape = Boolean(options.targetPageId && options.spotlightCellId);
          self.spotlightTarget(options.targetPageId, options.spotlightCellId, options.spotlightNoteId, exactShape);
        }, 80);
      } else if (this.chromeStyle === 'freeformClean') {
        var bridge = this;
        this._postLoadTimer = window.setTimeout(function () {
          bridge._postLoadTimer = 0;
          if (bridge.diagramId === diagramId) bridge.fitCanvas();
        }, 80);
      }

      return true;
    },

    setLanguage: function (langCode) {
      var next = normalizeLangCode(langCode);
      var changed = (this.language !== next);
      this.language = next;
      if (document.documentElement) {
        document.documentElement.lang = (next === 'en') ? 'en' : 'zh-Hans';
      }
      if (typeof mxClient !== 'undefined') {
        mxClient.language = next;
      }

      // Live-update Draw.io internal mxResources dictionary (context menu items, dialogs) with ZERO WebView reload!
      if (changed && typeof mxResources !== 'undefined' && typeof mxUtils !== 'undefined' && typeof mxUtils.get === 'function') {
        var base = (typeof window.RESOURCE_BASE === 'string' && window.RESOURCE_BASE) ? window.RESOURCE_BASE : 'resources/dia';
        var ext = (typeof mxResources.extension === 'string' && mxResources.extension) ? mxResources.extension : '.txt';
        var defaultUrl = base + ext;
        var specialUrl = (next === 'zh') ? (base + '_zh' + ext) : null;
        var self = this;
        var syncActionLabels = function () {
          try {
            var actionsObj = self.ui && self.ui.actions && self.ui.actions.actions;
            if (actionsObj) {
              for (var key in actionsObj) {
                if (!Object.prototype.hasOwnProperty.call(actionsObj, key)) continue;
                var act = actionsObj[key];
                if (!act || typeof act.label !== 'string') continue;
                var localized = mxResources.get(key, null, null);
                if (localized && localized !== key) {
                  act.label = localized;
                }
              }
            }
          } catch (_e) {}
        };

        mxUtils.get(defaultUrl, function (req) {
          if (self.language !== next) return;
          try {
            if (req && typeof req.getText === 'function') {
              mxResources.parse(req.getText());
            }
          } catch (_e) {}
          if (specialUrl) {
            mxUtils.get(specialUrl, function (req2) {
              if (self.language !== next) return;
              try {
                if (req2 && typeof req2.getText === 'function') {
                  mxResources.parse(req2.getText());
                }
              } catch (_e2) {}
              syncActionLabels();
            }, function () {
              syncActionLabels();
            });
          } else {
            syncActionLabels();
          }
        }, function () {});
      }

      this.refreshAllCellOverlays();
      return this.language;
    },

    setDiagramPreferences: function (prefs) {
      if (!prefs) return;
      this._deferOverlayRefresh = true;
      this._overlayRefreshPending = false;
      this._deferChromeEmit = true;
      this._chromeEmitPending = false;
      try {
        if (typeof prefs.language === 'string' && prefs.language.length > 0 && normalizeLangCode(prefs.language) !== this.language) {
          this.setLanguage(prefs.language);
        }
        if (typeof prefs.autoBindNewNodes === 'boolean') {
          this.autoBindNewNodes = prefs.autoBindNewNodes;
        }
        if (typeof prefs.heatmapMode === 'boolean' && this.heatmapMode !== prefs.heatmapMode) {
          this.heatmapMode = prefs.heatmapMode;
          this.refreshAllCellOverlays();
        }
        if (typeof prefs.darkMode === 'boolean' && this.ui && typeof this.ui.setDarkMode === 'function') {
          var darkChanged = (Editor.isDarkMode() !== prefs.darkMode);
          if (darkChanged) {
            this.ui.setDarkMode(prefs.darkMode);
            if (this.chromeStyle === 'freeformClean') {
              this._enforceFreeformInfiniteCanvas(this.ui);
            } else if (this.ui.editor && this.ui.editor.graph && this.ui.editor.graph.view && typeof this.ui.editor.graph.view.validateBackgroundStyles === 'function') {
              this.ui.editor.graph.view.validateBackgroundStyles();
            }
            this.refreshAllCellOverlays();
          }
        }
        if (typeof prefs.advancedShapesOpen === 'boolean' && Boolean(this.advancedShapesOpen) !== prefs.advancedShapesOpen) {
          this.setAdvancedShapesDrawerVisible(prefs.advancedShapesOpen);
        }
        if (typeof prefs.chromeStyle === 'string' && prefs.chromeStyle !== this.chromeStyle) {
          this.setChromeStyle(prefs.chromeStyle);
        }
        var gridShowChanged = typeof prefs.showGrid === 'boolean' && prefs.showGrid !== this.showGrid;
        var gridSizeChanged = typeof prefs.gridSize === 'number' && isFinite(prefs.gridSize) && prefs.gridSize !== this.gridSize;
        if (gridShowChanged || gridSizeChanged) {
          this.setGridPreferences(prefs.showGrid, prefs.gridSize);
        }
      } finally {
        this._deferOverlayRefresh = false;
        this._deferChromeEmit = false;
        if (this._overlayRefreshPending) {
          this._overlayRefreshPending = false;
          this.refreshAllCellOverlays();
        }
        if (this._chromeEmitPending) {
          this._chromeEmitPending = false;
          this._emitChromeState();
        }
      }
    },

    // -----------------------------------------------------------------------
    // 5.2 Graph Model & Multi-Page Listeners (1:1 Auto-Bind, Clone Dedup, Label Sync, Undo/Redo)
    // -----------------------------------------------------------------------
    _isCellAttachedToRoot: function (cell) {
      if (!this.ui || !cell) return false;
      var model = this.ui.editor.graph.getModel();
      var root = model.getRoot();
      var cur = cell;
      while (cur != null) {
        if (cur === root) return true;
        cur = model.getParent(cur);
      }
      return false;
    },

    _currentPageMeta: function () {
      var ui = this.ui;
      if (ui && ui.currentPage) {
        return {
          pageId: ui.currentPage.getId() || 'page-1',
          pageName: ui.currentPage.getName() || 'Page-1'
        };
      }
      return { pageId: 'page-1', pageName: 'Page-1' };
    },

    _reconcileAllPagesAfterPageEdit: function (edit, candidateOrphanNoteIds) {
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph || !Array.isArray(ui.pages)) return;
      this._ensureAllPageRootsMaterialized();

      var graph = ui.editor.graph;
      var model = graph.getModel();
      var newlyInsertedPages = [];
      var changes = (edit && edit.changes) ? edit.changes : [];
      for (var ci = 0; ci < changes.length; ci++) {
        var ch = changes[ci];
        if (!ch) continue;
        // In Draw.io v32.7.4, ChangePage extends SelectPage: `ch.relatedPage` is the inserted/duplicated/removed page!
        var targetPg = ('relatedPage' in ch) ? ch.relatedPage : ch.page;
        if (targetPg) {
          if (ui.pages.indexOf(targetPg) !== -1) {
            if (newlyInsertedPages.indexOf(targetPg) === -1) newlyInsertedPages.push(targetPg);
            this._markPageDirty(targetPg);
          } else if (targetPg.root) {
            // Page was removed -> collect its noteIds as potential orphans
            var remCells = [];
            this._collectSubtreeFromCell(targetPg.root, remCells);
            for (var rc = 0; rc < remCells.length; rc++) {
              var rnid = getCellNoteId(remCells[rc]);
              if (rnid && candidateOrphanNoteIds.indexOf(rnid) === -1) {
                candidateOrphanNoteIds.push(rnid);
              }
            }
          }
        }
      }

      // Scan pre-existing pages first, then newly inserted/duplicated pages so originals keep their noteIds!
      var orderedPages = [];
      for (var p0 = 0; p0 < ui.pages.length; p0++) {
        if (newlyInsertedPages.indexOf(ui.pages[p0]) === -1) orderedPages.push(ui.pages[p0]);
      }
      for (var p1 = 0; p1 < newlyInsertedPages.length; p1++) {
        orderedPages.push(newlyInsertedPages[p1]);
      }

      var claimed = Object.create(null);
      var createdNodes = [];
      var restoredNodes = [];
      for (var pi = 0; pi < orderedPages.length; pi++) {
        var pg = orderedPages[pi];
        if (!pg) continue;
        var rootCell = (pg === ui.currentPage) ? model.getRoot() : pg.root;
        if (!rootCell) continue;
        var pgId = pg.getId() || ('page-' + (pi + 1));
        var pgName = pg.getName() || ('Page-' + (pi + 1));
        var list = [];
        this._collectSubtreeFromCell(rootCell, list);
        for (var li = 0; li < list.length; li++) {
          var cell = list[li];
          var nid = getCellNoteId(cell);
          if (!nid) continue;
          var cellKey = pgId + ':' + cell.id;
          if (!claimed[nid]) {
            claimed[nid] = cellKey;
            if (newlyInsertedPages.indexOf(pg) !== -1) {
              if (this._scrubCellIfMetadataRedacted(cell, pg === ui.currentPage)) {
                this._markPageDirty(pg);
              }
              restoredNodes.push({
                diagramId: this.diagramId,
                pageId: pgId,
                pageName: pgName,
                cellId: cell.id,
                label: getCellRawLabel(graph, cell),
                plainTitle: getCellEffectivePlainTitle(graph, cell),
                noteId: nid
              });
            }
          } else if (claimed[nid] !== cellKey) {
            // Duplicated page cloned an existing noteId -> deduplicate or strip to preserve strict 1:1!
            this._scrubCellIfMetadataRedacted(cell, pg === ui.currentPage);
            this._markPageDirty(pg);
            if (this.autoBindNewNodes) {
              var freshId = generateUUIDv4();
              stampCellNoteIdSilently(cell, freshId);
              this._markPendingBoundNoteId(freshId);
              claimed[freshId] = cellKey;
              createdNodes.push({
                diagramId: this.diagramId,
                pageId: pgId,
                pageName: pgName,
                cellId: cell.id,
                label: getCellRawLabel(graph, cell),
                plainTitle: getCellEffectivePlainTitle(graph, cell),
                noteId: freshId,
                clonedFromNoteId: nid
              });
            } else {
              removeCellNoteIdSilently(cell);
            }
          }
        }
      }

      if (createdNodes.length > 0) {
        postMessageToNative('nodesCreated', {
          diagramId: this.diagramId,
          nodes: createdNodes
        });
      }

      if (restoredNodes.length > 0) {
        postMessageToNative('nodesRestored', {
          diagramId: this.diagramId,
          nodes: restoredNodes
        });
      }

      if (candidateOrphanNoteIds.length > 0) {
        var orphaned = [];
        for (var oi = 0; oi < candidateOrphanNoteIds.length; oi++) {
          var cand = candidateOrphanNoteIds[oi];
          if (!claimed[cand] && orphaned.indexOf(cand) === -1) {
            orphaned.push(cand);
          }
        }
        if (orphaned.length > 0) {
          postMessageToNative('nodesRemovedFromDiagram', {
            diagramId: this.diagramId,
            unreferencedNoteIds: orphaned
          });
        }
      }
    },

    _scrubCellIfMetadataRedacted: function (cell, isCurrentPage) {
      var nid = getCellNoteId(cell);
      if (!nid) return false;
      var meta = this.noteMetadataMap && this.noteMetadataMap[nid];
      if (!meta || !meta.isRedacted) return false;
      var graph = this.ui && this.ui.editor && this.ui.editor.graph;
      if (!graph) return false;
      var raw = getCellRawLabel(graph, cell);
      if (!raw || (raw.indexOf('data-aexus-spec') === -1 && !/<hr\b[^>]*>\s*\$\$/i.test(raw))) {
        return false;
      }
      var primary = extractPrimaryNoteTitle(raw) || meta.title || 'Locked Note';
      stampCellNoteIdSilently(cell, nid, '<b>' + escapeHtml(primary) + '</b>');
      if (isCurrentPage) {
        graph.view.invalidate(cell, false, false);
      }
      return true;
    },

    _installNodeNesting: function (graph) {
      var model = graph.getModel();
      var nativeTarget = graph.isValidDropTarget;
      function canHost(cell) {
        if (!model.isVertex(cell) || !cell.geometry || cell.geometry.relative ||
            graph.isSwimlane(cell) || graph.isPart(cell) || graph.isCellCollapsed(cell) ||
            graph.isCellLocked(cell) || graph.getLockedGroupAncestor(cell)) return false;
        var style = graph.getCurrentCellStyle(cell);
        return style.container != 0 && style.dropTarget != 0 && !style.childLayout &&
          !/(^|;)group(;|$)/.test(cell.style) && !graph.isTransparentBounds(cell) &&
          !isTextCaptionCellStyle(cell.style);
      }

      // Use draw.io's own target highlight, Alt bypass, cycle check and coordinate conversion.
      graph.isValidDropTarget = function (cell, cells, evt) {
        return nativeTarget.apply(this, arguments) || (canHost(cell) && cells.some(function (child) {
          return model.isVertex(child) && !graph.isPart(child) && child.geometry && !child.geometry.relative;
        }));
      };

      // Only select the reparented cards on undo/redo. Ancestors and
      // siblings that moved to make room are not part of the user's drag.
      var nativeSelection = graph.getSelectionCellsForChanges;
      graph.getSelectionCellsForChanges = function (changes) {
        var selection = nativeSelection.apply(this, arguments);
        var moved = new Set();
        changes.forEach(function (change) {
          if (change instanceof mxChildChange && change.previous && change.parent &&
              change.previous !== change.parent && model.isVertex(change.child) &&
              (canHost(change.previous) || canHost(change.parent))) moved.add(change.child);
        });
        return moved.size ? selection.filter(function (cell) { return moved.has(cell); }) : selection;
      };

      // A card reserves a title strip and a small inset. Keep the drop point
      // whenever it fits, otherwise use the next free space below its siblings.
      function fit(parent, children, expanding) {
        var style = graph.getCurrentCellStyle(parent);
        if (!graph.isContainer(parent)) graph.setCellStyles('container', '1', [parent]);
        if (style.verticalAlign !== 'top' && !style.verticalLabelPosition) {
          graph.setCellStyles('verticalAlign', 'top', [parent]);
        }
        var bounds = graph.getBoundingBoxFromGeometry(children);
        var x = Math.max(10, bounds.x);
        var state = graph.view.getState(parent);
        var label = state && state.text && state.text.boundingBox;
        var top = graph.convertValueToString(parent) ? 32 : 10;
        if (label) {
          var spacing = mxUtils.getNumber(style, 'spacing', 2) + mxUtils.getNumber(style, 'spacingTop', 0);
          top = Math.max(top, Math.ceil(label.height / graph.view.scale + spacing + 10));
        }
        var y = Math.max(top, bounds.y);
        var cards = model.getChildVertices(parent).filter(function (cell) {
          return cell.geometry && !cell.geometry.relative && !graph.isPart(cell);
        });
        var moving = new Set(children);
        var siblings = cards.filter(function (cell) {
          var g = cell.geometry;
          return !moving.has(cell) && g.x < x + bounds.width + 10 && g.x + g.width + 10 > x;
        }).sort(function (a, b) { return a.geometry.y - b.geometry.y; });
        // Growing a branch must not push it below the next row. Make room
        // beneath it instead, preserving order and any gaps the user left.
        var push = expanding && !siblings.some(function (cell) { return graph.isCellLocked(cell); });
        var bottom = y + bounds.height + 10;
        siblings.forEach(function (cell) {
          var g = cell.geometry;
          if (g.y >= bottom) return;
          if (push && g.y > bounds.y) {
            graph.cellsMoved([cell], 0, bottom - g.y, false, false);
            bottom += g.height + 10;
          } else {
            y = Math.max(y, g.y + g.height + 10);
            bottom = y + bounds.height + 10;
          }
        });
        if (x !== bounds.x || y !== bounds.y) graph.cellsMoved(children, x - bounds.x, y - bounds.y, false, false);
        var size = parent.geometry.clone();
        var area = graph.getBoundingBoxFromGeometry(cards);
        // Keep the card stack inside the inscribed rectangle of a curved
        // or diamond outline. Fixed-aspect circles stay circular.
        var scale = style.shape === 'ellipse' ? Math.SQRT2 : style.shape === 'rhombus' ? 2 : 1;
        if (scale > 1) {
          size.width = Math.max(size.width, Math.ceil((area.width + 20) * scale));
          size.height = Math.max(size.height, Math.ceil((area.height + 20) * scale), area.height + 2 * top);
          if (style.aspect === 'fixed') size.width = size.height = Math.max(size.width, size.height);
          var dx = (size.width - area.width) / 2 - area.x;
          var dy = (size.height - area.height) / 2 - area.y;
          if (dx || dy) graph.cellsMoved(cards, dx, dy, false, false);
          if (style.shape === 'rhombus' && label) {
            var inset = Math.ceil(Math.min(0.18, (label.width / graph.view.scale + 8) / (2 * size.width)) * size.height);
            if (inset > mxUtils.getNumber(style, 'spacingTop', 0)) graph.setCellStyles('spacingTop', String(inset), [parent]);
          }
        } else {
          size.width = Math.max(size.width, area.x + area.width + 10);
          size.height = Math.max(size.height, area.y + area.height + 10);
        }
        if (size.width !== parent.geometry.width || size.height !== parent.geometry.height) {
          model.setGeometry(parent, size);
        }
      }

      // Perform promotion and ancestor growth in draw.io's move transaction
      // so one Undo restores the original layout, style and hierarchy.
      graph.addListener(mxEvent.MOVE_CELLS, function (_, event) {
        var moved = event.getProperty('cells');
        var parent = event.getProperty('target');
        // When rearranging within one container draw.io omits the drop target.
        if (!parent && moved.length && model.isVertex(moved[0].parent) && graph.isContainer(moved[0].parent)) parent = moved[0].parent;
        if (!parent || !canHost(parent)) return;
        var children = moved.filter(function (cell) {
          return cell.parent === parent && model.isVertex(cell) && !cell.geometry.relative && !graph.isPart(cell);
        });
        if (!children.length) return;
        fit(parent, children);
        while (canHost(parent.parent) && graph.isContainer(parent.parent)) {
          fit(parent.parent, [parent], true);
          parent = parent.parent;
        }
      });
    },

    _installGraphListeners: function (ui) {
      var self = this;
      var graph = ui.editor.graph;
      var model = graph.getModel();

      if (!graph._aexusConvertValueWrapped) {
        graph._aexusConvertValueWrapped = true;
        var origConvertValueToString = graph.convertValueToString;
        graph.convertValueToString = function (cell) {
          var res = origConvertValueToString.apply(this, arguments);
          if (cell && model.isVertex(cell)) {
            var plainRes = extractPrimaryNoteTitle(typeof res === 'string' ? res : '');
            if (!plainRes) {
              var nid = getCellNoteId(cell);
              if (nid) {
                var meta = self.noteMetadataMap && self.noteMetadataMap[nid];
                var fallbackTitle = '';
                if (meta && !meta.isDeleted && meta.title) {
                  fallbackTitle = String(meta.title).trim();
                } else if (cell.value && mxUtils.isNode(cell.value)) {
                  fallbackTitle = String(
                    cell.value.getAttribute('aexusNoteTitle') ||
                    cell.value.getAttribute('aexusLinkedNoteTitle') ||
                    ''
                  ).trim();
                }
                if (fallbackTitle) {
                  return '<b>' + escapeHtml(fallbackTitle) + '</b>';
                }
              }
            }
          }
          return res;
        };
      }

      if (!graph._aexusTooltipWrapped) {
        graph._aexusTooltipWrapped = true;
        var origGetTooltipForCell = graph.getTooltipForCell;
        graph.getTooltipForCell = function (cell) {
          if (cell && cell.value && mxUtils.isNode(cell.value)) {
            var explicitTip = cell.value.getAttribute('tooltip');
            if (explicitTip != null && String(explicitTip).trim() !== '') {
              return origGetTooltipForCell.apply(this, arguments);
            }
            var attrs = cell.value.attributes;
            var hasVisibleCustomAttr = false;
            var lines = [];
            if (attrs) {
              for (var ai = 0; ai < attrs.length; ai++) {
                var aName = String(attrs[ai].nodeName || '');
                var aLower = aName.toLowerCase();
                if (aLower === 'label' || aLower === 'placeholders' || aLower === 'tooltip' || aLower === 'link' || aLower.indexOf('aexus') === 0) {
                  continue;
                }
                if (String(attrs[ai].nodeValue || '').trim() !== '') {
                  hasVisibleCustomAttr = true;
                  lines.push('<b>' + escapeHtml(aName) + ':</b> ' + escapeHtml(String(attrs[ai].nodeValue)));
                }
              }
            }
            return hasVisibleCustomAttr ? lines.join('<br>') : '';
          }
          return origGetTooltipForCell.apply(this, arguments);
        };
      }

      model.addListener(mxEvent.CHANGE, function (_sender, evt) {
        if (self.isApplyingExternalSync) return;
        var edit = evt.getProperty('edit');
        var changes = (edit && edit.changes) ? edit.changes : [];
        if (!changes.length) return;

        var hasStructural = false;
        var needsOverlayRefresh = false;
        var createdNodes = [];
        var restoredNodes = [];
        var renamedNodes = [];
        var removedNoteCandidates = [];
        var pageMeta = self._currentPageMeta();

        var newlyAddedCellIds = Object.create(null);
        var newlyAddedOrdered = [];
        for (var pIdx = 0; pIdx < changes.length; pIdx++) {
          var pch = changes[pIdx];
          if (pch instanceof mxChildChange && pch.parent != null && pch.previous == null && pch.child != null) {
            var sub = [];
            self._collectSubtreeFromCell(pch.child, sub);
            for (var sIdx = 0; sIdx < sub.length; sIdx++) {
              if (sub[sIdx] && sub[sIdx].id != null && !newlyAddedCellIds[sub[sIdx].id]) {
                newlyAddedCellIds[sub[sIdx].id] = true;
                newlyAddedOrdered.push(sub[sIdx]);
              }
            }
          }
        }

        // Build map of noteIds already owned by pre-existing cells on this page OR any other page (materialized!)
        var claimedNoteOwners = Object.create(null);
        if (newlyAddedOrdered.length > 0) {
          self._ensureAllPageRootsMaterialized();
          var liveCells = model.cells || {};
          var liveKeys = Object.keys(liveCells);
          for (var lk = 0; lk < liveKeys.length; lk++) {
            var lc = liveCells[liveKeys[lk]];
            if (!lc || newlyAddedCellIds[lc.id] || !self._isCellAttachedToRoot(lc)) continue;
            var lnid = getCellNoteId(lc);
            if (lnid) {
              claimedNoteOwners[lnid] = lc.id;
            }
          }
          if (Array.isArray(ui.pages) && ui.pages.length > 1) {
            for (var pg = 0; pg < ui.pages.length; pg++) {
              var pageObj = ui.pages[pg];
              if (!pageObj || pageObj === ui.currentPage || !pageObj.root) continue;
              var otherCells = [];
              self._collectSubtreeFromCell(pageObj.root, otherCells);
              for (var oc = 0; oc < otherCells.length; oc++) {
                var onid = getCellNoteId(otherCells[oc]);
                if (onid && !claimedNoteOwners[onid]) {
                  claimedNoteOwners[onid] = 'page:' + pageObj.getId() + ':' + otherCells[oc].id;
                }
              }
            }
          }
        }

        for (var i = 0; i < changes.length; i++) {
          var ch = changes[i];
          if (!ch) continue;

          if (ch instanceof mxChildChange) {
            hasStructural = true;
            needsOverlayRefresh = true;
            if (ch.parent != null && ch.previous == null && ch.child != null) {
              var addedCells = [];
              self._collectSubtreeFromCell(ch.child, addedCells);
              for (var a = 0; a < addedCells.length; a++) {
                var c = addedCells[a];
                if (!isPrimaryEntityVertex(graph, model, c)) continue;
                var existingNoteId = getCellNoteId(c);
                var rawLabel = getCellRawLabel(graph, c);
                var cleanTitle = getCellEffectivePlainTitle(graph, c);

                if (existingNoteId) {
                  self._scrubCellIfMetadataRedacted(c, true);
                  rawLabel = getCellRawLabel(graph, c);
                  cleanTitle = getCellEffectivePlainTitle(graph, c);
                  var ownerKey = claimedNoteOwners[existingNoteId];
                  var isCloneOfExisting = Boolean(ownerKey && ownerKey !== c.id);
                  if (isCloneOfExisting) {
                    if (self.autoBindNewNodes) {
                      var clonedNewId = generateUUIDv4();
                      stampCellNoteIdSilently(c, clonedNewId);
                      self._markPendingBoundNoteId(clonedNewId);
                      claimedNoteOwners[clonedNewId] = c.id;
                      createdNodes.push({
                        diagramId: self.diagramId,
                        pageId: pageMeta.pageId,
                        pageName: pageMeta.pageName,
                        cellId: c.id,
                        label: rawLabel,
                        plainTitle: cleanTitle,
                        noteId: clonedNewId,
                        clonedFromNoteId: existingNoteId
                      });
                    } else {
                      // When autoBindNewNodes is OFF, never let a clone duplicate an existing 1:1 aexusNoteId!
                      removeCellNoteIdSilently(c);
                    }
                  } else {
                    claimedNoteOwners[existingNoteId] = c.id;
                    restoredNodes.push({
                      diagramId: self.diagramId,
                      pageId: pageMeta.pageId,
                      pageName: pageMeta.pageName,
                      cellId: c.id,
                      label: rawLabel,
                      plainTitle: cleanTitle,
                      noteId: existingNoteId
                    });
                  }
                } else if (self.autoBindNewNodes) {
                  var freshNoteId = generateUUIDv4();
                  stampCellNoteIdSilently(c, freshNoteId);
                  self._markPendingBoundNoteId(freshNoteId);
                  claimedNoteOwners[freshNoteId] = c.id;
                  createdNodes.push({
                    diagramId: self.diagramId,
                    pageId: pageMeta.pageId,
                    pageName: pageMeta.pageName,
                    cellId: c.id,
                    label: rawLabel,
                    plainTitle: cleanTitle,
                    noteId: freshNoteId,
                    clonedFromNoteId: null
                  });
                }
              }
            } else if (ch.parent == null && ch.previous != null && ch.child != null) {
              var removedCells = [];
              self._collectSubtreeFromCell(ch.child, removedCells);
              for (var r = 0; r < removedCells.length; r++) {
                var rc = removedCells[r];
                var rNoteId = getCellNoteId(rc);
                if (rNoteId) {
                  removedNoteCandidates.push(rNoteId);
                }
              }
            }
          } else if (ch instanceof mxValueChange) {
            hasStructural = true;
            needsOverlayRefresh = true;
            var vCell = ch.cell;
            var prevNoteId = null;
            if (ch.previous != null && mxUtils.isNode(ch.previous)) {
              prevNoteId = ch.previous.getAttribute('aexusNoteId');
            }
            var curNoteId = getCellNoteId(vCell);
            if (!curNoteId && prevNoteId && self._isKnownOrPendingNote(prevNoteId)) {
              stampCellNoteIdSilently(vCell, prevNoteId);
              curNoteId = prevNoteId.toUpperCase();
            }
            if (curNoteId) {
              self._scrubCellIfMetadataRedacted(vCell, true);
              var newRawLabel = getCellRawLabel(graph, vCell);
              renamedNodes.push({
                diagramId: self.diagramId,
                pageId: pageMeta.pageId,
                pageName: pageMeta.pageName,
                cellId: vCell.id,
                label: newRawLabel,
                plainTitle: getCellEffectivePlainTitle(graph, vCell),
                noteId: curNoteId
              });
            } else if (vCell && vCell.parent && getCellNoteId(vCell.parent) && isTextCaptionCellStyle(vCell.style)) {
              // Child text caption inside a bound composite container=1 vertex was edited!
              var parentCell = vCell.parent;
              if (!extractPrimaryNoteTitle(getCellRawLabel(graph, parentCell))) {
                renamedNodes.push({
                  diagramId: self.diagramId,
                  pageId: pageMeta.pageId,
                  pageName: pageMeta.pageName,
                  cellId: parentCell.id,
                  label: getCellRawLabel(graph, vCell),
                  plainTitle: getCellEffectivePlainTitle(graph, parentCell),
                  noteId: getCellNoteId(parentCell)
                });
              }
            }
          } else if (
            ch instanceof mxRootChange ||
            ch instanceof mxCollapseChange ||
            ch instanceof mxVisibleChange ||
            ch instanceof mxCellAttributeChange
          ) {
            hasStructural = true;
            needsOverlayRefresh = true;
          } else if (
            ch instanceof mxTerminalChange ||
            ch instanceof mxGeometryChange ||
            ch instanceof mxStyleChange
          ) {
            hasStructural = true;
          }
        }

        if (createdNodes.length > 0) {
          postMessageToNative('nodesCreated', {
            diagramId: self.diagramId,
            nodes: createdNodes
          });
        }
        if (restoredNodes.length > 0) {
          postMessageToNative('nodesRestored', {
            diagramId: self.diagramId,
            nodes: restoredNodes
          });
        }
        if (renamedNodes.length > 0) {
          postMessageToNative('nodesRenamed', {
            diagramId: self.diagramId,
            nodes: renamedNodes
          });
        }
        if (removedNoteCandidates.length > 0) {
          var allStillBound = self._collectAllBoundNoteIdsAcrossAllPages();
          var orphaned = [];
          for (var k = 0; k < removedNoteCandidates.length; k++) {
            var cand = removedNoteCandidates[k];
            if (!allStillBound[cand] && orphaned.indexOf(cand) === -1) {
              orphaned.push(cand);
            }
          }
          if (orphaned.length > 0) {
            postMessageToNative('nodesRemovedFromDiagram', {
              diagramId: self.diagramId,
              unreferencedNoteIds: orphaned
            });
          }
        }

        if (hasStructural) {
          self._markPageDirty(ui.currentPage);
          if (needsOverlayRefresh) {
            self.refreshAllCellOverlays();
          }
          self._emitSelectionState();
          self.scheduleSnapshotSync();
        }
      });

      // Multi-page operations (Insert / Duplicate / Delete / Rename / Move / Undo / Redo Page)
      var handleUndoManagerPageEvent = function (_sender, evt) {
        if (self.isApplyingExternalSync) return;
        var edit = evt.getProperty('edit');
        var changes = (edit && edit.changes) ? edit.changes : [];
        var hasPageChange = false;
        for (var i = 0; i < changes.length; i++) {
          var ch = changes[i];
          if (!ch) continue;
          var isPureSelectPage = ('previousPage' in ch) && !('relatedPage' in ch);
          if (!isPureSelectPage && ('relatedPage' in ch || 'page' in ch || 'oldIndex' in ch)) {
            hasPageChange = true;
            break;
          }
        }
        if (hasPageChange) {
          self._reconcileAllPagesAfterPageEdit(edit, []);
          self.refreshAllCellOverlays();
          self._emitSelectionState();
          self._emitPagesChanged();
          self.scheduleSnapshotSync();
        }
      };
      ui.editor.undoManager.addListener(mxEvent.ADD, handleUndoManagerPageEvent);
      ui.editor.undoManager.addListener(mxEvent.UNDO, handleUndoManagerPageEvent);
      ui.editor.undoManager.addListener(mxEvent.REDO, handleUndoManagerPageEvent);

      ui.addListener('pageSelected', function () {
        if (self.isApplyingExternalSync) return;
        self._enforceFreeformInfiniteCanvas(ui);
        self.refreshAllCellOverlays();
        self._emitSelectionState();
        self._emitPagesChanged();
        if (self._autoFitCanvas) self.fitCanvas();
      });

      if (graph.view && typeof graph.view.addListener === 'function') {
        var emitZoom = function () {
          if (!self._applyingAutoFit && !self.isApplyingExternalSync) {
            self._autoFitCanvas = false;
          }
          postMessageToNative('zoomChanged', {
            diagramId: self.diagramId,
            zoomPercent: self._currentZoomPercent()
          });
        };
        graph.view.addListener(mxEvent.SCALE, emitZoom);
        graph.view.addListener(mxEvent.SCALE_AND_TRANSLATE, emitZoom);
      }

      graph.getSelectionModel().addListener(mxEvent.CHANGE, function () {
        if (self.isApplyingExternalSync) return;
        self._emitSelectionState();
      });

      graph.addListener(mxEvent.DOUBLE_CLICK, function (_sender, evt) {
        var mouseEvt = evt.getProperty('event');
        var cell = evt.getProperty('cell');
        if (!cell) return;

        // Sub-diagram link node: consume default text editing and jump directly to target diagram!
        var linkTarget = getCellLinkTarget(cell);
        if (linkTarget) {
          evt.consume();
          if (mouseEvt) mxEvent.consume(mouseEvt);
          if (graph.isEditing() && !self.isComposing()) graph.stopEditing(false);
          graph.setSelectionCell(cell);
          var linkPageMeta = self._currentPageMeta();
          postMessageToNative('openCanvasLink', {
            diagramId: self.diagramId,
            pageId: linkPageMeta.pageId,
            cellId: cell.id,
            aexusLinkTarget: linkTarget,
            shapeLabel: getCellEffectivePlainTitle(graph, cell)
          });
          return;
        }

        var resolved = self._resolveBoundCellForInteraction(cell);
        if (!resolved) return;

        // Bound shape: consume default inline text editing and jump immediately to bound Note!
        evt.consume();
        if (mouseEvt) {
          mxEvent.consume(mouseEvt);
        }
        if (graph.isEditing() && !self.isComposing()) {
          graph.stopEditing(false);
        }
        graph.setSelectionCell(resolved.cell);
        var pageMeta = self._currentPageMeta();
        postMessageToNative('openBoundNote', {
          diagramId: self.diagramId,
          pageId: pageMeta.pageId,
          cellId: resolved.cell.id,
          noteId: resolved.noteId,
          shapeLabel: getCellEffectivePlainTitle(graph, resolved.cell)
        });
      });

      graph.addListener(mxEvent.CLICK, function (_sender, evt) {
        var mouseEvt = evt.getProperty('event');
        var cell = evt.getProperty('cell');
        if (mouseEvt && mouseEvt.altKey && cell) {
          var resolved = self._resolveBoundCellForInteraction(cell);
          if (resolved && resolved.noteId && self._hasLiveBoundNote(resolved.noteId)) {
            postMessageToNative('openNoteInSplitStudio', {
              diagramId: self.diagramId,
              noteId: resolved.noteId,
              cellId: resolved.cell.id
            });
            return;
          }
        }
        if (self.toolMode === 'connect' && (!mouseEvt || (!mouseEvt.altKey && !mouseEvt.metaKey))) {
          if (cell && model.isVertex(cell)) {
            if (!self._connectSourceCellId || self._connectSourceCellId === cell.id) {
              self._connectSourceCellId = cell.id;
              graph.setSelectionCell(cell);
            } else {
              var srcCell = model.getCell(self._connectSourceCellId);
              if (srcCell && model.isVertex(srcCell) && srcCell !== cell) {
                var edgeParent = graph.getDefaultParent();
                var edgeStyle = 'edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=1.8;endArrow=block;endFill=1;';
                model.beginUpdate();
                var createdEdge;
                try {
                  createdEdge = graph.insertEdge(edgeParent, null, '', srcCell, cell, edgeStyle);
                } finally {
                  model.endUpdate();
                }
                self._connectSourceCellId = null;
                self.setToolMode('select');
                if (createdEdge) {
                  graph.setSelectionCell(createdEdge);
                }
              } else {
                self._connectSourceCellId = cell.id;
              }
            }
          } else {
            self._connectSourceCellId = null;
          }
        }
      });
    },

    _serializePagesList: function () {
      var ui = this.ui;
      if (!ui || !Array.isArray(ui.pages) || ui.pages.length === 0) {
        var meta = this._currentPageMeta();
        return [{
          id: meta.pageId,
          name: meta.pageName,
          index: 0
        }];
      }
      var list = [];
      for (var i = 0; i < ui.pages.length; i++) {
        var pg = ui.pages[i];
        if (!pg) continue;
        list.push({
          id: pg.getId() || ('page-' + (i + 1)),
          name: pg.getName() || ('Page-' + (i + 1)),
          index: list.length
        });
      }
      return list;
    },

    _emitPagesChanged: function () {
      if (!this.ui) return;
      var pageMeta = this._currentPageMeta();
      postMessageToNative('pagesChanged', {
        diagramId: this.diagramId,
        pageId: pageMeta.pageId,
        pageName: pageMeta.pageName,
        pages: this._serializePagesList()
      });
    },

    _resolveBoundCellForInteraction: function (cell) {
      if (!cell || !this.ui || !this.ui.editor || !this.ui.editor.graph) return null;
      var model = this.ui.editor.graph.getModel();
      if (!model.isVertex(cell)) return null;

      var directNid = getCellNoteId(cell);
      if (directNid && this._hasLiveBoundNote(directNid)) {
        return { cell: cell, noteId: directNid };
      }

      var parent = cell.parent;
      if (parent && model.isVertex(parent) && parent.id !== '0' && parent.id !== '1') {
        var style = String(cell.style || '');
        var isSubPart = isTextCaptionCellStyle(style) || style.indexOf('part=1') !== -1;
        if (isSubPart) {
          var parentNid = getCellNoteId(parent);
          if (parentNid && this._hasLiveBoundNote(parentNid)) {
            return { cell: parent, noteId: parentNid };
          }
        }
      }
      return null;
    },

    editCellLabel: function (cellId) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return false;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cell = cellId ? model.getCell(cellId) : graph.getSelectionCell();
      if (!cell) return false;

      var target = cell;
      if (!graph.isCellEditable(target)) {
        var caps = getSortedChildCaptionCells(target);
        if (caps.length > 0 && graph.isCellEditable(caps[0])) {
          target = caps[0];
        } else {
          return false;
        }
      }
      graph.setSelectionCell(target);
      if (graph.container && typeof graph.container.focus === 'function') {
        try { graph.container.focus(); } catch (_e) {}
      }
      graph.startEditingAtCell(target);
      return true;
    },

    _emitSelectionState: function () {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cells = graph.getSelectionCells() || [];
      var pageMeta = this._currentPageMeta();
      var pagesList = this._serializePagesList();
      var zoomPct = this._currentZoomPercent();
      var actions = this.ui.actions;
      var arrange = ['duplicate', 'group', 'ungroup', 'removeFromGroup', 'toFront', 'toBack', 'layers'].filter(function (name) {
        var action = actions.get(name);
        return action && action.isEnabled();
      });
      if (cells.length === 0) {
        postMessageToNative('selectionChanged', {
          diagramId: this.diagramId,
          selectionCount: 0,
          arrange: arrange,
          cellId: null,
          noteId: null,
          aexusLinkTarget: null,
          hasLiveBoundNote: false,
          plainTitle: '',
          pageId: pageMeta.pageId,
          pageName: pageMeta.pageName,
          pages: pagesList,
          isVertex: false,
          isEdge: false,
          zoomPercent: zoomPct
        });
        return;
      }
      var primary = cells[0];
      var nid = getCellNoteId(primary);
      var linkTarget = getCellLinkTarget(primary);
      var hasLiveBound = Boolean(nid && this._hasLiveBoundNote(nid));
      var st = graph.getCellStyle(primary) || {};
      var fillHex = (typeof st.fillColor === 'string' && st.fillColor !== 'none') ? st.fillColor : '#FFFFFF';
      var strokeHex = (typeof st.strokeColor === 'string' && st.strokeColor !== 'none') ? st.strokeColor : '#CBD5E1';
      var strokeW = parseFloat(st.strokeWidth || '1.6') || 1.6;
      var isDashed = String(st.dashed || '0') === '1';
      var isRounded = String(st.rounded || '1') !== '0';
      var edgeRouting = 'orthogonal';
      if (String(st.curved || '0') === '1') {
        edgeRouting = 'curved';
      } else if (!st.edgeStyle || st.edgeStyle === 'none') {
        edgeRouting = 'straight';
      }
      postMessageToNative('selectionChanged', {
        diagramId: this.diagramId,
        selectionCount: cells.length,
        arrange: arrange,
        cellId: primary.id,
        noteId: nid,
        aexusLinkTarget: linkTarget,
        hasLiveBoundNote: hasLiveBound,
        plainTitle: getCellEffectivePlainTitle(graph, primary),
        pageId: pageMeta.pageId,
        pageName: pageMeta.pageName,
        pages: pagesList,
        isVertex: model.isVertex(primary),
        isEdge: model.isEdge(primary),
        fillColor: fillHex,
        strokeColor: strokeHex,
        strokeWidth: strokeW,
        isDashed: isDashed,
        isRounded: isRounded,
        edgeRouting: edgeRouting,
        zoomPercent: zoomPct
      });
    },

    // -----------------------------------------------------------------------
    // 5.2b Native Multi-Page CRUD Operations
    // -----------------------------------------------------------------------
    selectPageById: function (pageId) {
      var ui = this.ui;
      if (!ui || !pageId || !Array.isArray(ui.pages)) return false;
      for (var i = 0; i < ui.pages.length; i++) {
        var pg = ui.pages[i];
        if (pg && pg.getId() === pageId) {
          if (pg !== ui.currentPage) {
            if (ui.editor && ui.editor.graph && ui.editor.graph.isEditing() && !this.isComposing()) {
              ui.editor.graph.stopEditing(false);
            }
            ui.selectPage(pg);
          }
          this._emitSelectionState();
          this._emitPagesChanged();
          return true;
        }
      }
      return false;
    },

    insertNewPage: function (name) {
      var ui = this.ui;
      if (!ui || typeof ui.insertPage !== 'function') return null;
      if (ui.editor && ui.editor.graph && ui.editor.graph.isEditing() && !this.isComposing()) {
        ui.editor.graph.stopEditing(false);
      }
      var nextIdx = Array.isArray(ui.pages) ? (ui.pages.length + 1) : 2;
      var trimmed = (typeof name === 'string') ? name.trim() : '';
      var defaultTitle = trimmed.length > 0 ? trimmed : L('第 ' + nextIdx + ' 页', 'Page ' + nextIdx);
      var pageObj = null;
      if (typeof ui.createPage === 'function' && typeof ui.createPageId === 'function') {
        pageObj = ui.insertPage(ui.createPage(defaultTitle, ui.createPageId()));
      } else {
        pageObj = ui.insertPage();
        if (pageObj && typeof pageObj.setName === 'function') {
          pageObj.setName(defaultTitle);
        }
      }
      if (pageObj && ui.currentPage !== pageObj && typeof ui.selectPage === 'function') {
        ui.selectPage(pageObj);
      }
      this._enforceFreeformInfiniteCanvas(ui);
      this._emitSelectionState();
      this._emitPagesChanged();
      this.scheduleSnapshotSync(true);
      return pageObj ? pageObj.getId() : null;
    },

    duplicateCurrentPage: function () {
      var ui = this.ui;
      if (!ui || !ui.currentPage || typeof ui.duplicatePage !== 'function') return null;
      if (ui.editor && ui.editor.graph && ui.editor.graph.isEditing() && !this.isComposing()) {
        ui.editor.graph.stopEditing(false);
      }
      var baseName = ui.currentPage.getName() || L('第 1 页', 'Page 1');
      var copyPage = ui.duplicatePage(ui.currentPage, baseName + L(' 副本', ' Copy'));
      this._enforceFreeformInfiniteCanvas(ui);
      this._emitSelectionState();
      this._emitPagesChanged();
      this.scheduleSnapshotSync(true);
      return copyPage ? copyPage.getId() : (ui.currentPage ? ui.currentPage.getId() : null);
    },

    renamePageById: function (pageId, newName) {
      var ui = this.ui;
      if (!ui || typeof newName !== 'string') return false;
      var trimmed = newName.trim();
      if (!trimmed) return false;
      var target = null;
      if (pageId && Array.isArray(ui.pages)) {
        for (var i = 0; i < ui.pages.length; i++) {
          if (ui.pages[i] && ui.pages[i].getId() === pageId) {
            target = ui.pages[i];
            break;
          }
        }
      }
      if (!target) target = ui.currentPage;
      if (!target) return false;
      if (target.getName() === trimmed) return true;

      if (typeof RenamePage === 'function' && ui.editor && ui.editor.graph) {
        ui.editor.graph.model.execute(new RenamePage(ui, target, trimmed));
      } else if (typeof target.setName === 'function') {
        target.setName(trimmed);
      }
      this._markPageDirty(target);
      this._emitSelectionState();
      this._emitPagesChanged();
      this.scheduleSnapshotSync(true);
      return true;
    },

    removePageById: function (pageId) {
      var ui = this.ui;
      if (!ui || !Array.isArray(ui.pages) || ui.pages.length <= 1 || typeof ui.removePage !== 'function') {
        return false;
      }
      var target = null;
      if (pageId) {
        for (var i = 0; i < ui.pages.length; i++) {
          if (ui.pages[i] && ui.pages[i].getId() === pageId) {
            target = ui.pages[i];
            break;
          }
        }
      }
      if (!target) target = ui.currentPage;
      if (!target) return false;
      ui.removePage(target);
      this._emitSelectionState();
      this._emitPagesChanged();
      this.scheduleSnapshotSync(true);
      return true;
    },

    // -----------------------------------------------------------------------
    // 5.3 Rich Right-Click Context Menu Fusion Items (Universal & Bilingual)
    // -----------------------------------------------------------------------
    _installContextMenuItems: function (ui) {
      var self = this;
      var origAddPopupMenuItems = ui.menus.addPopupMenuItems;
      ui.menus.addPopupMenuItems = function (menu, cell, evt) {
        origAddPopupMenuItems.apply(this, arguments);
        var graph = ui.editor.graph;
        var target = cell || graph.getSelectionCell();
        if (!target || !graph.getModel().isVertex(target)) return;

        menu.addSeparator();
        var linkTarget = getCellLinkTarget(target);
        var noteId = getCellNoteId(target);
        var hasLiveBoundNote = self._hasLiveBoundNote(noteId);
        var shapeTitle = getCellEffectivePlainTitle(graph, target);
        var pageMeta = self._currentPageMeta();
        var elemBinding = self.elementBindingsMap
          ? (self.elementBindingsMap[pageMeta.pageId + ':' + target.id] || self.elementBindingsMap[target.id] || null)
          : null;

        // Route both menus through the same picker and confirmation in Pad.
        var requestBinding = function (unbind) {
          postMessageToNative(unbind ? 'requestUnbindNoteForCell' : 'requestPickExistingNoteForCell', {
            diagramId: self.diagramId, pageId: pageMeta.pageId, cellId: target.id,
            noteId: noteId, aexusLinkTarget: linkTarget, plainTitle: shapeTitle
          });
        };

        if (linkTarget) {
          menu.addItem(L('打开子图 (双击)', 'Open Sub-Diagram (Double-Click)'), null, function () {
            postMessageToNative('openCanvasLink', {
              diagramId: self.diagramId,
              pageId: pageMeta.pageId,
              cellId: target.id,
              aexusLinkTarget: linkTarget,
              shapeLabel: shapeTitle
            });
          });
          menu.addItem(L('编辑文字 (F2)', 'Edit Text (F2)'), null, function () {
            self.editCellLabel(target.id);
          });
          menu.addItem(L('解除子图链接', 'Unlink Sub-Diagram'), null, function () {
            var model = graph.getModel();
            if (target.value && mxUtils.isNode(target.value)) {
              model.beginUpdate();
              try {
                var cloned = target.value.cloneNode(true);
                cloned.removeAttribute('aexusLinkTarget');
                model.setValue(target, cloned);
              } finally {
                model.endUpdate();
              }
              self.refreshAllCellOverlays();
              self._emitSelectionState();
              self.scheduleSnapshotSync(true);
            }
          });
          return;
        }

        if (elemBinding) {
          menu.addItem(L('定位到笔记元素', 'Jump to Note Element'), null, function () {
            postMessageToNative('openElementBinding', {
              diagramId: self.diagramId,
              pageId: pageMeta.pageId,
              cellId: target.id,
              elementId: elemBinding.elementId
            });
          });
          menu.addItem(L('更换绑定元素…', 'Rebind Note Element…'), null, function () {
            requestBinding(false);
          });
          menu.addItem(L('解除元素绑定', 'Unbind Element'), null, function () {
            requestBinding(true);
          });
          menu.addItem(L('编辑文字 (F2)', 'Edit Text (F2)'), null, function () {
            self.editCellLabel(target.id);
          });
          return;
        }

        if (hasLiveBoundNote) {
          menu.addItem(L('打开关联笔记 (双击)', 'Open Bound Note (Double-Click)'), null, function () {
            postMessageToNative('openBoundNote', {
              diagramId: self.diagramId,
              pageId: pageMeta.pageId,
              cellId: target.id,
              noteId: noteId,
              shapeLabel: shapeTitle
            });
          });
          menu.addItem(L('在右侧分屏预览笔记', 'Open Note in Split Preview'), null, function () {
            postMessageToNative('openNoteInSplitStudio', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          menu.addItem(L('更换绑定笔记…', 'Change Bound Note…'), null, function () {
            requestBinding(false);
          });
          menu.addItem(L('解除笔记绑定', 'Unbind Note'), null, function () {
            requestBinding(true);
          });
          menu.addItem(L('编辑文字 (F2)', 'Edit Text (F2)'), null, function () {
            self.editCellLabel(target.id);
          });
          menu.addSeparator();
          menu.addItem(L('投射笔记摘要与公式到形状', 'Project Note Summary & Math'), null, function () {
            postMessageToNative('requestProjectNoteSpec', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          var noteMeta = self.noteMetadataMap && self.noteMetadataMap[noteId];
          if (!noteMeta || !noteMeta.isDetached) {
            menu.addItem(L('将笔记大纲展开为子节点', 'Expand Note Outline to Nodes'), null, function () {
              postMessageToNative('expandNoteOutlineDownstream', {
                diagramId: self.diagramId,
                noteId: noteId,
                cellId: target.id
              });
            });
          }
        } else {
          menu.addItem(L('绑定或新建笔记…', 'Bind or Create Note…'), null, function () {
            requestBinding(false);
          });
          if (noteId) {
            menu.addItem(L('清除失效绑定', 'Clear Broken Binding'), null, function () {
              requestBinding(true);
            });
          }
        }
      };
    },

    // -----------------------------------------------------------------------
    // 5.4 Live SVG Badges on All Bound Vertices (mxCellOverlay)
    // -----------------------------------------------------------------------
    syncElementBindings: function (bindingsArray) {
      var nextBindings = {};
      if (Array.isArray(bindingsArray)) {
        for (var i = 0; i < bindingsArray.length; i++) {
          var b = bindingsArray[i];
          if (!b || !b.cellId) continue;
          if (b.pageId) {
            nextBindings[String(b.pageId) + ':' + String(b.cellId)] = b;
          } else {
            nextBindings[String(b.cellId)] = b;
          }
        }
      }
      this.elementBindingsMap = nextBindings;
      this.refreshAllCellOverlays();
    },

    syncNoteMetadataOverlays: function (metadataArray, heatmapMode) {
      if (typeof heatmapMode === 'boolean') {
        this.heatmapMode = heatmapMode;
      }
      var nextMap = {};
      var nextElemBindings = null;
      var redactedIds = [];
      if (Array.isArray(metadataArray)) {
        this._hasMetadataSnapshot = true;
        for (var i = 0; i < metadataArray.length; i++) {
          var item = metadataArray[i];
          if (!item) continue;
          if (item._kind === 'elementBinding' && item.cellId) {
            if (!nextElemBindings) nextElemBindings = {};
            if (item.pageId) {
              nextElemBindings[String(item.pageId) + ':' + String(item.cellId)] = item;
            } else {
              nextElemBindings[String(item.cellId)] = item;
            }
            continue;
          }
          if (item._kind === 'elementBindingsClear') {
            nextElemBindings = {};
            continue;
          }
          if (item.noteId) {
            var normKey = String(item.noteId).trim().toUpperCase();
            nextMap[normKey] = item;
            if (this._pendingCreatedNoteIds) {
              delete this._pendingCreatedNoteIds[normKey];
            }
            if (item.isRedacted) {
              redactedIds.push(item.noteId);
            }
          }
        }
      }
      if (nextElemBindings !== null) {
        this.elementBindingsMap = nextElemBindings;
      }
      this.noteMetadataMap = nextMap;
      if (redactedIds.length > 0) {
        var scrubbed = this.redactLockedNotesAcrossAllPages(redactedIds);
        if (scrubbed > 0) {
          return;
        }
      }
      this.refreshAllCellOverlays();
    },

    refreshAllCellOverlays: function () {
      if (this._deferOverlayRefresh) {
        this._overlayRefreshPending = true;
        return;
      }
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return;
      var self = this;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cells = model.cells || {};
      var isDark = (typeof Editor !== 'undefined' && typeof Editor.isDarkMode === 'function') ? Editor.isDarkMode() : false;

      var cellsNeedingLabelRepaint = [];

      for (var id in cells) {
        if (!Object.prototype.hasOwnProperty.call(cells, id)) continue;
        var cell = cells[id];
        if (!model.isVertex(cell)) continue;

        if (Array.isArray(cell.overlays)) {
          for (var j = cell.overlays.length - 1; j >= 0; j--) {
            if (cell.overlays[j] && cell.overlays[j]._isAexusNoteOverlay) {
              graph.removeCellOverlay(cell, cell.overlays[j]);
            }
          }
        }

        if (!this._isCellAttachedToRoot(cell)) continue;
        var curPageMeta = this._currentPageMeta();
        var linkTarget = getCellLinkTarget(cell);
        if (linkTarget) {
          var linkBadge = createSubDiagramBadgeUri(isDark);
          var linkOverlay = new mxCellOverlay(
            new mxImage(linkBadge.url, linkBadge.width, linkBadge.height),
            L('打开子图（双击跳转）', 'Open Sub-Diagram (Double-Click)'),
            mxConstants.ALIGN_RIGHT,
            mxConstants.ALIGN_TOP,
            new mxPoint(-10, -2),
            'pointer'
          );
          linkOverlay._isAexusNoteOverlay = true;
          (function (cId, targetId) {
            linkOverlay.addListener(mxEvent.CLICK, function (_sender, evt) {
              var me = evt.getProperty('event');
              if (me) mxEvent.consume(me);
              var targetCell = model.getCell(cId);
              if (targetCell) graph.setSelectionCell(targetCell);
              var pgMeta = self._currentPageMeta();
              postMessageToNative('openCanvasLink', {
                diagramId: self.diagramId,
                pageId: pgMeta.pageId,
                cellId: cId,
                aexusLinkTarget: targetId,
                shapeLabel: targetCell ? getCellEffectivePlainTitle(graph, targetCell) : ''
              });
            });
          })(cell.id, linkTarget);
          graph.addCellOverlay(cell, linkOverlay);
          continue;
        }

        var elemBinding = this.elementBindingsMap
          ? (this.elementBindingsMap[curPageMeta.pageId + ':' + cell.id] || this.elementBindingsMap[cell.id] || null)
          : null;
        if (elemBinding) {
          var elemBadge = createElementBindingBadgeUri(elemBinding.elementKind, isDark);
          var elemTip = (elemBinding.previewText ? (String(elemBinding.previewText) + ' · ') : '')
            + L('点击定位到笔记元素', 'Click to jump to bound note element');
          var elemOverlay = new mxCellOverlay(
            new mxImage(elemBadge.url, elemBadge.width, elemBadge.height),
            elemTip,
            mxConstants.ALIGN_RIGHT,
            mxConstants.ALIGN_TOP,
            new mxPoint(-10, -2),
            'pointer'
          );
          elemOverlay._isAexusNoteOverlay = true;
          (function (cId, elId) {
            elemOverlay.addListener(mxEvent.CLICK, function (_sender, evt) {
              var me = evt.getProperty('event');
              if (me) mxEvent.consume(me);
              var targetCell = model.getCell(cId);
              if (targetCell) graph.setSelectionCell(targetCell);
              var pgMeta = self._currentPageMeta();
              postMessageToNative('openElementBinding', {
                diagramId: self.diagramId,
                pageId: pgMeta.pageId,
                cellId: cId,
                elementId: elId
              });
            });
          })(cell.id, elemBinding.elementId);
          graph.addCellOverlay(cell, elemOverlay);
          continue;
        }

        var nid = getCellNoteId(cell);
        if (!nid) continue;

        var meta = this.noteMetadataMap[nid] || null;
        var isPending = Boolean(this._pendingCreatedNoteIds && this._pendingCreatedNoteIds[nid]);
        // Render overlay when a live non-deleted note exists in `noteMetadataMap`, was just freshly bound locally,
        // or before the first metadata snapshot has arrived so bound shapes never appear blank on initial load.
        // Never mutate `cell.value` here so freshly created/cloned/expanded nodes preserve their `aexusNoteId`
        // while awaiting the async `nodesCreated` -> `syncNoteMetadataOverlays` IPC round-trip!
        if (meta && meta.isDeleted) continue;
        if (!meta && !isPending && this._hasMetadataSnapshot) continue;

        var attrTitle = (cell.value && mxUtils.isNode(cell.value))
          ? String(cell.value.getAttribute('aexusNoteTitle') || cell.value.getAttribute('aexusLinkedNoteTitle') || '').trim()
          : '';
        var rawPlainTitle = getCellEffectivePlainTitle(graph, cell);
        var resolvedLinkedTitle = String((meta && meta.title) || attrTitle || '').trim();
        if (!rawPlainTitle && resolvedLinkedTitle) {
          cellsNeedingLabelRepaint.push(cell);
        }

        var geo = model.getGeometry(cell);
        var geoW = (geo && geo.width) ? geo.width : 0;
        var geoH = (geo && geo.height) ? geo.height : 0;
        var styleStr = String(cell.style || '');
        var isTextShape = /(?:^|;)text(?:;|$)|shape=text/i.test(styleStr);
        var isCompact = isTextShape || (geoW > 0 && geoW < 56) || (geoH > 0 && geoH < 36);

        var badge = createBadgeDataUri(meta, this.heatmapMode, isDark, {
          cellTitle: rawPlainTitle || resolvedLinkedTitle,
          fallbackTitle: attrTitle,
          isCompact: isCompact
        });
        var tooltipParts = [];
        if (meta) {
          tooltipParts.push(meta.title || L('无标题笔记', 'Untitled Note'));
          if (meta.folderName) tooltipParts.push('📁 ' + meta.folderName);
          if (meta.checklistTotal > 0) tooltipParts.push('✓ ' + meta.checklistDone + '/' + meta.checklistTotal);
          if (meta.tags && meta.tags.length > 0) tooltipParts.push('#' + meta.tags.join(' #'));
        }
        var isMacHost = /Mac|iPhone|iPad|iPod/i.test(navigator.platform || navigator.userAgent || '');
        tooltipParts.push(isMacHost
          ? L('点击图标或双击形状打开笔记（⌥点击分屏预览）', 'Click badge or double-click shape to open note (⌥-click for split preview)')
          : L('点击图标或双击形状打开笔记（Alt+点击分屏预览）', 'Click badge or double-click shape to open note (Alt-click for split preview)'));

        var offset;
        if (badge.isHeatmap) {
          var hx = -Math.round(badge.width / 2) - 4;
          offset = new mxPoint(hx, -4);
        } else if (isTextShape) {
          offset = new mxPoint(8, -2);
        } else if (isCompact) {
          offset = new mxPoint(-2, -4);
        } else {
          // Sit neatly on the top border near the top-right shoulder so wrapped inner text and corner arrows stay unobstructed.
          offset = new mxPoint(-12, -3);
        }

        var overlay = new mxCellOverlay(
          new mxImage(badge.url, badge.width, badge.height),
          tooltipParts.join(' · '),
          mxConstants.ALIGN_RIGHT,
          mxConstants.ALIGN_TOP,
          offset,
          'pointer'
        );
        overlay._isAexusNoteOverlay = true;
        (function (boundCellId, boundNoteId) {
          overlay.addListener(mxEvent.CLICK, function (_sender, evt) {
            var me = evt.getProperty('event');
            if (me) mxEvent.consume(me);
            var targetCell = model.getCell(boundCellId);
            if (targetCell) {
              graph.setSelectionCell(targetCell);
            }
            if (me && me.altKey) {
              postMessageToNative('openNoteInSplitStudio', {
                diagramId: self.diagramId,
                noteId: boundNoteId,
                cellId: boundCellId
              });
            } else {
              var pgMeta = self._currentPageMeta();
              postMessageToNative('openBoundNote', {
                diagramId: self.diagramId,
                pageId: pgMeta.pageId,
                cellId: boundCellId,
                noteId: boundNoteId,
                shapeLabel: targetCell ? getCellEffectivePlainTitle(graph, targetCell) : ''
              });
            }
          });
        })(cell.id, nid);

        graph.addCellOverlay(cell, overlay);
      }

      if (cellsNeedingLabelRepaint.length > 0 && graph.view) {
        for (var rIdx = 0; rIdx < cellsNeedingLabelRepaint.length; rIdx++) {
          graph.view.invalidate(cellsNeedingLabelRepaint[rIdx], false, false);
        }
        graph.view.validate();
      }
    },

    // -----------------------------------------------------------------------
    // 5.5 Full Multi-Page XML + Bindings + Directed Edges + SVG Snapshot
    // -----------------------------------------------------------------------
    _collectAllBoundNoteIdsAcrossAllPages: function () {
      var found = {};
      var snapshot = this._extractAllBindingsAndEdges();
      for (var i = 0; i < snapshot.bindings.length; i++) {
        found[snapshot.bindings[i].noteId] = true;
      }
      return found;
    },

    _isCountableXmlVertexElement: function (mxCellEl, hasBoundNote, layerIds) {
      if (!mxCellEl || mxCellEl.getAttribute('vertex') !== '1') return false;
      var id = mxCellEl.getAttribute('id');
      if (id === '0' || id === '1' || id === '__figure_title__' || mxCellEl.getAttribute('parent') === '0') {
        return false;
      }
      var geos = mxCellEl.getElementsByTagName('mxGeometry');
      if (geos.length > 0 && geos[0].getAttribute('relative') === '1') return false;
      var style = String(mxCellEl.getAttribute('style') || '');
      if (style.indexOf('part=1') !== -1 ||
          style.indexOf('childLayout=') !== -1 ||
          style.indexOf('portConstraint=') !== -1 ||
          style.indexOf('shape=line') !== -1 ||
          style.indexOf('shape=partialRectangle') !== -1) {
        return false;
      }
      if (hasBoundNote) return true;
      if (isTextCaptionCellStyle(style)) {
        var parentId = mxCellEl.getAttribute('parent') || '';
        return !parentId || parentId === '1' || Boolean(layerIds && layerIds[parentId]);
      }
      return true;
    },

    _extractAllBindingsAndEdges: function () {
      var ui = this.ui;
      if (!ui || !ui.editor) return { bindings: [], edges: [], nodeCount: 0, edgeCount: 0, pageCount: 1 };
      this._ensureAllPageRootsMaterialized();

      var xmlNode = ui.getXmlFileData(true, false, true);
      var diagrams = xmlNode ? xmlNode.getElementsByTagName('diagram') : [];
      var bindings = [];
      var directedEdges = [];
      var totalVertices = 0;
      var totalEdges = 0;

      if (diagrams && diagrams.length > 0) {
        for (var p = 0; p < diagrams.length; p++) {
          var diagEl = diagrams[p];
          var pageId = diagEl.getAttribute('id') || ('page-' + (p + 1));
          var pageName = diagEl.getAttribute('name') || ('Page-' + (p + 1));
          var rootEl = diagEl.getElementsByTagName('root')[0];
          if (!rootEl) continue;

          var cellNoteMap = {}; // cellId -> noteId
          var parentTextFallback = {}; // parentCellId -> { y, x, text }
          var layerIds = { '1': true };
          var allElements = rootEl.getElementsByTagName('*');

          for (var l = 0; l < allElements.length; l++) {
            var lel = allElements[l];
            if (lel.nodeName === 'mxCell' && lel.getAttribute('parent') === '0') {
              var lid = lel.getAttribute('id');
              if (lid && lid !== '0') {
                layerIds[lid] = true;
              }
            }
          }

          // Pre-scan child text captions sorted by (y, x) ascending for container=1 fallback titles
          for (var t = 0; t < allElements.length; t++) {
            var tel = allElements[t];
            if (tel.nodeName === 'mxCell' && tel.getAttribute('vertex') === '1') {
              var pParent = tel.getAttribute('parent');
              var tStyle = tel.getAttribute('style') || '';
              if (pParent && pParent !== '0' && pParent !== '1' && isTextCaptionCellStyle(tStyle)) {
                var cap = extractPrimaryNoteTitle(tel.getAttribute('value') || '');
                if (!cap) continue;
                var geoEl = tel.getElementsByTagName('mxGeometry')[0];
                var gy = geoEl ? (parseFloat(geoEl.getAttribute('y') || '0') || 0) : 0;
                var gx = geoEl ? (parseFloat(geoEl.getAttribute('x') || '0') || 0) : 0;
                var prev = parentTextFallback[pParent];
                if (!prev || gy < prev.y - 1 || (Math.abs(gy - prev.y) <= 1 && gx < prev.x)) {
                  parentTextFallback[pParent] = { y: gy, x: gx, text: cap };
                }
              }
            }
          }

          for (var c = 0; c < allElements.length; c++) {
            var el = allElements[c];
            if (!el || el.nodeType !== 1) continue;
            var tagName = el.nodeName;

            if (tagName === 'UserObject' || tagName === 'object') {
              var cellId = el.getAttribute('id');
              var innerCell = el.getElementsByTagName('mxCell')[0];
              if (innerCell && innerCell.getAttribute('vertex') === '1') {
                var nid = el.getAttribute('aexusNoteId');
                var hasNid = Boolean(nid && nid.trim().length > 0);
                if (this._isCountableXmlVertexElement(innerCell, hasNid, layerIds)) {
                  totalVertices++;
                }
                if (hasNid && cellId) {
                  var normNid = nid.trim().toUpperCase();
                  var rawLabel = el.getAttribute('label') || '';
                  var fb = parentTextFallback[cellId] ? parentTextFallback[cellId].text : '';
                  var cleanLbl = extractPrimaryNoteTitle(rawLabel) || fb || '';
                  cellNoteMap[cellId] = normNid;
                  bindings.push({
                    pageId: pageId,
                    pageName: pageName,
                    cellId: cellId,
                    cellLabel: cleanLbl,
                    noteId: normNid
                  });
                }
              } else if (innerCell && innerCell.getAttribute('edge') === '1') {
                totalEdges++;
              }
            } else if (tagName === 'mxCell') {
              var parentNodeName = el.parentNode ? el.parentNode.nodeName : '';
              if (parentNodeName === 'UserObject' || parentNodeName === 'object') {
                continue;
              }
              if (el.getAttribute('vertex') === '1') {
                if (this._isCountableXmlVertexElement(el, false, layerIds)) {
                  totalVertices++;
                }
              } else if (el.getAttribute('edge') === '1') {
                totalEdges++;
              }
            }
          }

          // Second pass per page to resolve directed edges between bound vertices
          for (var e = 0; e < allElements.length; e++) {
            var edgeNode = allElements[e];
            if (!edgeNode || edgeNode.nodeType !== 1) continue;
            if (edgeNode.nodeName === 'mxCell' && edgeNode.parentNode &&
                (edgeNode.parentNode.nodeName === 'UserObject' || edgeNode.parentNode.nodeName === 'object')) {
              continue;
            }
            var mxEdge = edgeNode;
            var edgeLabel = '';
            if (edgeNode.nodeName === 'UserObject' || edgeNode.nodeName === 'object') {
              edgeLabel = edgeNode.getAttribute('label') || '';
              mxEdge = edgeNode.getElementsByTagName('mxCell')[0];
            } else if (edgeNode.nodeName === 'mxCell') {
              edgeLabel = edgeNode.getAttribute('value') || '';
            }
            if (mxEdge && mxEdge.getAttribute('edge') === '1') {
              var srcId = mxEdge.getAttribute('source');
              var dstId = mxEdge.getAttribute('target');
              var srcNote = srcId ? cellNoteMap[srcId] : null;
              var dstNote = dstId ? cellNoteMap[dstId] : null;
              if (srcNote && dstNote && srcNote !== dstNote) {
                directedEdges.push({
                  sourceNoteId: srcNote,
                  targetNoteId: dstNote,
                  label: plainTitleFromHtml(edgeLabel)
                });
              }
            }
          }
        }
      }

      return {
        xmlNode: xmlNode,
        bindings: bindings,
        edges: directedEdges,
        nodeCount: totalVertices,
        edgeCount: totalEdges,
        pageCount: Math.max(1, diagrams ? diagrams.length : 1)
      };
    },

    // getSvg argument seven controls canvas.textEnabled, including HTML node and edge labels.
    captureCurrentSvgPreview: function () {
      try {
        var graph = this.ui && this.ui.editor && this.ui.editor.graph;
        if (!graph) return null;
        var bounds = graph.getGraphBounds();
        if (!bounds || bounds.width <= 1 || bounds.height <= 1) return null;
        var svgEl = graph.getSvg(null, 1, 12, true, null, true, true, null, null, false);
        return svgEl ? mxUtils.getXml(svgEl) : null;
      } catch (_err) {
        return null;
      }
    },

    scheduleSnapshotSync: function (immediate) {
      var self = this;
      var wasDirty = this._snapshotDirty;
      this._snapshotDirty = true;
      if (!wasDirty) postMessageToNative('canvasTouched', { diagramId: this.diagramId || null });
      if (!immediate && this.isComposing()) {
        this._pendingAfterIME = true;
        if (!isIMEComposing) {
          var remaining = Math.max(10, Math.ceil(45 - (performance.now() - lastCompositionEndAt)) + 5);
          scheduleDeferredIMEFlush(this, remaining);
        }
        return;
      }
      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }
      var delay = immediate ? 0 : 300;
      this._snapshotTimer = setTimeout(function () {
        self._snapshotTimer = null;
        if (!immediate && self.isComposing()) {
          self._pendingAfterIME = true;
          if (!isIMEComposing) {
            var remaining = Math.max(10, Math.ceil(45 - (performance.now() - lastCompositionEndAt)) + 5);
            scheduleDeferredIMEFlush(self, remaining);
          }
          return;
        }
        self.flushSnapshotNow(false, false, true);
      }, delay);
    },

    restoreSnapshotDirty: function (diagramId) {
      if (this.diagramId === diagramId) this._snapshotDirty = true;
    },

    flushSnapshotNow: function (silentPost, keepActiveEditor, onlyWhenChanged) {
      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }
      if (imeFlushTimer) {
        clearTimeout(imeFlushTimer);
        imeFlushTimer = null;
      }
      this._pendingAfterIME = false;
      if (!this.ui || !this.diagramId) return null;
      var graph = this.ui.editor && this.ui.editor.graph;
      if (graph && graph.isEditing() && !this.isComposing() && !keepActiveEditor) {
        graph.stopEditing(false);
      }
      if (onlyWhenChanged && !this._snapshotDirty) return null;
      var extracted = this._extractAllBindingsAndEdges();
      var xmlString = extracted.xmlNode ? mxUtils.getXml(extracted.xmlNode) : this.ui.getFileData(true);
      var svgPreview = this.captureCurrentSvgPreview();
      var payload = {
        diagramId: this.diagramId,
        xmlContent: xmlString,
        svgPreview: svgPreview,
        nodeCount: extracted.nodeCount,
        edgeCount: extracted.edgeCount,
        pageCount: extracted.pageCount,
        bindings: extracted.bindings,
        directedEdges: extracted.edges
      };
      this._snapshotDirty = false;
      if (!silentPost) {
        postMessageToNative('diagramSnapshot', payload);
      }
      return payload;
    },

    // -----------------------------------------------------------------------
    // 5.6 Surgical Native -> Canvas Sync & Rich Fusion Operations (All Pages!)
    // -----------------------------------------------------------------------
    updateNoteTitleFromNative: function (noteId, newPlainTitle) {
      if (!this.ui || !noteId) return false;
      var targetNoteId = String(noteId).toUpperCase();
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var changed = false;

      this._ensureAllPageRootsMaterialized();
      this.isApplyingExternalSync = true;
      try {
        var updateCellTitleIfMatched = function (cell, isCurrentPage) {
          if (getCellNoteId(cell) !== targetNoteId) return;
          if (isCurrentPage && graph.isEditing() && graph.cellEditor && graph.cellEditor.getEditingCell() === cell) {
            return;
          }
          var currentRaw = getCellRawLabel(graph, cell);
          var currentPrimary = extractPrimaryNoteTitle(currentRaw);

          // If this is a composite container=1 shape whose title lives on a child text caption (xhs.drawio style),
          // update the top-most child caption instead of injecting overlapping text onto the outer box!
          if (!currentRaw && Array.isArray(cell.children) && cell.children.length > 0) {
            var sortedCaps = getSortedChildCaptionCells(cell);
            if (sortedCaps.length > 0) {
              var chCell = sortedCaps[0];
              var childRaw = getCellRawLabel(graph, chCell);
              if (extractPrimaryNoteTitle(childRaw) !== newPlainTitle) {
                var nextChildHtml = rebuildRichLabelWithNewTitle(childRaw, newPlainTitle);
                if (chCell.value != null && mxUtils.isNode(chCell.value)) {
                  chCell.value.setAttribute('label', nextChildHtml);
                } else {
                  chCell.value = nextChildHtml;
                }
                if (isCurrentPage) graph.view.invalidate(chCell, false, false);
                changed = true;
              }
              return;
            }
          }

          if (currentPrimary === newPlainTitle) return;
          var nextHtml = rebuildRichLabelWithNewTitle(currentRaw, newPlainTitle);
          stampCellNoteIdSilently(cell, targetNoteId, nextHtml);
          if (isCurrentPage) {
            graph.view.invalidate(cell, false, false);
          }
          changed = true;
        };

        var cells = model.cells || {};
        for (var cid in cells) {
          if (!Object.prototype.hasOwnProperty.call(cells, cid)) continue;
          if (!this._isCellAttachedToRoot(cells[cid])) continue;
          updateCellTitleIfMatched(cells[cid], true);
        }

        if (Array.isArray(this.ui.pages) && this.ui.pages.length > 1) {
          for (var p = 0; p < this.ui.pages.length; p++) {
            var pg = this.ui.pages[p];
            if (!pg || pg === this.ui.currentPage || !pg.root) continue;
            var beforeChanged = changed;
            changed = false;
            var pgCells = [];
            this._collectSubtreeFromCell(pg.root, pgCells);
            for (var k = 0; k < pgCells.length; k++) {
              updateCellTitleIfMatched(pgCells[k], false);
            }
            if (changed) {
              this._markInactivePageDirty(pg);
            }
            changed = beforeChanged || changed;
          }
        }

        if (changed) {
          this._markPageDirty(this.ui.currentPage);
          graph.view.validate();
          this.scheduleSnapshotSync();
        }
      } finally {
        this.isApplyingExternalSync = false;
      }
      return changed;
    },

    _walkAndMutateAllPagesAndHistory: function (opts) {
      var self = this;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      this._ensureAllPageRootsMaterialized();

      var changedCount = 0;
      var isLikelyMxCellObject = function (obj) {
        return Boolean(obj && typeof obj === 'object' && !obj.nodeType && ('value' in obj || 'children' in obj || typeof obj.getChildCount === 'function'));
      };
      var extractElementNoteId = function (val) {
        if (val && typeof val === 'object' && val.nodeType === 1 && typeof val.getAttribute === 'function') {
          var attr = val.getAttribute('aexusNoteId');
          if (attr && String(attr).trim().length > 0) {
            return String(attr).trim().toUpperCase();
          }
        }
        return null;
      };
      var visitDiagramPageObject = function (pgObj) {
        if (!pgObj || pgObj === self.ui.currentPage) return;
        if (!pgObj.root && typeof self.ui.updatePageRoot === 'function') {
          var prevSync = self.isApplyingExternalSync;
          self.isApplyingExternalSync = true;
          try {
            self.ui.updatePageRoot(pgObj);
          } catch (_e) {} finally {
            self.isApplyingExternalSync = prevSync;
          }
        }
        if (!pgObj.root) return;
        var pSub = [];
        self._collectSubtreeFromCell(pgObj.root, pSub);
        var pChanged = false;
        for (var ps = 0; ps < pSub.length; ps++) {
          if (opts.mutateCell(pSub[ps], false)) {
            pChanged = true;
            changedCount++;
          }
        }
        if (pChanged) {
          self._reencodeInactivePageNode(pgObj);
        }
      };

      // 1) Mutate active page `model.cells` FIRST
      var cells = model.cells || {};
      var currentChanged = false;
      for (var cid in cells) {
        if (!Object.prototype.hasOwnProperty.call(cells, cid)) continue;
        if (opts.mutateCell(cells[cid], true)) {
          currentChanged = true;
          changedCount++;
        }
      }
      if (currentChanged) {
        this._markPageDirty(this.ui.currentPage);
        if (typeof opts.onCurrentPageChanged === 'function') {
          opts.onCurrentPageChanged(graph);
        }
      }

      // 2) Mutate ALL inactive `this.ui.pages` BEFORE `undoManager.history` (whose `candidateRoots` share live `mxCell` refs)
      if (Array.isArray(this.ui.pages)) {
        for (var p = 0; p < this.ui.pages.length; p++) {
          var pg = this.ui.pages[p];
          if (!pg || pg === this.ui.currentPage || !pg.root) continue;
          var pgChanged = false;
          var sub = [];
          this._collectSubtreeFromCell(pg.root, sub);
          for (var s = 0; s < sub.length; s++) {
            if (opts.mutateCell(sub[s], false)) {
              pgChanged = true;
              changedCount++;
            }
          }
          if (pgChanged) {
            this._reencodeInactivePageNode(pg);
          }
        }
      }

      // 3) Mutate ALL `undoManager.history` entries
      if (this.ui.editor.undoManager && Array.isArray(this.ui.editor.undoManager.history)) {
        var hist = this.ui.editor.undoManager.history;
        var helpers = { isLikelyMxCellObject: isLikelyMxCellObject, extractElementNoteId: extractElementNoteId };
        for (var hi = 0; hi < hist.length; hi++) {
          var uEdit = hist[hi];
          var uChanges = (uEdit && uEdit.changes) ? uEdit.changes : [];
          for (var uiIdx = 0; uiIdx < uChanges.length; uiIdx++) {
            var uch = uChanges[uiIdx];
            if (!uch) continue;
            changedCount += opts.mutateUndoChange(uch, helpers) || 0;

            if (uch.relatedPage) visitDiagramPageObject(uch.relatedPage);
            if (uch.page) visitDiagramPageObject(uch.page);
            if (uch.previousPage) visitDiagramPageObject(uch.previousPage);

            var candidateRoots = [];
            if (isLikelyMxCellObject(uch.child)) candidateRoots.push(uch.child);
            if (isLikelyMxCellObject(uch.root)) candidateRoots.push(uch.root);
            if (isLikelyMxCellObject(uch.previous)) candidateRoots.push(uch.previous);
            if (uch.repairIntent && uch.repairIntent.objs) {
              if (isLikelyMxCellObject(uch.repairIntent.objs.undo)) candidateRoots.push(uch.repairIntent.objs.undo);
              if (isLikelyMxCellObject(uch.repairIntent.objs.redo)) candidateRoots.push(uch.repairIntent.objs.redo);
            }

            for (var cr = 0; cr < candidateRoots.length; cr++) {
              var detachedSub = [];
              this._collectSubtreeFromCell(candidateRoots[cr], detachedSub);
              for (var ds = 0; ds < detachedSub.length; ds++) {
                if (opts.mutateCell(detachedSub[ds], false)) {
                  changedCount++;
                }
              }
            }
          }
        }
      }

      // 4) Re-encode inactive pages and refresh overlays/snapshot when any mutation occurred
      if (currentChanged || changedCount > 0) {
        if (Array.isArray(this.ui.pages)) {
          for (var rp = 0; rp < this.ui.pages.length; rp++) {
            var inactivePg = this.ui.pages[rp];
            if (inactivePg && inactivePg !== this.ui.currentPage) {
              this._reencodeInactivePageNode(inactivePg);
            }
          }
        }
        this.refreshAllCellOverlays();
        if (opts.emitSelection) {
          this._emitSelectionState();
        }
        this.scheduleSnapshotSync(true);
      }
      return changedCount;
    },

    redactLockedNotesAcrossAllPages: function (noteIds) {
      if (!this.ui || !Array.isArray(noteIds) || noteIds.length === 0) return 0;
      var targetSet = Object.create(null);
      for (var i = 0; i < noteIds.length; i++) {
        if (noteIds[i]) targetSet[String(noteIds[i]).toUpperCase()] = true;
      }
      var graph = this.ui.editor.graph;

      // Cancel active inline cell editor BEFORE scrubbing if the user was editing a newly-locked note cell
      // so a subsequent `flushSnapshotNow` (`stopEditing(false)`) never commits stale plaintext back!
      if (graph.isEditing() && graph.cellEditor) {
        var editingCell = (typeof graph.cellEditor.getEditingCell === 'function')
          ? graph.cellEditor.getEditingCell()
          : null;
        var editNid = editingCell
          ? (getCellNoteId(editingCell) || (editingCell.parent ? getCellNoteId(editingCell.parent) : null))
          : null;
        if (!editingCell || (editNid && targetSet[editNid])) {
          graph.stopEditing(true);
        }
      }

      var REDACTED_LABEL = '<b>Locked Note</b>';

      return this._walkAndMutateAllPagesAndHistory({
        mutateCell: function (cell, isCurrentPage) {
          var nid = getCellNoteId(cell);
          if (!nid || !targetSet[nid]) return false;
          var raw = getCellRawLabel(graph, cell);
          var hasSensitiveAttrs = Boolean(
            cell.value && typeof cell.value === 'object' && cell.value.nodeType === 1 &&
            (cell.value.hasAttribute('aexusNoteTitle') || cell.value.hasAttribute('tooltip'))
          );
          if (raw === REDACTED_LABEL && !hasSensitiveAttrs) return false;
          stampCellNoteIdSilently(cell, nid, REDACTED_LABEL);
          if (cell.value && typeof cell.value === 'object' && cell.value.nodeType === 1 && typeof cell.value.removeAttribute === 'function') {
            cell.value.removeAttribute('aexusNoteTitle');
            cell.value.removeAttribute('tooltip');
          }
          if (isCurrentPage) {
            graph.view.invalidate(cell, false, false);
          }
          return true;
        },
        onCurrentPageChanged: function (g) {
          g.view.validate();
        },
        mutateUndoChange: function (uch, helpers) {
          var cellNid = uch.cell ? getCellNoteId(uch.cell) : null;
          var valNid = ('value' in uch) ? helpers.extractElementNoteId(uch.value) : null;
          var prevNid = ('previous' in uch) ? helpers.extractElementNoteId(uch.previous) : null;
          var repUndoNid = (uch.repairIntent && uch.repairIntent.values) ? helpers.extractElementNoteId(uch.repairIntent.values.undo) : null;
          var repRedoNid = (uch.repairIntent && uch.repairIntent.values) ? helpers.extractElementNoteId(uch.repairIntent.values.redo) : null;
          var matchesValueTarget = Boolean(
            (cellNid && targetSet[cellNid]) ||
            (valNid && targetSet[valNid]) ||
            (prevNid && targetSet[prevNid]) ||
            (repUndoNid && targetSet[repUndoNid]) ||
            (repRedoNid && targetSet[repRedoNid])
          );
          if (!matchesValueTarget) return 0;
          var delta = 0;
          var scrubUndoValue = function (val) {
            if (!val) return val;
            if (typeof val === 'string') {
              if (val === REDACTED_LABEL) return val;
              delta++;
              return REDACTED_LABEL;
            }
            if (typeof val === 'object' && val.nodeType === 1 && typeof val.getAttribute === 'function') {
              var vNid = helpers.extractElementNoteId(val);
              if (vNid && !targetSet[vNid]) return val;
              var vLbl = val.getAttribute('label') || '';
              var hasMeta = val.hasAttribute('aexusNoteTitle') || val.hasAttribute('tooltip');
              if (vLbl === REDACTED_LABEL && !hasMeta) return val;
              delta++;
              var cloned = val.cloneNode(true);
              cloned.setAttribute('label', REDACTED_LABEL);
              cloned.removeAttribute('aexusNoteTitle');
              cloned.removeAttribute('tooltip');
              return cloned;
            }
            return val;
          };
          if ('value' in uch) uch.value = scrubUndoValue(uch.value);
          if ('previous' in uch && !helpers.isLikelyMxCellObject(uch.previous)) {
            uch.previous = scrubUndoValue(uch.previous);
          }
          if (uch.repairIntent && uch.repairIntent.values) {
            if ('undo' in uch.repairIntent.values && !helpers.isLikelyMxCellObject(uch.repairIntent.values.undo)) {
              uch.repairIntent.values.undo = scrubUndoValue(uch.repairIntent.values.undo);
            }
            if ('redo' in uch.repairIntent.values && !helpers.isLikelyMxCellObject(uch.repairIntent.values.redo)) {
              uch.repairIntent.values.redo = scrubUndoValue(uch.repairIntent.values.redo);
            }
          }
          return delta;
        },
        emitSelection: false
      });
    },

    unbindNotesFromAllPages: function (noteIds) {
      if (!this.ui || !Array.isArray(noteIds) || noteIds.length === 0) return 0;
      var targetSet = Object.create(null);
      for (var i = 0; i < noteIds.length; i++) {
        if (noteIds[i]) {
          var norm = String(noteIds[i]).trim().toUpperCase();
          if (norm) {
            targetSet[norm] = true;
            if (this._pendingCreatedNoteIds) delete this._pendingCreatedNoteIds[norm];
            if (this.noteMetadataMap) delete this.noteMetadataMap[norm];
          }
        }
      }
      var graph = this.ui.editor.graph;
      if (graph.isEditing && graph.isEditing() && graph.cellEditor && typeof graph.cellEditor.getEditingCell === 'function') {
        var editingCell = graph.cellEditor.getEditingCell();
        var editingNid = editingCell ? getCellNoteId(editingCell) : null;
        if (editingNid && targetSet[editingNid]) {
          graph.stopEditing(true);
        }
      }

      return this._walkAndMutateAllPagesAndHistory({
        mutateCell: function (cell) {
          var nid = getCellNoteId(cell);
          if (!nid || !targetSet[nid]) return false;
          removeCellNoteIdSilently(cell);
          return true;
        },
        mutateUndoChange: function (uch, helpers) {
          var delta = 0;
          var stripNoteIdFromUndoValue = function (val) {
            var vNid = helpers.extractElementNoteId(val);
            if (!vNid || !targetSet[vNid]) return val;
            var cloned = val.cloneNode(true);
            bindingKeys.forEach(function (key) { cloned.removeAttribute(key); });
            delta++;
            return cloned;
          };
          if ('value' in uch && !helpers.isLikelyMxCellObject(uch.value)) {
            uch.value = stripNoteIdFromUndoValue(uch.value);
          }
          if ('previous' in uch && !helpers.isLikelyMxCellObject(uch.previous)) {
            uch.previous = stripNoteIdFromUndoValue(uch.previous);
          }
          if (uch.repairIntent && uch.repairIntent.values) {
            if ('undo' in uch.repairIntent.values && !helpers.isLikelyMxCellObject(uch.repairIntent.values.undo)) {
              uch.repairIntent.values.undo = stripNoteIdFromUndoValue(uch.repairIntent.values.undo);
            }
            if ('redo' in uch.repairIntent.values && !helpers.isLikelyMxCellObject(uch.repairIntent.values.redo)) {
              uch.repairIntent.values.redo = stripNoteIdFromUndoValue(uch.repairIntent.values.redo);
            }
          }
          return delta;
        },
        emitSelection: true
      });
    },

    autoBindAllUnboundPrimaryVertices: function () {
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph) return 0;
      this._ensureAllPageRootsMaterialized();
      var graph = ui.editor.graph;
      var model = graph.getModel();
      var createdNodes = [];

      var pages = (Array.isArray(ui.pages) && ui.pages.length > 0) ? ui.pages : [null];
      for (var p = 0; p < pages.length; p++) {
        var pg = pages[p];
        var isCurrent = (!pg || pg === ui.currentPage);
        var rootCell = isCurrent ? model.getRoot() : pg.root;
        if (!rootCell) continue;
        var pageId = pg ? (pg.getId() || ('page-' + (p + 1))) : 'page-1';
        var pageName = pg ? (pg.getName() || ('Page-' + (p + 1))) : 'Page-1';
        var all = [];
        this._collectSubtreeFromCell(rootCell, all);
        for (var i = 0; i < all.length; i++) {
          var c = all[i];
          if (!isPrimaryEntityVertex(graph, isCurrent ? model : null, c)) continue;
          var existingNid = getCellNoteId(c);
          if (existingNid && this._hasLiveBoundNote(existingNid)) continue;
          var freshId = generateUUIDv4();
          stampCellNoteIdSilently(c, freshId);
          this._markPendingBoundNoteId(freshId);
          this._markPageDirty(pg || ui.currentPage);
          createdNodes.push({
            diagramId: this.diagramId,
            pageId: pageId,
            pageName: pageName,
            cellId: c.id,
            label: getCellRawLabel(graph, c),
            plainTitle: getCellEffectivePlainTitle(graph, c),
            noteId: freshId,
            clonedFromNoteId: null
          });
        }
      }

      if (createdNodes.length > 0) {
        postMessageToNative('nodesCreated', {
          diagramId: this.diagramId,
          nodes: createdNodes
        });
        this.refreshAllCellOverlays();
        this._emitSelectionState();
        this.scheduleSnapshotSync(true);
      }
      return createdNodes.length;
    },

    bindCellToExistingNote: function (cellId, noteId, noteTitle, expectedNoteId) {
      if (!this.ui || !noteId) return false;
      var graph = this.ui.editor.graph;
      var cell = cellId ? graph.getModel().getCell(cellId) : graph.getSelectionCell();
      if (!cell || !graph.getModel().isVertex(cell)) return false;

      var prevNid = getCellNoteId(cell);
      if (expectedNoteId !== undefined && (prevNid || null) !== expectedNoteId) return false;
      var normId = String(noteId).toUpperCase();
      var currentRaw = getCellRawLabel(graph, cell);
      var nextLabel = currentRaw;
      var cellStyle = String(cell.style || '');
      var isGroupContainer = (cellStyle.indexOf('group') !== -1 || cellStyle.indexOf('container=1') !== -1)
        && Array.isArray(cell.children) && cell.children.length > 0;
      if (!isGroupContainer && !getCellEffectivePlainTitle(graph, cell) && noteTitle) {
        nextLabel = '<b>' + escapeHtml(noteTitle) + '</b>';
      }
      stampCellNoteIdSilently(cell, normId, nextLabel);
      this._markPendingBoundNoteId(normId);
      if (prevNid && prevNid !== normId && this._pendingCreatedNoteIds && !this._collectAllBoundNoteIdsAcrossAllPages()[prevNid]) {
        delete this._pendingCreatedNoteIds[prevNid];
      }
      this._markPageDirty(this.ui.currentPage);
      graph.view.invalidate(cell, false, false);
      graph.view.validate();
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return true;
    },

    unbindCell: function (cellId, expectedNoteId) {
      if (!this.ui) return false;
      var graph = this.ui.editor.graph;
      var cell = cellId ? graph.getModel().getCell(cellId) : graph.getSelectionCell();
      if (!cell) return false;
      var prevNid = getCellNoteId(cell);
      if (!prevNid || prevNid !== expectedNoteId) return false;
      removeCellNoteIdSilently(cell);
      if (prevNid && this._pendingCreatedNoteIds && !this._collectAllBoundNoteIdsAcrossAllPages()[prevNid]) {
        delete this._pendingCreatedNoteIds[prevNid];
      }
      this._markPageDirty(this.ui.currentPage);
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return true;
    },

    // Drag-and-Drop / Insert Notes & Subgraph Directly onto Active Canvas
    insertNotesOnCanvas: function (notesList, edgesList, dropPoint) {
      if (!this.ui || !Array.isArray(notesList) || notesList.length === 0) return 0;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var parent = graph.getDefaultParent();

      var tr = graph.view.translate;
      var sc = graph.view.scale || 1;
      var scrollLeft = (graph.container && graph.container.scrollLeft) || 0;
      var scrollTop = (graph.container && graph.container.scrollTop) || 0;
      var baseX = 120;
      var baseY = 120;
      if (dropPoint && typeof dropPoint.x === 'number' && typeof dropPoint.y === 'number') {
        var containerRect = graph.container ? graph.container.getBoundingClientRect() : { left: 0, top: 0 };
        var localX = dropPoint.x - containerRect.left + scrollLeft;
        var localY = dropPoint.y - containerRect.top + scrollTop;
        baseX = Math.round(localX / sc - tr.x);
        baseY = Math.round(localY / sc - tr.y);
      } else if (graph.container) {
        var cw = graph.container.clientWidth || 800;
        var ch = graph.container.clientHeight || 600;
        baseX = Math.round((scrollLeft + cw * 0.32) / sc - tr.x);
        baseY = Math.round((scrollTop + ch * 0.28) / sc - tr.y);
      }

      var palette = [
        { fill: '#EFF6FF', stroke: '#2563EB', text: '#1E3A8A' },
        { fill: '#F5F3FF', stroke: '#7C3AED', text: '#4C1D95' },
        { fill: '#ECFDF5', stroke: '#059669', text: '#064E3B' },
        { fill: '#FFF7ED', stroke: '#EA580C', text: '#7C2D12' },
        { fill: '#F0FDFA', stroke: '#0D9488', text: '#134E4A' }
      ];

      var createdCells = [];
      var cellByNoteId = {};
      var cols = Math.max(1, Math.ceil(Math.sqrt(notesList.length)));

      this.isApplyingExternalSync = true;
      model.beginUpdate();
      try {
        for (var i = 0; i < notesList.length; i++) {
          var n = notesList[i];
          var linkTarget = n.aexusLinkTarget ? String(n.aexusLinkTarget) : '';
          var nid = !linkTarget && n.noteId ? String(n.noteId).toUpperCase() : '';
          var col = i % cols;
          var row = Math.floor(i / cols);
          var w = (typeof n.width === 'number' && n.width > 0) ? n.width : 216;
          var h = (typeof n.height === 'number' && n.height > 0) ? n.height : 82;
          var x = baseX + col * (w + 44);
          var y = baseY + row * (h + 42);
          var sw = palette[i % palette.length];

          var doc = mxUtils.createXmlDocument();
          var uo = doc.createElement('UserObject');
          var titleHtml = '<b>' + escapeHtml(n.title || 'Untitled Note') + '</b>';
          if (n.subtitle) {
            titleHtml += '<div data-aexus-spec="1" style="margin-top:3px;font-size:11px;color:inherit;opacity:0.72;">' + escapeHtml(n.subtitle) + '</div>';
          }
          uo.setAttribute('label', titleHtml);
          if (linkTarget) {
            uo.setAttribute('aexusLinkTarget', linkTarget);
          } else if (nid) {
            uo.setAttribute('aexusNoteId', nid);
            this._markPendingBoundNoteId(nid);
          }

          var style = (typeof n.style === 'string' && n.style) ? n.style
            : ('rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=' + sw.fill +
              ';strokeColor=' + sw.stroke + ';fontColor=' + sw.text +
              ';strokeWidth=2;fontSize=13;fontFamily=' + DEFAULT_NODE_FONT + ';spacing=8;');
          var v = graph.insertVertex(parent, null, uo, x, y, w, h, style);
          createdCells.push(v);
          if (nid) cellByNoteId[nid] = v;
        }

        if (Array.isArray(edgesList)) {
          var edgeStyle = 'edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=2;endArrow=block;endFill=1;';
          for (var e = 0; e < edgesList.length; e++) {
            var edge = edgesList[e];
            var sCell = cellByNoteId[String(edge.sourceNoteId || '').toUpperCase()];
            var tCell = cellByNoteId[String(edge.targetNoteId || '').toUpperCase()];
            if (sCell && tCell && sCell !== tCell) {
              graph.insertEdge(parent, null, edge.label || '', sCell, tCell, edgeStyle);
            }
          }
        }
      } finally {
        model.endUpdate();
        this.isApplyingExternalSync = false;
      }

      if (createdCells.length > 0) {
        graph.setSelectionCells(createdCells);
        graph.scrollCellToVisible(createdCells[0], true);
      }
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return createdCells.length;
    },

    // Project a Note's Summary / Checklist / LaTeX Formula onto a Bound Shape (#canvas-pin Spec Card)
    projectNoteSpecOntoCell: function (cellId, noteId, title, specSubtitle, latexFormula) {
      if (!this.ui) return false;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var target = cellId ? model.getCell(cellId) : graph.getSelectionCell();
      if (!target && noteId) {
        var norm = String(noteId).toUpperCase();
        var cells = model.cells || {};
        for (var k in cells) {
          if (getCellNoteId(cells[k]) === norm) { target = cells[k]; break; }
        }
      }
      if (!target || !model.isVertex(target)) return false;

      graph.mathEnabled = true;
      var htmlParts = ['<b>' + escapeHtml(title || 'Untitled Note') + '</b>'];
      if (latexFormula && String(latexFormula).trim().length > 0) {
        htmlParts.push(
          '<div data-aexus-spec="1" style="margin-top:4px;padding-top:4px;border-top:1px solid rgba(100,116,139,0.25);">$$' +
          escapeHtml(String(latexFormula).trim()) +
          '$$</div>'
        );
      } else if (specSubtitle && String(specSubtitle).trim().length > 0) {
        htmlParts.push(
          '<div data-aexus-spec="1" style="margin-top:3px;font-size:11px;color:inherit;opacity:0.75;">' +
          escapeHtml(specSubtitle) +
          '</div>'
        );
      }

      this.isApplyingExternalSync = true;
      model.beginUpdate();
      try {
        var nid = getCellNoteId(target) || (noteId ? String(noteId).toUpperCase() : generateUUIDv4());
        this._markPendingBoundNoteId(nid);
        var doc = mxUtils.createXmlDocument();
        var uo = doc.createElement('UserObject');
        uo.setAttribute('label', htmlParts.join(''));
        uo.setAttribute('aexusNoteId', nid);
        model.setValue(target, uo);

        var geo = model.getGeometry(target);
        if (geo && geo.height < 96) {
          geo = geo.clone();
          geo.height = latexFormula ? 114 : 98;
          if (geo.width < 220) geo.width = 236;
          model.setGeometry(target, geo);
        }
      } finally {
        model.endUpdate();
        this.isApplyingExternalSync = false;
      }

      this.refreshAllCellOverlays();
      this.scheduleSnapshotSync(true);
      return true;
    },

    // Expand a Note's Headings/Checklists as Connected Downstream Child Nodes
    expandDownstreamChildren: function (parentCellId, childSpecs) {
      if (!this.ui || !Array.isArray(childSpecs) || childSpecs.length === 0) return 0;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var source = model.getCell(parentCellId) || graph.getSelectionCell();
      if (!source || !model.isVertex(source)) return 0;

      var parent = model.getParent(source) || graph.getDefaultParent();
      var srcGeo = model.getGeometry(source);
      var startX = (srcGeo ? srcGeo.x + srcGeo.width : 200) + 110;
      var centerY = srcGeo ? (srcGeo.y + srcGeo.height * 0.5) : 240;
      var totalH = childSpecs.length * 68 + Math.max(0, childSpecs.length - 1) * 20;
      var curY = Math.max(40, centerY - totalH * 0.5);

      var spawned = [];
      this.isApplyingExternalSync = true;
      model.beginUpdate();
      try {
        var edgeStyle = 'edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=1.8;endArrow=block;endFill=1;exitX=1;exitY=0.5;entryX=0;entryY=0.5;';
        for (var i = 0; i < childSpecs.length; i++) {
          var item = childSpecs[i];
          var doc = mxUtils.createXmlDocument();
          var uo = doc.createElement('UserObject');
          uo.setAttribute('label', '<b>' + escapeHtml(item.title) + '</b>');
          if (item.noteId) {
            var childNid = String(item.noteId).toUpperCase();
            uo.setAttribute('aexusNoteId', childNid);
            this._markPendingBoundNoteId(childNid);
          }
          var style = 'rounded=1;arcSize=12;whiteSpace=wrap;html=1;fillColor=#F5F3FF;strokeColor=#7C3AED;fontColor=#3B0764;strokeWidth=1.8;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';spacing=6;';
          var v = graph.insertVertex(parent, null, uo, Math.round(startX), Math.round(curY), 200, 64, style);
          graph.insertEdge(parent, null, '', source, v, edgeStyle);
          spawned.push(v);
          curY += 84;
        }
      } finally {
        model.endUpdate();
        this.isApplyingExternalSync = false;
      }

      if (spawned.length > 0) {
        graph.setSelectionCells(spawned);
        graph.scrollCellToVisible(spawned[0], true);
      }
      this.refreshAllCellOverlays();
      this.scheduleSnapshotSync(true);
      return spawned.length;
    },

    // -----------------------------------------------------------------------
    // 5.7 Cross-Page Spotlight Jump, Smooth Return Landing & 120Hz Walkthrough
    // -----------------------------------------------------------------------
    _smoothCenterCell: function (graph, target) {
      if (!graph || !target || !graph.container || !graph.view) return false;
      var container = graph.container;
      var cw = container.clientWidth || 0;
      var ch = container.clientHeight || 0;
      if (cw <= 16 || ch <= 16) return false;

      var state = graph.view.getState(target);
      if (!state) {
        graph.scrollCellToVisible(target, true);
        return true;
      }

      var hasScroll = (typeof mxUtils !== 'undefined' && typeof mxUtils.hasScrollbars === 'function')
        ? mxUtils.hasScrollbars(container)
        : (container.scrollWidth > cw + 2 || container.scrollHeight > ch + 2);

      // Keep the user's framed diagram steady when the target shape is already
      // comfortably inside the visible viewport (clearing top/bottom floating pills).
      var screenLeft = state.x - (hasScroll ? container.scrollLeft : 0);
      var screenTop = state.y - (hasScroll ? container.scrollTop : 0);
      var screenRight = screenLeft + state.width;
      var screenBottom = screenTop + state.height;
      var padLeft = Math.min(48, Math.floor(cw * 0.12));
      var padRight = Math.min(48, Math.floor(cw * 0.12));
      var padTop = Math.min(68, Math.floor(ch * 0.15));
      var padBottom = Math.min(72, Math.floor(ch * 0.16));
      if (screenLeft >= padLeft &&
          screenRight <= (cw - padRight) &&
          screenTop >= padTop &&
          screenBottom <= (ch - padBottom)) {
        return false;
      }

      if (hasScroll) {
        var centerX = state.x + state.width * 0.5;
        var centerY = state.y + state.height * 0.5;
        var maxLeft = Math.max(0, container.scrollWidth - cw);
        var maxTop = Math.max(0, container.scrollHeight - ch);
        var targetLeft = Math.max(0, Math.min(maxLeft, Math.round(centerX - cw * 0.5)));
        var targetTop = Math.max(0, Math.min(maxTop, Math.round(centerY - ch * 0.5)));
        if (typeof container.scrollTo === 'function') {
          try {
            container.scrollTo({ left: targetLeft, top: targetTop, behavior: 'smooth' });
            return true;
          } catch (_e) {}
        }
        container.scrollLeft = targetLeft;
        container.scrollTop = targetTop;
        return true;
      } else {
        var sc = graph.view.scale || 1;
        var startTx = graph.view.translate.x;
        var startTy = graph.view.translate.y;
        var worldCenterX = (state.x + state.width * 0.5) / sc - startTx;
        var worldCenterY = (state.y + state.height * 0.5) / sc - startTy;
        var endTx = (cw * 0.5) / sc - worldCenterX;
        var endTy = (ch * 0.5) / sc - worldCenterY;
        if (Math.abs(endTx - startTx) < 0.5 && Math.abs(endTy - startTy) < 0.5) return false;

        if (this._centerAnimRafId != null) {
          window.cancelAnimationFrame(this._centerAnimRafId);
          this._centerAnimRafId = null;
        }
        var self = this;
        var startedAt = performance.now();
        var duration = 220;
        var tick = function (now) {
          var t = Math.min(1, (now - startedAt) / duration);
          var ease = 1 - Math.pow(1 - t, 3);
          graph.view.setTranslate(startTx + (endTx - startTx) * ease, startTy + (endTy - startTy) * ease);
          if (t < 1) {
            self._centerAnimRafId = window.requestAnimationFrame(tick);
          } else {
            self._centerAnimRafId = null;
          }
        };
        this._centerAnimRafId = window.requestAnimationFrame(tick);
        return true;
      }
    },

    _cancelPostLoadTimer: function () {
      if (this._postLoadTimer) {
        window.clearTimeout(this._postLoadTimer);
        this._postLoadTimer = 0;
      }
    },

    focusAndSelectCell: function (pageId, cellId, haloDurationMs) {
      this._cancelPostLoadTimer();
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph || !cellId) return false;
      this._ensureAllPageRootsMaterialized();

      if (pageId && this._currentPageMeta().pageId !== pageId) {
        var explicitPage = (ui.pages || []).find(function (candidate) { return candidate.getId() === pageId; });
        if (explicitPage) {
          ui.selectPage(explicitPage);
        }
      }

      var graph = ui.editor.graph;
      var model = graph.getModel();
      var target = model.getCell(cellId);

      // Search across all pages if not on the current page
      if (!target && Array.isArray(ui.pages) && ui.pages.length > 1) {
        for (var p = 0; p < ui.pages.length; p++) {
          var pg = ui.pages[p];
          if (!pg || pg === ui.currentPage || !pg.root) continue;
          var sub = [];
          this._collectSubtreeFromCell(pg.root, sub);
          for (var s = 0; s < sub.length; s++) {
            if (sub[s] && sub[s].id === cellId) {
              ui.selectPage(pg);
              target = model.getCell(cellId);
              break;
            }
          }
          if (target) break;
        }
      }

      if (!target) return false;

      // Expand any collapsed ancestor groups/swimlanes
      var anc = model.getParent(target);
      while (anc && anc !== model.getRoot()) {
        if (model.isCollapsed(anc)) {
          model.setCollapsed(anc, false);
        }
        anc = model.getParent(anc);
      }

      if (graph.view && graph.view.scale < 0.55) {
        this._autoFitCanvas = false;
        graph.zoomTo(1.0);
      }
      graph.setSelectionCell(target);

      var self = this;
      var runCenterAndHalo = function () {
        if (!self.ui || !self.ui.editor || !self.ui.editor.graph) return;
        if (self._smoothCenterCell(graph, target)) {
          self._cancelPostLoadTimer();
        self._autoFitCanvas = false;
        }

        while (self._activeHighlights.length > 0) {
          var oldH = self._activeHighlights.pop();
          try { oldH.destroy(); } catch (_e) {}
        }

        var isDark = (typeof Editor !== 'undefined' && typeof Editor.isDarkMode === 'function') ? Editor.isDarkMode() : false;
        var haloColor = isDark ? '#0A84FF' : '#007AFF';
        var highlight = new mxCellHighlight(graph, haloColor, 5, true);
        var state = graph.view.getState(target);
        if (state) {
          highlight.highlight(state);
          if (highlight.shape && highlight.shape.node) {
            highlight.shape.node.classList.add('aexus-return-halo');
          }
          self._activeHighlights.push(highlight);
          var durationMs = (typeof haloDurationMs === 'number' && haloDurationMs >= 200) ? haloDurationMs : 820;
          setTimeout(function () {
            var idx = self._activeHighlights.indexOf(highlight);
            if (idx !== -1) self._activeHighlights.splice(idx, 1);
            try { highlight.destroy(); } catch (_e) {}
          }, durationMs);
        }
      };

      if (graph.container && graph.container.clientWidth > 16 && graph.container.clientHeight > 16) {
        runCenterAndHalo();
      } else {
        setTimeout(runCenterAndHalo, 60);
      }

      this._emitSelectionState();
      return true;
    },

    spotlightTarget: function (pageId, cellId, noteId, preferReadableZoom) {
      this._cancelPostLoadTimer();
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph) return false;
      this._ensureAllPageRootsMaterialized();

      if (pageId && this._currentPageMeta().pageId !== pageId) {
        var page = (ui.pages || []).find(function (candidate) { return candidate.getId() === pageId; });
        if (!page) return false;
        ui.selectPage(page);
      }

      var graph = ui.editor.graph;
      var model = graph.getModel();
      var normNid = noteId ? String(noteId).toUpperCase() : null;
      var target = cellId ? model.getCell(cellId) : null;
      if (pageId && cellId && !target) return false;

      if (!target && normNid) {
        var cells = model.cells || {};
        for (var cid in cells) {
          if (this._isCellAttachedToRoot(cells[cid]) && getCellNoteId(cells[cid]) === normNid) {
            target = cells[cid];
            break;
          }
        }
      }

      // Search across inactive pages when target lives on another page!
      if (!target && !pageId && Array.isArray(ui.pages) && ui.pages.length > 1) {
        for (var p = 0; p < ui.pages.length; p++) {
          var pg = ui.pages[p];
          if (!pg || pg === ui.currentPage || !pg.root) continue;
          var sub = [];
          this._collectSubtreeFromCell(pg.root, sub);
          var matchedId = null;
          for (var s = 0; s < sub.length; s++) {
            if ((cellId && sub[s].id === cellId) || (normNid && getCellNoteId(sub[s]) === normNid)) {
              matchedId = sub[s].id;
              break;
            }
          }
          if (matchedId) {
            ui.selectPage(pg);
            target = model.getCell(matchedId);
            break;
          }
        }
      }

      if (!target) return false;

      // Expand any collapsed ancestor groups/swimlanes so the target cell has a visible state
      var anc = model.getParent(target);
      while (anc && anc !== model.getRoot()) {
        if (model.isCollapsed(anc)) {
          model.setCollapsed(anc, false);
        }
        anc = model.getParent(anc);
      }

      graph.setSelectionCell(target);
      graph.scrollCellToVisible(target, true);

      while (this._activeHighlights.length > 0) {
        var oldH = this._activeHighlights.pop();
        try { oldH.destroy(); } catch (_e) {}
      }

      var highlight = new mxCellHighlight(graph, '#F08705', 4, true);
      highlight.highlight(graph.view.getState(target));
      this._activeHighlights.push(highlight);

      var viewportObserver = null;
      var readableFitTimer = null;
      if (preferReadableZoom) {
        this._autoFitCanvas = false;
        var needsReadableFit = graph.view.scale < 0.5;
        var revealInViewport = function () {
          if (!highlight.shape || graph.getSelectionCell() !== target) return;
          if (needsReadableFit) {
            clearTimeout(readableFitTimer);
            readableFitTimer = setTimeout(function () {
              needsReadableFit = false;
              if (highlight.shape && graph.getSelectionCell() === target && graph.view.scale < 0.5 && !graph.isEditing()) {
                ui.fitDiagramToWindow(1, new mxRectangle(18, 18, 18, 18), false, false);
              }
            }, 100);
          }
          var state = graph.view.getState(target);
          if (!state || !state.shape || !state.shape.node || graph.isEditing()) return;
          var container = graph.container;
          var box = state.shape.node.getBoundingClientRect();
          var viewport = container.getBoundingClientRect();
          if (box.width <= container.clientWidth && box.height <= container.clientHeight &&
              (box.left < viewport.left || box.top < viewport.top ||
               box.right > viewport.left + container.clientWidth ||
               box.bottom > viewport.top + container.clientHeight)) {
            graph.scrollCellToVisible(target, true);
          }
        };
        if (typeof ResizeObserver === 'function') {
          viewportObserver = new ResizeObserver(revealInViewport);
          viewportObserver.observe(graph.container);
        }
        revealInViewport();
      }

      var self = this;
      setTimeout(function () {
        if (viewportObserver) viewportObserver.disconnect();
        clearTimeout(readableFitTimer);
        var idx = self._activeHighlights.indexOf(highlight);
        if (idx !== -1) self._activeHighlights.splice(idx, 1);
        try { highlight.destroy(); } catch (_e) {}
      }, 2200);

      this._emitSelectionState();
      return true;
    },

    getTopologicalWalkthroughSteps: function () {
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph) return [];
      var graph = ui.editor.graph;
      var model = graph.getModel();
      var cells = model.cells || {};
      var pageMeta = this._currentPageMeta();

      var vertices = [];
      var vertexById = {};
      for (var cid in cells) {
        if (!Object.prototype.hasOwnProperty.call(cells, cid)) continue;
        var c = cells[cid];
        if (!this._isCellAttachedToRoot(c)) continue;
        if (!isPrimaryEntityVertex(graph, model, c)) continue;
        var geo = graph.view.getState(c) || model.getGeometry(c) || { x: 0, y: 0 };
        var item = {
          pageId: pageMeta.pageId,
          pageName: pageMeta.pageName,
          cellId: c.id,
          plainTitle: getCellEffectivePlainTitle(graph, c) || 'Untitled Node',
          noteId: getCellNoteId(c),
          x: geo.x || 0,
          y: geo.y || 0
        };
        vertices.push(item);
        vertexById[c.id] = item;
      }

      vertices.sort(function (a, b) {
        if (Math.abs(a.y - b.y) > 36) return a.y - b.y;
        return a.x - b.x;
      });

      var inDeg = {};
      var adj = {};
      for (var i = 0; i < vertices.length; i++) {
        inDeg[vertices[i].cellId] = 0;
        adj[vertices[i].cellId] = [];
      }

      for (var eid in cells) {
        var ec = cells[eid];
        if (!ec || !model.isEdge(ec) || !this._isCellAttachedToRoot(ec)) continue;
        var s = ec.source ? ec.source.id : null;
        var t = ec.target ? ec.target.id : null;
        if (s && t && s !== t && vertexById[s] && vertexById[t]) {
          adj[s].push(t);
          inDeg[t] = (inDeg[t] || 0) + 1;
        }
      }

      var queue = vertices.filter(function (v) { return (inDeg[v.cellId] || 0) === 0; }).map(function (v) { return v.cellId; });
      var visited = {};
      var ordered = [];

      while (queue.length > 0) {
        var cur = queue.shift();
        if (visited[cur]) continue;
        visited[cur] = true;
        ordered.push(vertexById[cur]);
        var nexts = adj[cur] || [];
        for (var n = 0; n < nexts.length; n++) {
          var nxt = nexts[n];
          inDeg[nxt] = (inDeg[nxt] || 1) - 1;
          if (inDeg[nxt] <= 0 && !visited[nxt]) {
            queue.push(nxt);
          }
        }
      }

      for (var r = 0; r < vertices.length; r++) {
        if (!visited[vertices[r].cellId]) {
          ordered.push(vertices[r]);
        }
      }
      return ordered;
    },

    runAutoLayout: function (direction) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return false;
      var graph = this.ui.editor.graph;
      var dir = direction === 'TB' ? mxConstants.DIRECTION_NORTH : mxConstants.DIRECTION_WEST;
      var layout = new mxHierarchicalLayout(graph, dir);
      layout.intraCellSpacing = 36;
      layout.interRankCellSpacing = 96;
      layout.disableEdgeStyle = false;
      graph.getModel().beginUpdate();
      try {
        layout.execute(graph.getDefaultParent());
      } finally {
        graph.getModel().endUpdate();
      }
      this.scheduleSnapshotSync(true);
      return true;
    },

    // -----------------------------------------------------------------------
    // 5.7b Freeform Tool Modes, Quick Stencil Shapes, Semantic Styles & Alignment
    // -----------------------------------------------------------------------
    _applyToolModeInternal: function (mode, emitState) {
      var valid = (mode === 'pan' || mode === 'connect') ? mode : 'select';
      this.toolMode = valid;
      if (valid !== 'connect') {
        this._connectSourceCellId = null;
      }
      if (document.body) {
        document.body.setAttribute('data-aexus-tool', valid);
      }
      var graph = this.ui && this.ui.editor && this.ui.editor.graph;
      if (graph && graph.panningHandler) {
        if (valid === 'pan') {
          graph.panningHandler.useLeftButtonForPanning = true;
          graph.panningHandler.ignoreCell = true;
        } else {
          graph.panningHandler.useLeftButtonForPanning = false;
          graph.panningHandler.ignoreCell = false;
        }
      }
      if (emitState !== false) {
        this._emitChromeState();
      }
      return true;
    },

    setToolMode: function (mode) {
      return this._applyToolModeInternal(mode, true);
    },

    setAdvancedShapesDrawerVisible: function (visible) {
      this.advancedShapesOpen = Boolean(visible);
      if (document.body) {
        document.body.setAttribute('data-aexus-shapes-drawer', this.advancedShapesOpen ? 'open' : 'closed');
      }
      if (this.ui && this.chromeStyle === 'freeformClean') {
        this.ui.hsplitPosition = this.advancedShapesOpen ? 224 : 0;
        if (typeof this.ui.refresh === 'function') {
          try { this.ui.refresh(true); } catch (_e) {}
        }
        if (this.ui.editor && this.ui.editor.graph) {
          this.ui.editor.graph.sizeDidChange();
        }
      }
      this._emitChromeState();
      return this.advancedShapesOpen;
    },

    toggleAdvancedShapesDrawer: function () {
      return this.setAdvancedShapesDrawerVisible(!this.advancedShapesOpen);
    },

    fitCanvas: function () {
      this._cancelPostLoadTimer();
      var ui = this.ui;
      if (!ui) return false;
      this._applyingAutoFit = true;
      try {
        if (this.chromeStyle !== 'freeformClean') {
          var action = ui.actions.get('fitWindow');
          if (action) action.funct();
        } else {
          var graph = ui.editor.graph;
          if (graph.isEditing()) {
            return false;
          }
          if (graph.container.clientWidth <= 48 || graph.container.clientHeight <= 48) {
            this._autoFitCanvas = true;
            return false;
          }
          ui.setFitWindowEnabled(false);
          ui.fitDiagramToWindow(1.1, new mxRectangle(36, 72, 36, 80), false, true);
          this._autoFitCanvas = true;
        }
      } finally {
        this._applyingAutoFit = false;
      }
      this._emitChromeState();
      return true;
    },

    setZoomScale: function (scale) {
      var graph = this.ui && this.ui.editor && this.ui.editor.graph;
      if (!graph || !graph.view) return false;
      var clamped = Math.max(0.2, Math.min(4.0, Number(scale) || 1.0));
      this._cancelPostLoadTimer();
      this._autoFitCanvas = false;
      if (this.ui && typeof this.ui.setFitWindowEnabled === 'function') {
        this.ui.setFitWindowEnabled(false);
      }
      graph.zoomTo(clamped);
      this._emitChromeState();
      return true;
    },

    insertQuickShape: function (shapeKind, options) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return null;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var parent = graph.getDefaultParent();
      options = options || {};

      if (graph.isEditing() && !this.isComposing()) {
        graph.stopEditing(false);
      }

      // Smart Edge: connect 2+ selected vertices directly, or insert an unbound orthogonal connector
      if (shapeKind === 'smartEdge') {
        var selVertices = (graph.getSelectionCells() || []).filter(function (c) {
          return c && model.isVertex(c);
        });
        var edgeStyle = 'edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=1.8;endArrow=block;endFill=1;';
        if (selVertices.length >= 2) {
          var createdEdges = [];
          model.beginUpdate();
          try {
            for (var si = 0; si < selVertices.length - 1; si++) {
              createdEdges.push(graph.insertEdge(parent, null, '', selVertices[si], selVertices[si + 1], edgeStyle));
            }
          } finally {
            model.endUpdate();
          }
          if (createdEdges.length > 0) {
            graph.setSelectionCells(createdEdges);
          }
          this.setToolMode('select');
          return createdEdges.length > 0 ? createdEdges[0].id : null;
        }
        // Otherwise toggle into interactive 2-click / drag connect mode!
        this.setToolMode(this.toolMode === 'connect' ? 'select' : 'connect');
        return 'connect-mode';
      }

      var isDark = (typeof Editor !== 'undefined' && Editor.isDarkMode && Editor.isDarkMode());
      var presets = {
        roundedCard: {
          w: 188, h: 68, title: L('核心模块', 'Core Module'),
          style: 'rounded=1;arcSize=16;whiteSpace=wrap;html=1;fillColor=' + (isDark ? '#262629' : '#FFFFFF') +
            ';strokeColor=' + (isDark ? '#52525B' : '#CBD5E1') + ';fontColor=' + (isDark ? '#F4F4F5' : '#1E293B') +
            ';strokeWidth=1.6;fontSize=13;fontFamily=' + DEFAULT_NODE_FONT + ';spacing=8;'
        },
        rectangle: {
          w: 180, h: 64, title: L('处理单元', 'Process'),
          style: 'rounded=1;arcSize=6;whiteSpace=wrap;html=1;fillColor=' + (isDark ? '#27272A' : '#F8FAFC') +
            ';strokeColor=#64748B;fontColor=' + (isDark ? '#F8FAFC' : '#0F172A') +
            ';strokeWidth=1.6;fontSize=13;fontFamily=' + DEFAULT_NODE_FONT + ';spacing=8;'
        },
        pill: {
          w: 168, h: 52, title: L('起止 / 阶段', 'Start / Stage'),
          style: 'rounded=1;arcSize=50;whiteSpace=wrap;html=1;fillColor=' + (isDark ? '#172554' : '#EFF6FF') +
            ';strokeColor=#3B82F6;fontColor=' + (isDark ? '#DBEAFE' : '#1E3A8A') +
            ';strokeWidth=1.8;fontSize=13;fontFamily=' + DEFAULT_NODE_FONT + ';spacing=10;'
        },
        diamond: {
          w: 150, h: 86, title: L('条件分支', 'Decision'),
          style: 'rhombus;whiteSpace=wrap;html=1;rounded=1;arcSize=12;fillColor=' + (isDark ? '#451A03' : '#FFFBEB') +
            ';strokeColor=#F59E0B;fontColor=' + (isDark ? '#FEF3C7' : '#78350F') +
            ';strokeWidth=1.8;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        circle: {
          w: 88, h: 88, title: L('状态点', 'State'),
          style: 'ellipse;whiteSpace=wrap;html=1;aspect=fixed;fillColor=' + (isDark ? '#064E3B' : '#ECFDF5') +
            ';strokeColor=#10B981;fontColor=' + (isDark ? '#D1FAE5' : '#064E3B') +
            ';strokeWidth=1.8;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        database: {
          w: 126, h: 88, title: L('数据存储', 'Database'),
          style: 'shape=cylinder3;whiteSpace=wrap;html=1;boundedLbl=1;backgroundOutline=1;size=12;fillColor=' +
            (isDark ? '#2E1065' : '#F5F3FF') + ';strokeColor=#8B5CF6;fontColor=' + (isDark ? '#EDE9FE' : '#4C1D95') +
            ';strokeWidth=1.8;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        text: {
          w: 156, h: 38, title: L('文本批注', 'Text Label'),
          style: 'text;html=1;strokeColor=none;fillColor=none;align=center;verticalAlign=middle;whiteSpace=wrap;rounded=0;fontSize=14;fontStyle=1;fontColor=' +
            (isDark ? '#E4E4E7' : '#334155') + ';fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        container: {
          w: 320, h: 210, title: L('系统子域 / 分组泳道', 'Group / Swimlane'),
          style: 'swimlane;whiteSpace=wrap;html=1;rounded=1;arcSize=10;startSize=30;fillColor=' +
            (isDark ? '#27272A' : '#F1F5F9') + ';swimlaneFillColor=' + (isDark ? '#1E1E21' : '#FFFFFF') +
            ';strokeColor=#94A3B8;fontColor=' + (isDark ? '#F4F4F5' : '#0F172A') +
            ';strokeWidth=1.6;fontSize=13;fontStyle=1;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        parallelogram: {
          w: 176, h: 62, title: L('数据输入 / 输出', 'Data I/O'),
          style: 'shape=parallelogram;perimeter=parallelogramPerimeter;whiteSpace=wrap;html=1;fixedSize=1;rounded=1;fillColor=' +
            (isDark ? '#134E4A' : '#F0FDFA') + ';strokeColor=#14B8A6;fontColor=' + (isDark ? '#CCFBF1' : '#134E4A') +
            ';strokeWidth=1.6;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        hexagon: {
          w: 172, h: 66, title: L('核心算子 / 服务', 'Service / Operator'),
          style: 'shape=hexagon;perimeter=hexagonPerimeter2;whiteSpace=wrap;html=1;fixedSize=1;size=18;rounded=1;fillColor=' +
            (isDark ? '#500724' : '#FDF2F8') + ';strokeColor=#EC4899;fontColor=' + (isDark ? '#FCE7F3' : '#831843') +
            ';strokeWidth=1.6;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        cloud: {
          w: 178, h: 96, title: L('云端集群 / API', 'Cloud / API'),
          style: 'ellipse;shape=cloud;whiteSpace=wrap;html=1;fillColor=' + (isDark ? '#0C4A6E' : '#F0F9FF') +
            ';strokeColor=#0284C7;fontColor=' + (isDark ? '#E0F2FE' : '#0C4A6E') +
            ';strokeWidth=1.6;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        document: {
          w: 162, h: 78, title: L('规范文档 / 产物', 'Document'),
          style: 'shape=document;whiteSpace=wrap;html=1;boundedLbl=1;fillColor=' + (isDark ? '#431407' : '#FFF7ED') +
            ';strokeColor=#EA580C;fontColor=' + (isDark ? '#FFEDD5' : '#7C2D12') +
            ';strokeWidth=1.6;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        actor: {
          w: 44, h: 76, title: L('智能体 / 用户', 'Actor / User'),
          style: 'shape=umlActor;verticalLabelPosition=bottom;verticalAlign=top;html=1;outlineConnect=0;fillColor=' +
            (isDark ? '#1E3A8A' : '#EFF6FF') + ';strokeColor=#2563EB;fontColor=' + (isDark ? '#F4F4F5' : '#1E293B') +
            ';strokeWidth=1.8;fontSize=12;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        queue: {
          w: 186, h: 60, title: L('消息队列 / 总线', 'Queue / Bus'),
          style: 'shape=process;whiteSpace=wrap;html=1;backgroundOutline=1;rounded=1;fillColor=' +
            (isDark ? '#422006' : '#FEFCE8') + ';strokeColor=#CA8A04;fontColor=' + (isDark ? '#FEF08A' : '#713F12') +
            ';strokeWidth=1.6;fontSize=12.5;fontFamily=' + DEFAULT_NODE_FONT + ';'
        },
        callout: {
          w: 182, h: 82, title: L('关键设计批注', 'Callout Note'),
          style: 'shape=callout;whiteSpace=wrap;html=1;perimeter=calloutPerimeter;rounded=1;size=22;position=0.25;fillColor=' +
            (isDark ? '#422006' : '#FEF9C3') + ';strokeColor=#EAB308;fontColor=' + (isDark ? '#FEF9C3' : '#713F12') +
            ';strokeWidth=1.5;fontSize=12;fontFamily=' + DEFAULT_NODE_FONT + ';'
        }
      };

      var spec = presets[shapeKind] || presets.roundedCard;
      // Find the nearest unoccupied row or column. A fixed cascade hides
      // earlier labels and makes it impossible to target them in a drag.
      var shape = new mxRectangle(0, 0, spec.w, spec.h);
      var center = graph.getCenterInsertPoint(shape);
      var occupied = graph.getChildVertices(parent).map(function (cell) { return cell.geometry; })
        .filter(function (g) { return g && !g.relative; });
      var gap = 20;
      function freeOffset(axis, size, cross, breadth) {
        var slots = occupied.filter(function (g) {
          return g[cross] < center[cross] + shape[breadth] + gap && g[cross] + g[breadth] + gap > center[cross];
        }).sort(function (a, b) { return a[axis] - b[axis]; });
        var forward = center[axis], back = center[axis];
        for (var i = 0; i < slots.length; i++) {
          var next = slots[i], prev = slots[slots.length - 1 - i];
          if (next[axis] < forward + shape[size] + gap) forward = Math.max(forward, next[axis] + next[size] + gap);
          if (prev[axis] + prev[size] + gap > back) back = Math.min(back, prev[axis] - shape[size] - gap);
        }
        return forward - center[axis] <= center[axis] - back ? forward - center[axis] : back - center[axis];
      }
      var x = center.x, y = center.y;
      var dx = freeOffset('x', 'width', 'y', 'height');
      var dy = freeOffset('y', 'height', 'x', 'width');
      if (Math.abs(dx) < Math.abs(dy)) x += dx; else y += dy;

      var titleText = (typeof options.title === 'string' && options.title.trim().length > 0)
        ? options.title.trim()
        : spec.title;
      var labelHtml = (shapeKind === 'text' || shapeKind === 'container')
        ? escapeHtml(titleText)
        : ('<b>' + escapeHtml(titleText) + '</b>');

      var inserted = null;
      model.beginUpdate();
      try {
        inserted = graph.insertVertex(parent, null, labelHtml, x, y, spec.w, spec.h, spec.style);
      } finally {
        model.endUpdate();
      }

      if (inserted) {
        this.setToolMode('select');
        graph.setSelectionCell(inserted);
        graph.scrollCellToVisible(inserted, false);
      }
      return inserted ? inserted.id : null;
    },

    applyStylePreset: function (preset) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph || !preset) return false;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cells = graph.getSelectionCells() || [];
      if (cells.length === 0) return false;

      var vertices = [];
      var edges = [];
      for (var i = 0; i < cells.length; i++) {
        if (model.isVertex(cells[i])) vertices.push(cells[i]);
        else if (model.isEdge(cells[i])) edges.push(cells[i]);
      }

      model.beginUpdate();
      try {
        if (vertices.length > 0) {
          if (preset.fillColor) graph.setCellStyles(mxConstants.STYLE_FILLCOLOR, preset.fillColor, vertices);
          if (preset.strokeColor) graph.setCellStyles(mxConstants.STYLE_STROKECOLOR, preset.strokeColor, vertices);
          if (preset.fontColor) graph.setCellStyles(mxConstants.STYLE_FONTCOLOR, preset.fontColor, vertices);
        }
        if (edges.length > 0 && preset.strokeColor) {
          graph.setCellStyles(mxConstants.STYLE_STROKECOLOR, preset.strokeColor, edges);
          graph.setCellStyles(mxConstants.STYLE_FONTCOLOR, preset.strokeColor, edges);
        }
      } finally {
        model.endUpdate();
      }
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return true;
    },

    updateSelectionStyle: function (patch) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph || !patch) return false;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cells = graph.getSelectionCells() || [];
      if (cells.length === 0) return false;

      model.beginUpdate();
      try {
        if (typeof patch.strokeWidth === 'number') {
          graph.setCellStyles(mxConstants.STYLE_STROKEWIDTH, String(patch.strokeWidth), cells);
        }
        if (typeof patch.isDashed === 'boolean') {
          graph.setCellStyles(mxConstants.STYLE_DASHED, patch.isDashed ? '1' : '0', cells);
          if (patch.isDashed) {
            graph.setCellStyles('dashPattern', '6 4', cells);
          }
        }
        if (typeof patch.isRounded === 'boolean') {
          graph.setCellStyles(mxConstants.STYLE_ROUNDED, patch.isRounded ? '1' : '0', cells);
        }
        if (typeof patch.edgeRouting === 'string') {
          var edges = cells.filter(function (c) { return model.isEdge(c); });
          var targets = edges.length > 0 ? edges : cells;
          if (patch.edgeRouting === 'orthogonal') {
            graph.setCellStyles(mxConstants.STYLE_EDGESTYLE, 'orthogonalEdgeStyle', targets);
            graph.setCellStyles('curved', '0', targets);
            graph.setCellStyles(mxConstants.STYLE_ROUNDED, '1', targets);
          } else if (patch.edgeRouting === 'curved') {
            graph.setCellStyles(mxConstants.STYLE_EDGESTYLE, 'orthogonalEdgeStyle', targets);
            graph.setCellStyles('curved', '1', targets);
          } else if (patch.edgeRouting === 'straight') {
            graph.setCellStyles(mxConstants.STYLE_EDGESTYLE, null, targets);
            graph.setCellStyles('curved', '0', targets);
          }
        }
      } finally {
        model.endUpdate();
      }
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return true;
    },

    alignOrDistributeSelection: function (action) {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return false;
      var graph = this.ui.editor.graph;
      var cells = graph.getSelectionCells() || [];
      if (cells.length < 2) return false;

      switch (action) {
        case 'left': graph.alignCells(mxConstants.ALIGN_LEFT, cells); break;
        case 'center': graph.alignCells(mxConstants.ALIGN_CENTER, cells); break;
        case 'right': graph.alignCells(mxConstants.ALIGN_RIGHT, cells); break;
        case 'top': graph.alignCells(mxConstants.ALIGN_TOP, cells); break;
        case 'middle': graph.alignCells(mxConstants.ALIGN_MIDDLE, cells); break;
        case 'bottom': graph.alignCells(mxConstants.ALIGN_BOTTOM, cells); break;
        case 'distributeH':
          if (typeof graph.distributeCells === 'function') graph.distributeCells(true, cells);
          break;
        case 'distributeV':
          if (typeof graph.distributeCells === 'function') graph.distributeCells(false, cells);
          break;
        default:
          return false;
      }
      this.scheduleSnapshotSync(true);
      return true;
    },

    _deleteToLineStartInActiveInput: function () {
      var el = document.activeElement;
      if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') && typeof el.selectionStart === 'number') {
        var start = el.selectionStart;
        var end = el.selectionEnd;
        var val = String(el.value || '');
        if (start !== end) {
          el.setRangeText('', start, end, 'end');
        } else if (start > 0) {
          var prevNl = val.lastIndexOf('\n', start - 1);
          var cutFrom = prevNl === -1 ? 0 : (prevNl + 1);
          el.setRangeText('', cutFrom, start, 'end');
        }
        el.dispatchEvent(new Event('input', { bubbles: true }));
        return true;
      }
      var sel = window.getSelection ? window.getSelection() : null;
      if (sel && sel.rangeCount > 0) {
        if (sel.isCollapsed && typeof sel.modify === 'function') {
          sel.modify('extend', 'backward', 'lineboundary');
        }
        document.execCommand('delete');
        return true;
      }
      return false;
    },

    performCommand: function (cmd) {
      if (this.isComposing()) return false;
      if (cmd === 'zoomIn' || cmd === 'zoomOut' || cmd === 'resetZoom' || cmd === 'fitWindow') {
        this._cancelPostLoadTimer();
      }
      var ui = this.ui;
      if (!ui || !ui.actions) return false;
      var graph = ui.editor.graph;
      var inTextContext = graph.isEditing() || isHtmlTextInputFocused();

      switch (cmd) {
        case 'undo':
          if (inTextContext) { document.execCommand('undo'); }
          else if (ui.actions.get('undo')) { ui.actions.get('undo').funct(); }
          return true;
        case 'redo':
          if (inTextContext) { document.execCommand('redo'); }
          else if (ui.actions.get('redo')) { ui.actions.get('redo').funct(); }
          return true;
        case 'delete':
          if (!inTextContext && !graph.isSelectionEmpty()) {
            graph.removeCells();
            return true;
          }
          return false;
        case 'deleteOrDeleteLine':
          if (inTextContext) {
            return this._deleteToLineStartInActiveInput();
          }
          if (!graph.isSelectionEmpty()) {
            graph.removeCells();
            return true;
          }
          return false;
        case 'selectAll':
          if (inTextContext) {
            var active = document.activeElement;
            if (active && typeof active.select === 'function') { active.select(); }
            else { document.execCommand('selectAll'); }
          } else if (ui.actions.get('selectAll')) {
            ui.actions.get('selectAll').funct();
          }
          return true;
        case 'zoomIn':
          this._autoFitCanvas = false;
          if (ui.actions.get('zoomIn')) ui.actions.get('zoomIn').funct();
          return true;
        case 'zoomOut':
          this._autoFitCanvas = false;
          if (ui.actions.get('zoomOut')) ui.actions.get('zoomOut').funct();
          return true;
        case 'resetZoom':
          this._autoFitCanvas = false;
          if (ui.actions.get('resetView')) ui.actions.get('resetView').funct();
          return true;
        case 'fitWindow':
          return this.fitCanvas();
        case 'refitCanvas':
          return this._autoFitCanvas && this.chromeStyle === 'freeformClean' && this.fitCanvas();
        case 'find':
          if (ui.actions.get('findReplace')) ui.actions.get('findReplace').funct();
          return true;
        case 'bold':
        case 'italic':
        case 'underline':
          if (inTextContext && graph.cellEditor && typeof graph.cellEditor.isContentEditing === 'function' && graph.cellEditor.isContentEditing()) {
            document.execCommand(cmd, false, null);
          } else if (!inTextContext && ui.actions.get(cmd) && ui.actions.get(cmd).isEnabled()) {
            ui.actions.get(cmd).funct();
          }
          return true;
        case 'duplicate':
        case 'group':
        case 'ungroup':
        case 'removeFromGroup':
        case 'toBack':
        case 'toFront':
        case 'editStyle':
        case 'editLink':
        case 'layers':
        case 'pasteStyle':
          if (!inTextContext) {
            var graphAct = ui.actions.get(cmd);
            if (graphAct && graphAct.isEnabled()) {
              graphAct.funct();
              return true;
            }
          }
          return false;
        case 'exportSvg':
          this._exportSvgToNative();
          return true;
        case 'exportDrawio':
          this._exportDrawioXmlToNative();
          return true;
        case 'exportPng':
          this.exportRasterPng(2, false);
          return true;
        case 'exportPdf':
          this._exportPdfToNative();
          return true;
        case 'toggleShapesDrawer':
          this.toggleAdvancedShapesDrawer();
          return true;
        case 'selectTool':
          this.setToolMode('select');
          return true;
        case 'panTool':
          this.setToolMode('pan');
          return true;
        case 'connectTool':
          this.setToolMode('connect');
          return true;
        case 'editCellLabel':
          return this.editCellLabel(null);
        default:
          return false;
      }
    },

    // -----------------------------------------------------------------------
    // 5.8 Intercept Save, Internal Rename & 100% Offline Export (2x Retina PNG + Vector PDF)
    // -----------------------------------------------------------------------
    exportRasterPng: function (scale, transparent) {
      var self = this;
      var ui = this.ui;
      var graph = ui && ui.editor && ui.editor.graph;
      if (!ui || !graph) return false;
      if (graph.isEditing() && !this.isComposing()) {
        graph.stopEditing(false);
      }

      var pixelScale = Math.min(4, Math.max(1, Math.round(Number(scale) || 2)));
      var isTransparent = Boolean(transparent);
      var bgColor = isTransparent
        ? null
        : ((graph.background && graph.background !== mxConstants.NONE) ? graph.background : '#FFFFFF');

      var emitCanvasPng = function (canvasEl) {
        try {
          var dataUrl = canvasEl.toDataURL('image/png');
          var prefix = 'data:image/png;base64,';
          var rawBase64 = dataUrl.indexOf(prefix) === 0 ? dataUrl.substring(prefix.length) : dataUrl;
          postMessageToNative('saveExportedFile', {
            diagramId: self.diagramId,
            filename: 'diagram@' + pixelScale + 'x.png',
            format: 'png',
            mimeType: 'image/png',
            isBase64: true,
            data: rawBase64
          });
        } catch (err) {
          if (window.console) console.error('[AexusDrawioBridge] emitCanvasPng error:', err);
        }
      };

      var fallbackSvgToCanvas = function () {
        try {
          var svgEl = graph.getSvg(bgColor, 1, 16, true, null, true, true, null, null, false);
          if (!svgEl) {
            var emptyCanvas = document.createElement('canvas');
            emptyCanvas.width = 640 * pixelScale;
            emptyCanvas.height = 400 * pixelScale;
            var emptyCtx = emptyCanvas.getContext('2d');
            if (!isTransparent && emptyCtx) {
              emptyCtx.fillStyle = bgColor || '#FFFFFF';
              emptyCtx.fillRect(0, 0, emptyCanvas.width, emptyCanvas.height);
            }
            emitCanvasPng(emptyCanvas);
            return;
          }
          var baseW = Math.max(64, Math.ceil(parseFloat(svgEl.getAttribute('width') || '640') || 640));
          var baseH = Math.max(64, Math.ceil(parseFloat(svgEl.getAttribute('height') || '400') || 400));
          var svgXml = mxUtils.getXml(svgEl);
          var svgDataUri = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgXml);
          var img = new Image();
          img.onload = function () {
            var canvas = document.createElement('canvas');
            canvas.width = baseW * pixelScale;
            canvas.height = baseH * pixelScale;
            var ctx = canvas.getContext('2d');
            if (ctx) {
              if (!isTransparent && bgColor) {
                ctx.fillStyle = bgColor;
                ctx.fillRect(0, 0, canvas.width, canvas.height);
              }
              ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
            }
            emitCanvasPng(canvas);
          };
          img.onerror = function () {
            var canvas = document.createElement('canvas');
            canvas.width = baseW * pixelScale;
            canvas.height = baseH * pixelScale;
            emitCanvasPng(canvas);
          };
          img.src = svgDataUri;
        } catch (_fallbackErr) {}
      };

      var bounds = graph.getGraphBounds();
      if (!bounds || bounds.width <= 1 || bounds.height <= 1) {
        fallbackSvgToCanvas();
        return true;
      }

      if (ui.editor && typeof ui.editor.exportToCanvas === 'function') {
        try {
          ui.editor.exportToCanvas(
            function (canvas) {
              if (canvas && canvas.width > 0 && canvas.height > 0) {
                emitCanvasPng(canvas);
              } else {
                fallbackSvgToCanvas();
              }
            },
            null,
            {},
            bgColor,
            function () {
              fallbackSvgToCanvas();
            },
            false,
            true,
            pixelScale,
            isTransparent,
            false,
            null,
            graph,
            16,
            true,
            false
          );
          return true;
        } catch (_expErr) {
          fallbackSvgToCanvas();
          return true;
        }
      }

      fallbackSvgToCanvas();
      return true;
    },
    _exportDrawioXmlToNative: function () {
      var extracted = this._extractAllBindingsAndEdges();
      var xml = extracted.xmlNode ? mxUtils.getXml(extracted.xmlNode) : this.ui.getFileData(true);
      postMessageToNative('saveExportedFile', {
        diagramId: this.diagramId,
        filename: 'diagram.drawio',
        format: 'drawio',
        mimeType: 'application/xml',
        isBase64: false,
        data: xml
      });
    },

    _exportSvgToNative: function () {
      var svg = this.captureCurrentSvgPreview();
      if (!svg) return;
      postMessageToNative('saveExportedFile', {
        diagramId: this.diagramId,
        filename: 'diagram.svg',
        format: 'svg',
        mimeType: 'image/svg+xml',
        isBase64: false,
        data: svg
      });
    },

    _exportPdfToNative: function () {
      try {
        var graph = this.ui && this.ui.editor && this.ui.editor.graph;
        if (!graph) return;
        if (graph.isEditing() && !this.isComposing()) {
          graph.stopEditing(false);
        }
        var svgEl = graph.getSvg('#FFFFFF', 1, 20, true, null, true, true, null, null, false);
        if (!svgEl) return;
        var w = Math.max(240, parseFloat(svgEl.getAttribute('width') || '800') || 800);
        var h = Math.max(180, parseFloat(svgEl.getAttribute('height') || '600') || 600);
        postMessageToNative('exportVectorPdf', {
          diagramId: this.diagramId,
          filename: 'diagram.pdf',
          svgMarkup: mxUtils.getXml(svgEl),
          width: w,
          height: h
        });
      } catch (err) {
        if (window.console) console.error('[AexusDrawioBridge] exportPdf error:', err);
      }
    },

    _interceptSaveAndExport: function (ui) {
      var self = this;

      ui.saveFile = function () {
        if (ui.editor.graph.isEditing() && !self.isComposing()) {
          ui.editor.graph.stopEditing(false);
        }
        self.flushSnapshotNow();
        ui.editor.setModified(false);
        postMessageToNative('manualSaveTriggered', { diagramId: self.diagramId });
      };

      // Route Draw.io File -> Export as -> PDF and File -> Print straight to native offline vector PDF!
      ui.print = function () {
        self._exportPdfToNative();
      };
      if (ui.actions && ui.actions.get('exportPdf')) {
        ui.actions.get('exportPdf').funct = function () {
          self._exportPdfToNative();
        };
      }
      if (ui.actions && ui.actions.get('print')) {
        ui.actions.get('print').funct = function () {
          self._exportPdfToNative();
        };
      }

      var routeSaveToNative = function (data, filename, mimeType, isBase64, format) {
        var raw = data || '';
        var b64 = Boolean(isBase64);
        if (typeof raw === 'string' && raw.indexOf('data:') === 0 && raw.indexOf(';base64,') !== -1) {
          var splitIdx = raw.indexOf(';base64,');
          mimeType = raw.substring(5, splitIdx);
          raw = raw.substring(splitIdx + 8);
          b64 = true;
        }
        var ext = format || '';
        if (!ext && filename && filename.indexOf('.') !== -1) {
          ext = filename.substring(filename.lastIndexOf('.') + 1).toLowerCase();
        }
        postMessageToNative('saveExportedFile', {
          diagramId: self.diagramId,
          filename: filename || ('diagram.' + (ext || 'drawio')),
          format: ext || 'drawio',
          mimeType: mimeType || 'application/octet-stream',
          isBase64: b64,
          data: raw
        });
      };

      ui.doSaveLocalFile = function (data, filename, mimeType, isBinary, format) {
        routeSaveToNative(data, filename, mimeType, isBinary, format);
      };

      ui.saveData = function (filename, format, data, mimeType, base64Encoded) {
        routeSaveToNative(data, filename, mimeType, base64Encoded, format);
      };

      if (typeof ExportDialog !== 'undefined') {
        ExportDialog.saveLocalFile = function (_editorUi, data, filename, format) {
          routeSaveToNative(data, filename, 'application/octet-stream', false, format);
        };
      }

      // Wire Draw.io internal file rename (`LocalFile.prototype.rename` / `.geFilename` / `File -> Rename`) -> Native SQLite!
      if (typeof LocalFile !== 'undefined' && LocalFile.prototype && !LocalFile.prototype._aexusPatchedRename) {
        var origLocalRename = LocalFile.prototype.rename;
        LocalFile.prototype._aexusPatchedRename = true;
        LocalFile.prototype.rename = function (title, success, error) {
          if (typeof origLocalRename === 'function') {
            origLocalRename.apply(this, arguments);
          } else {
            this.title = title;
            if (typeof this.descriptorChanged === 'function') this.descriptorChanged();
            if (typeof success === 'function') success();
          }
          if (!self.isApplyingExternalSync && title) {
            var cleaned = String(title).trim().replace(/\.(drawio|dio|xml)$/i, '').trim();
            if (cleaned.length > 0) {
              postMessageToNative('diagramRenamed', {
                diagramId: self.diagramId,
                title: cleaned
              });
            }
          }
        };
      }
    }
  };

  window.AexusDrawioBridge = Bridge;

  // =========================================================================
  // 6. Deterministic Boot Hook on App.main (Works with offline=1!)
  // =========================================================================
  if (typeof Draw !== 'undefined' && typeof Draw.loadPlugin === 'function') {
    Draw.loadPlugin(function (editorUi) {
      Bridge.attach(editorUi);
    });
  }

  if (typeof App !== 'undefined' && typeof App.main === 'function') {
    var originalAppMain = App.main;
    App.main = function (callback, createUi) {
      return originalAppMain.call(this, function (editorUi) {
        try {
          Bridge.attach(editorUi);
          if (typeof App.initPluginCallback === 'function') {
            App.initPluginCallback();
          }
        } catch (err) {
          if (window.console) console.error('[AexusDrawioBridge] Boot hook error:', err);
        }
        if (typeof callback === 'function') {
          callback(editorUi);
        }
      }, createUi);
    };
  }
})();
