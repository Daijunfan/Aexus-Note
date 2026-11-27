/**
 * Aexus Notes × Draw.io v32.7.4 Native Bridge & Organic Node-Note Fusion Engine
 * Loaded automatically right after app.min.js and before App.main().
 */
window.ICONSEARCH_PATH = null;
window.ICON_SERVICE_PATH = null;

(function () {
  'use strict';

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

  // Extracts ONLY the primary title portion of a cell label, stripping projected Spec/LaTeX blocks
  // ([data-aexus-spec="1"] or legacy <hr.../>$$...$$) while keeping normal multi-line labels intact.
  function extractPrimaryNoteTitle(raw) {
    if (!raw) return '';
    var str = String(raw);
    if (str.indexOf('data-aexus-spec') !== -1) {
      var tmp = document.createElement('div');
      tmp.innerHTML = str;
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
      var holder = document.createElement('div');
      holder.innerHTML = raw;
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
      var dom = document.createElement('div');
      dom.innerHTML = trimmedHead;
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
  var lastCompositionEndAt = 0;

  function inIMEProtectionWindow() {
    return isIMEComposing || (performance.now() - lastCompositionEndAt < 45);
  }

  function isHtmlTextInputFocused() {
    var el = document.activeElement;
    if (!el || el === document.body) return false;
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

  window.addEventListener('compositionstart', function () {
    isIMEComposing = true;
    var ui = window.AexusDrawioBridge && window.AexusDrawioBridge.ui;
    if (ui && ui.editor && ui.editor.graph && !isHtmlTextInputFocused()) {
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
    isIMEComposing = false;
    lastCompositionEndAt = performance.now();
    if (window.AexusDrawioBridge && window.AexusDrawioBridge._pendingAfterIME) {
      window.AexusDrawioBridge._pendingAfterIME = false;
      window.AexusDrawioBridge.scheduleSnapshotSync();
    }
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

  function removeCellNoteIdSilently(cell) {
    if (!cell || !cell.value || !mxUtils.isNode(cell.value)) return;
    cell.value.removeAttribute('aexusNoteId');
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
  // 4. Crisp SVG Overlay Badge Generator (Note Pill + Checklist Progress + Heatmap)
  // =========================================================================
  function createBadgeDataUri(meta, heatmapMode) {
    var hasChecklist = meta && meta.checklistTotal > 0;
    var pct = hasChecklist ? Math.round((meta.checklistDone / meta.checklistTotal) * 100) : -1;
    var badgeText = 'Note';
    if (meta && meta.isLocked && meta.snippet === 'Locked Note') {
      badgeText = 'Locked';
    } else if (hasChecklist) {
      badgeText = meta.checklistDone + '/' + meta.checklistTotal;
    } else if (meta && meta.hasMath) {
      badgeText = '∑ Note';
    } else if (meta && meta.wordCount > 0) {
      badgeText = meta.wordCount + 'w';
    }

    var bg = '#1E293B';
    var border = '#475569';
    var dotColor = (meta && meta.folderColorHex) ? meta.folderColorHex : '#F08705';

    if (heatmapMode) {
      if (hasChecklist && pct === 100) {
        bg = '#065F46'; border = '#10B981'; dotColor = '#34D399';
      } else if (hasChecklist && pct > 0) {
        bg = '#92400E'; border = '#F59E0B'; dotColor = '#FBBF24';
      } else if (meta && meta.wordCount < 5) {
        bg = '#334155'; border = '#94A3B8'; dotColor = '#CBD5E1';
      }
    } else if (hasChecklist && pct === 100) {
      dotColor = '#10B981';
    }

    var width = Math.max(46, 22 + badgeText.length * 6.6);
    var height = 19;
    var svg =
      '<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height + '" viewBox="0 0 ' + width + ' ' + height + '">' +
      '<rect x="0.75" y="0.75" width="' + (width - 1.5) + '" height="' + (height - 1.5) + '" rx="9" fill="' + bg + '" fill-opacity="0.92" stroke="' + border + '" stroke-width="1"/>' +
      '<circle cx="9.5" cy="9.5" r="3.6" fill="' + dotColor + '"/>' +
      '<text x="16.5" y="13.2" fill="#F8FAFC" font-family="-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif" font-size="10" font-weight="600">' +
      escapeHtml(badgeText) +
      '</text></svg>';
    return {
      url: 'data:image/svg+xml;utf8,' + encodeURIComponent(svg),
      width: Math.round(width),
      height: height
    };
  }

  // =========================================================================
  // 5. Core AexusDrawioBridge Singleton
  // =========================================================================
  var Bridge = {
    ui: null,
    diagramId: null,
    autoBindNewNodes: true,
    heatmapMode: false,
    chromeStyle: 'compactClean',
    showGrid: true,
    gridSize: 10,
    noteMetadataMap: {},
    _hasMetadataSnapshot: false,
    _pendingCreatedNoteIds: {},
    isApplyingExternalSync: false,
    _snapshotTimer: null,
    _pendingAfterIME: false,
    _activeHighlights: [],
    _pinchInstalledForContainer: null,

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

      this._injectCustomStyles();
      this.setChromeStyle(this.chromeStyle);
      this._installTrackpadPinchZoom(ui);
      this._installGraphListeners(ui);
      this._installContextMenuItems(ui);
      this._interceptSaveAndExport(ui);

      postMessageToNative('ready', {
        version: '32.7.4'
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
        '  --workspace-color: #F3F2EE !important;',
        '  --inactive-color: #EBE9E3 !important;',
        '  --border-color: rgba(28, 28, 30, 0.10) !important;',
        '  --dialog-color: #FAF9F6 !important;',
        '  --card-color: #FFFFFF !important;',
        '  --field-color: #FFFFFF !important;',
        '  --soft-color: #F3F2EE !important;',
        '  --soft-hover-color: #EAE8E2 !important;',
        '  --ge-dark-panel-color: #202022 !important;',
        '  --dark-toolbar-color: #202022 !important;',
        '  --dark-header-color: #202022 !important;',
        '  --dark-color: #18181A !important;',
        '  --dark-border-color: rgba(255, 255, 255, 0.09) !important;',
        '  --dark-dialog-color: #262629 !important;',
        '  --dark-card-color: #2C2C30 !important;',
        '  --dark-field-color: #1C1C1F !important;',
        '  --dark-soft-color: #323236 !important;',
        '  --dark-soft-hover-color: #3A3A3F !important;',
        '}',
        '.geMenubarContainer {',
        '  border-bottom: 1px solid light-dark(rgba(28, 28, 30, 0.09), rgba(255, 255, 255, 0.08)) !important;',
        '}',
        '.geEditor.geClassic > .geToolbarContainer {',
        '  border-top: none !important;',
        '  border-bottom: 1px solid light-dark(rgba(28, 28, 30, 0.09), rgba(255, 255, 255, 0.08)) !important;',
        '}',
        '.mxCellEditor {',
        '  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;',
        '}',
        '.mxPopupMenu {',
        '  border-radius: 9px !important;',
        '  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.16), 0 2px 6px rgba(0, 0, 0, 0.08) !important;',
        '  padding: 4px !important;',
        '  overflow: hidden;',
        '}',
        '.geDialog, .mxWindow {',
        '  border-radius: 10px !important;',
        '  box-shadow: 0 18px 42px rgba(0, 0, 0, 0.22), 0 2px 8px rgba(0, 0, 0, 0.10) !important;',
        '  overflow: hidden;',
        '}',
        '/* Compact Clean Mode (Default): Hide duplicate 32x36 orange app icon & duplicate filename bar, slim menubar 60px -> 30px */',
        'body[data-aexus-chrome="compactClean"] .geAppIcon,',
        'body[data-aexus-chrome="compactClean"] .geFilenameContainer,',
        'body[data-aexus-chrome="compactClean"] .geButtonContainer {',
        '  display: none !important;',
        '}',
        'body[data-aexus-chrome="compactClean"].geEditor > .geMenubarContainer {',
        '  height: 30px !important;',
        '  margin-top: 0 !important;',
        '}',
        'body[data-aexus-chrome="compactClean"].geEditor > .geMenubarContainer > .geMenubar {',
        '  top: 0 !important;',
        '  height: 30px !important;',
        '  padding-left: 8px !important;',
        '}',
        '/* Minimal Floating Mode: Hide menubar completely, keep sleek single 36px shape/style toolbar */',
        'body[data-aexus-chrome="minimalFloating"] .geAppIcon,',
        'body[data-aexus-chrome="minimalFloating"] .geFilenameContainer,',
        'body[data-aexus-chrome="minimalFloating"].geEditor > .geMenubarContainer {',
        '  display: none !important;',
        '  height: 0 !important;',
        '  margin: 0 !important;',
        '}',
        'body[data-aexus-chrome="minimalFloating"].geEditor > .geToolbarContainer:not(.geVerticalToolbar) {',
        '  height: 36px !important;',
        '  padding-left: 10px !important;',
        '}'
      ].join('\n');
      document.head.appendChild(style);
    },

    setChromeStyle: function (styleName) {
      var valid = (styleName === 'minimalFloating' || styleName === 'classicFull') ? styleName : 'compactClean';
      this.chromeStyle = valid;
      if (document.body) {
        document.body.setAttribute('data-aexus-chrome', valid);
        if (valid === 'compactClean') {
          document.body.classList.add('geCompactMode');
        } else {
          document.body.classList.remove('geCompactMode');
        }
      }
      if (this.ui && typeof this.ui.refresh === 'function') {
        try {
          this.ui.refresh();
        } catch (_e) {}
      }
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
    },

    // 120Hz ProMotion Cursor-Anchored MacBook Trackpad Pinch-to-Zoom (`gesturestart`/`gesturechange`/`gestureend`)
    _installTrackpadPinchZoom: function (ui) {
      var graph = ui && ui.editor && ui.editor.graph;
      var container = graph && graph.container;
      if (!graph || !container || this._pinchInstalledForContainer === container) return;
      this._pinchInstalledForContainer = container;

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
      options = options || {};

      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }

      if (typeof options.autoBindNewNodes === 'boolean') {
        this.autoBindNewNodes = options.autoBindNewNodes;
      }
      if (typeof options.heatmapMode === 'boolean') {
        this.heatmapMode = options.heatmapMode;
      }
      if (typeof options.darkMode === 'boolean' && typeof ui.setDarkMode === 'function') {
        if (Editor.isDarkMode() !== options.darkMode) {
          ui.setDarkMode(options.darkMode);
        }
      }
      this._pendingCreatedNoteIds = {};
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

      if (typeof options.chromeStyle === 'string') {
        this.setChromeStyle(options.chromeStyle);
      }
      if (typeof options.showGrid === 'boolean' || typeof options.gridSize === 'number') {
        this.setGridPreferences(options.showGrid, options.gridSize);
      } else {
        this.setGridPreferences(this.showGrid, this.gridSize);
      }

      this._installTrackpadPinchZoom(ui);
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this._emitPagesChanged();

      if (options.spotlightCellId || options.spotlightNoteId) {
        var self = this;
        setTimeout(function () {
          self.spotlightTarget(options.targetPageId, options.spotlightCellId, options.spotlightNoteId);
        }, 80);
      }

      return true;
    },

    setDiagramPreferences: function (prefs) {
      if (!prefs) return;
      if (typeof prefs.autoBindNewNodes === 'boolean') {
        this.autoBindNewNodes = prefs.autoBindNewNodes;
      }
      if (typeof prefs.heatmapMode === 'boolean') {
        this.heatmapMode = prefs.heatmapMode;
        this.refreshAllCellOverlays();
      }
      if (typeof prefs.darkMode === 'boolean' && this.ui && typeof this.ui.setDarkMode === 'function') {
        if (Editor.isDarkMode() !== prefs.darkMode) {
          this.ui.setDarkMode(prefs.darkMode);
        }
      }
      if (typeof prefs.chromeStyle === 'string') {
        this.setChromeStyle(prefs.chromeStyle);
      }
      if (typeof prefs.showGrid === 'boolean' || typeof prefs.gridSize === 'number') {
        this.setGridPreferences(prefs.showGrid, prefs.gridSize);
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

    _installGraphListeners: function (ui) {
      var self = this;
      var graph = ui.editor.graph;
      var model = graph.getModel();

      model.addListener(mxEvent.CHANGE, function (_sender, evt) {
        if (self.isApplyingExternalSync) return;
        var edit = evt.getProperty('edit');
        var changes = (edit && edit.changes) ? edit.changes : [];
        if (!changes.length) return;

        var hasStructural = false;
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
            ch instanceof mxTerminalChange ||
            ch instanceof mxGeometryChange ||
            ch instanceof mxStyleChange ||
            ch instanceof mxRootChange ||
            ch instanceof mxCollapseChange ||
            ch instanceof mxVisibleChange ||
            ch instanceof mxCellAttributeChange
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
          self.refreshAllCellOverlays();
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
        self.refreshAllCellOverlays();
        self._emitSelectionState();
        self._emitPagesChanged();
      });

      graph.getSelectionModel().addListener(mxEvent.CHANGE, function () {
        if (self.isApplyingExternalSync) return;
        self._emitSelectionState();
      });

      graph.addListener(mxEvent.CLICK, function (_sender, evt) {
        var mouseEvt = evt.getProperty('event');
        var cell = evt.getProperty('cell');
        if (mouseEvt && mouseEvt.altKey && cell) {
          var nid = getCellNoteId(cell) || (cell.parent ? getCellNoteId(cell.parent) : null);
          if (nid && self._hasLiveBoundNote(nid)) {
            postMessageToNative('openNoteInSplitStudio', {
              diagramId: self.diagramId,
              noteId: nid,
              cellId: cell.id
            });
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

    _emitSelectionState: function () {
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return;
      var graph = this.ui.editor.graph;
      var cells = graph.getSelectionCells() || [];
      var pageMeta = this._currentPageMeta();
      var pagesList = this._serializePagesList();
      if (cells.length === 0) {
        postMessageToNative('selectionChanged', {
          diagramId: this.diagramId,
          selectionCount: 0,
          cellId: null,
          noteId: null,
          plainTitle: '',
          pageId: pageMeta.pageId,
          pageName: pageMeta.pageName,
          pages: pagesList,
          isVertex: false
        });
        return;
      }
      var primary = cells[0];
      var nid = getCellNoteId(primary);
      postMessageToNative('selectionChanged', {
        diagramId: this.diagramId,
        selectionCount: cells.length,
        cellId: primary.id,
        noteId: nid,
        plainTitle: getCellEffectivePlainTitle(graph, primary),
        pageId: pageMeta.pageId,
        pageName: pageMeta.pageName,
        pages: pagesList,
        isVertex: graph.getModel().isVertex(primary)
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
      var trimmed = (typeof name === 'string') ? name.trim() : '';
      var pageObj = null;
      if (trimmed.length > 0 && typeof ui.createPage === 'function' && typeof ui.createPageId === 'function') {
        pageObj = ui.insertPage(ui.createPage(trimmed, ui.createPageId()));
      } else {
        pageObj = ui.insertPage();
        if (pageObj && trimmed.length > 0 && typeof pageObj.setName === 'function') {
          pageObj.setName(trimmed);
        }
      }
      if (pageObj && ui.currentPage !== pageObj && typeof ui.selectPage === 'function') {
        ui.selectPage(pageObj);
      }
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
      var baseName = ui.currentPage.getName() || 'Page';
      var copyPage = ui.duplicatePage(ui.currentPage, baseName + ' Copy');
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
    // 5.3 Rich Right-Click Context Menu Fusion Items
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
        var noteId = getCellNoteId(target);
        var hasLiveBoundNote = self._hasLiveBoundNote(noteId);
        if (hasLiveBoundNote) {
          menu.addItem('在右侧分屏打开关联笔记 (Split Studio)', null, function () {
            postMessageToNative('openNoteInSplitStudio', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          menu.addItem('全屏跳转至关联笔记 (Open in Editor)', null, function () {
            postMessageToNative('jumpToFullNoteEditor', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          menu.addItem('投射笔记摘要与 LaTeX 公式至节点卡片', null, function () {
            postMessageToNative('requestProjectNoteSpec', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          menu.addItem('将笔记大纲展开为下游子节点', null, function () {
            postMessageToNative('expandNoteOutlineDownstream', {
              diagramId: self.diagramId,
              noteId: noteId,
              cellId: target.id
            });
          });
          menu.addItem('解除此节点的笔记绑定 (保留笔记)', null, function () {
            self.unbindCell(target.id);
          });
        } else {
          menu.addItem('为此节点创建并绑定新笔记', null, function () {
            self.createAndBindNoteForCell(target.id);
          });
          menu.addItem('绑定到已有笔记…', null, function () {
            postMessageToNative('requestPickExistingNoteForCell', {
              diagramId: self.diagramId,
              cellId: target.id,
              plainTitle: getCellEffectivePlainTitle(graph, target)
            });
          });
          if (noteId) {
            menu.addItem('清除失效笔记绑定', null, function () {
              self.unbindCell(target.id);
            });
          }
        }
      };
    },

    // -----------------------------------------------------------------------
    // 5.4 Live SVG Badges on All Bound Vertices (mxCellOverlay)
    // -----------------------------------------------------------------------
    syncNoteMetadataOverlays: function (metadataArray, heatmapMode) {
      if (typeof heatmapMode === 'boolean') {
        this.heatmapMode = heatmapMode;
      }
      var nextMap = {};
      var redactedIds = [];
      if (Array.isArray(metadataArray)) {
        this._hasMetadataSnapshot = true;
        for (var i = 0; i < metadataArray.length; i++) {
          var item = metadataArray[i];
          if (item && item.noteId) {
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
      if (!this.ui || !this.ui.editor || !this.ui.editor.graph) return;
      var self = this;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var cells = model.cells || {};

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
        var nid = getCellNoteId(cell);
        if (!nid) continue;

        var meta = this.noteMetadataMap[nid] || null;
        // Render overlay ONLY when a live non-deleted note exists in `noteMetadataMap`.
        // Never mutate `cell.value` here so freshly created/cloned/expanded nodes preserve their `aexusNoteId`
        // while awaiting the async `nodesCreated` -> `syncNoteMetadataOverlays` IPC round-trip!
        if (!meta || meta.isDeleted) continue;

        var badge = createBadgeDataUri(meta, this.heatmapMode);
        var tooltipParts = [];
        if (meta) {
          tooltipParts.push(meta.title || 'Untitled Note');
          if (meta.folderName) tooltipParts.push('📁 ' + meta.folderName);
          if (meta.checklistTotal > 0) tooltipParts.push('✓ ' + meta.checklistDone + '/' + meta.checklistTotal);
          if (meta.tags && meta.tags.length > 0) tooltipParts.push('#' + meta.tags.join(' #'));
          if (meta.snippet) tooltipParts.push(meta.snippet.slice(0, 80));
        } else {
          tooltipParts.push('Click to edit linked Note in Split Studio');
        }

        var overlay = new mxCellOverlay(
          new mxImage(badge.url, badge.width, badge.height),
          tooltipParts.join(' · '),
          mxConstants.ALIGN_RIGHT,
          mxConstants.ALIGN_TOP,
          new mxPoint(-Math.round(badge.width / 2) + 4, 8),
          'pointer'
        );
        overlay._isAexusNoteOverlay = true;
        (function (boundCellId, boundNoteId) {
          overlay.addListener(mxEvent.CLICK, function (_sender, evt) {
            var me = evt.getProperty('event');
            if (me) mxEvent.consume(me);
            graph.setSelectionCell(model.getCell(boundCellId));
            postMessageToNative('openNoteInSplitStudio', {
              diagramId: self.diagramId,
              noteId: boundNoteId,
              cellId: boundCellId
            });
          });
        })(cell.id, nid);

        graph.addCellOverlay(cell, overlay);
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

    _isCountableXmlVertexElement: function (mxCellEl, hasBoundNote) {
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
      if (isTextCaptionCellStyle(style)) return false;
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
          var allElements = rootEl.getElementsByTagName('*');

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
                if (this._isCountableXmlVertexElement(innerCell, hasNid)) {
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
                if (this._isCountableXmlVertexElement(el, false)) {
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

    captureCurrentSvgPreview: function () {
      try {
        var graph = this.ui && this.ui.editor && this.ui.editor.graph;
        if (!graph) return null;
        var bounds = graph.getGraphBounds();
        if (!bounds || bounds.width <= 1 || bounds.height <= 1) return null;
        var svgEl = graph.getSvg(null, 1, 12, true, null, true, false, null, null, false);
        return svgEl ? mxUtils.getXml(svgEl) : null;
      } catch (_err) {
        return null;
      }
    },

    scheduleSnapshotSync: function (immediate) {
      var self = this;
      if (!immediate && this.isComposing()) {
        this._pendingAfterIME = true;
        return;
      }
      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }
      var delay = immediate ? 0 : 300;
      this._snapshotTimer = setTimeout(function () {
        self._snapshotTimer = null;
        self.flushSnapshotNow();
      }, delay);
    },

    flushSnapshotNow: function (silentPost, keepActiveEditor) {
      if (this._snapshotTimer) {
        clearTimeout(this._snapshotTimer);
        this._snapshotTimer = null;
      }
      if (!this.ui || !this.diagramId) return null;
      var graph = this.ui.editor && this.ui.editor.graph;
      if (graph && graph.isEditing() && !this.isComposing() && !keepActiveEditor) {
        graph.stopEditing(false);
      }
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

    redactLockedNotesAcrossAllPages: function (noteIds) {
      if (!this.ui || !Array.isArray(noteIds) || noteIds.length === 0) return 0;
      var targetSet = Object.create(null);
      for (var i = 0; i < noteIds.length; i++) {
        if (noteIds[i]) targetSet[String(noteIds[i]).toUpperCase()] = true;
      }
      var graph = this.ui.editor.graph;
      var model = graph.getModel();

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

      this._ensureAllPageRootsMaterialized();
      var redactedCount = 0;

      var hasProjectedSecretMarkup = function (raw) {
        return !!raw && (raw.indexOf('data-aexus-spec') !== -1 || /<hr\b[^>]*>\s*\$\$/i.test(raw));
      };

      var scrubCellSpecIfLocked = function (cell, isCurrentPage) {
        var nid = getCellNoteId(cell);
        if (!nid || !targetSet[nid]) return false;
        var raw = getCellRawLabel(graph, cell);
        if (!hasProjectedSecretMarkup(raw)) {
          return false;
        }
        var primary = extractPrimaryNoteTitle(raw) || 'Locked Note';
        stampCellNoteIdSilently(cell, nid, '<b>' + escapeHtml(primary) + '</b>');
        if (isCurrentPage) {
          graph.view.invalidate(cell, false, false);
        }
        return true;
      };

      // Scrub projected spec/LaTeX markup across ALL undo/redo history entries:
      // 1) `mxValueChange` (`value` / `previous`), even if the cell was subsequently unbound;
      // 2) `mxChildChange` (`uch.child` subtree for deleted vertices/groups/containers);
      // 3) `ChangePage` (`uch.relatedPage.root` / `uch.page.root` for deleted/moved pages);
      // 4) `mxRootChange` (`uch.root` / `uch.previous` root cell subtrees).
      var extractElementNoteId = function (val) {
        if (val && typeof val === 'object' && val.nodeType === 1 && typeof val.getAttribute === 'function') {
          var attr = val.getAttribute('aexusNoteId');
          if (attr && String(attr).trim().length > 0) {
            return String(attr).trim().toUpperCase();
          }
        }
        return null;
      };
      var scrubUndoValue = function (val, forceTarget) {
        if (!val) return val;
        if (typeof val === 'string') {
          if (!forceTarget || !hasProjectedSecretMarkup(val)) return val;
          redactedCount++;
          var pTitle = extractPrimaryNoteTitle(val) || 'Locked Note';
          return '<b>' + escapeHtml(pTitle) + '</b>';
        }
        if (typeof val === 'object' && val.nodeType === 1 && typeof val.getAttribute === 'function') {
          var vNid = extractElementNoteId(val);
          var isTargetNode = Boolean((vNid && targetSet[vNid]) || (!vNid && forceTarget));
          if (!isTargetNode) return val;
          var vLbl = val.getAttribute('label') || '';
          if (!hasProjectedSecretMarkup(vLbl)) return val;
          redactedCount++;
          var cTitle = extractPrimaryNoteTitle(vLbl) || 'Locked Note';
          var safeHtml = '<b>' + escapeHtml(cTitle) + '</b>';
          var cloned = val.cloneNode(true);
          cloned.setAttribute('label', safeHtml);
          return cloned;
        }
        return val;
      };
      var isLikelyMxCellObject = function (obj) {
        return Boolean(obj && typeof obj === 'object' && !obj.nodeType && ('value' in obj || 'children' in obj || typeof obj.getChildCount === 'function'));
      };
      var scrubDiagramPageObject = function (pgObj) {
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
          if (scrubCellSpecIfLocked(pSub[ps], false)) {
            pChanged = true;
            redactedCount++;
          }
        }
        if (pChanged) {
          self._reencodeInactivePageNode(pgObj);
        }
      };

      var self = this;

      // 1) Scrub active page `model.cells` FIRST
      var cells = model.cells || {};
      var currentChanged = false;
      for (var cid in cells) {
        if (!Object.prototype.hasOwnProperty.call(cells, cid)) continue;
        if (scrubCellSpecIfLocked(cells[cid], true)) {
          currentChanged = true;
          redactedCount++;
        }
      }
      if (currentChanged) {
        this._markPageDirty(this.ui.currentPage);
        graph.view.validate();
      }

      // 2) Scrub ALL inactive `this.ui.pages` BEFORE `undoManager.history` (whose `candidateRoots` share live `mxCell` refs!)
      if (Array.isArray(this.ui.pages)) {
        for (var p = 0; p < this.ui.pages.length; p++) {
          var pg = this.ui.pages[p];
          if (!pg || pg === this.ui.currentPage || !pg.root) continue;
          var pgChanged = false;
          var sub = [];
          this._collectSubtreeFromCell(pg.root, sub);
          for (var s = 0; s < sub.length; s++) {
            if (scrubCellSpecIfLocked(sub[s], false)) {
              pgChanged = true;
              redactedCount++;
            }
          }
          if (pgChanged) {
            this._reencodeInactivePageNode(pg);
          }
        }
      }

      // 3) Scrub ALL `undoManager.history` entries
      if (this.ui.editor.undoManager && Array.isArray(this.ui.editor.undoManager.history)) {
        var hist = this.ui.editor.undoManager.history;
        for (var hi = 0; hi < hist.length; hi++) {
          var uEdit = hist[hi];
          var uChanges = (uEdit && uEdit.changes) ? uEdit.changes : [];
          for (var uiIdx = 0; uiIdx < uChanges.length; uiIdx++) {
            var uch = uChanges[uiIdx];
            if (!uch) continue;

            var cellNid = uch.cell ? getCellNoteId(uch.cell) : null;
            var valNid = ('value' in uch) ? extractElementNoteId(uch.value) : null;
            var prevNid = ('previous' in uch) ? extractElementNoteId(uch.previous) : null;
            var repUndoNid = (uch.repairIntent && uch.repairIntent.values) ? extractElementNoteId(uch.repairIntent.values.undo) : null;
            var repRedoNid = (uch.repairIntent && uch.repairIntent.values) ? extractElementNoteId(uch.repairIntent.values.redo) : null;
            var matchesValueTarget = Boolean(
              (cellNid && targetSet[cellNid]) ||
              (valNid && targetSet[valNid]) ||
              (prevNid && targetSet[prevNid]) ||
              (repUndoNid && targetSet[repUndoNid]) ||
              (repRedoNid && targetSet[repRedoNid])
            );
            if (matchesValueTarget) {
              if ('value' in uch) uch.value = scrubUndoValue(uch.value, true);
              if ('previous' in uch && !isLikelyMxCellObject(uch.previous)) {
                uch.previous = scrubUndoValue(uch.previous, true);
              }
              if (uch.repairIntent && uch.repairIntent.values) {
                if ('undo' in uch.repairIntent.values && !isLikelyMxCellObject(uch.repairIntent.values.undo)) {
                  uch.repairIntent.values.undo = scrubUndoValue(uch.repairIntent.values.undo, true);
                }
                if ('redo' in uch.repairIntent.values && !isLikelyMxCellObject(uch.repairIntent.values.redo)) {
                  uch.repairIntent.values.redo = scrubUndoValue(uch.repairIntent.values.redo, true);
                }
              }
            }

            if (uch.relatedPage) scrubDiagramPageObject(uch.relatedPage);
            if (uch.page) scrubDiagramPageObject(uch.page);
            if (uch.previousPage) scrubDiagramPageObject(uch.previousPage);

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
                if (scrubCellSpecIfLocked(detachedSub[ds], false)) {
                  redactedCount++;
                }
              }
            }
          }
        }
      }

      // 4) Whenever any redaction occurred, unconditionally invalidate & re-encode `pg.node` on all inactive pages
      // so `ui.getXmlFileData` NEVER serializes stale pre-redaction `pg.node` XML!
      if (redactedCount > 0) {
        if (Array.isArray(this.ui.pages)) {
          for (var rp = 0; rp < this.ui.pages.length; rp++) {
            var inactivePg = this.ui.pages[rp];
            if (inactivePg && inactivePg !== this.ui.currentPage) {
              this._reencodeInactivePageNode(inactivePg);
            }
          }
        }
        this.refreshAllCellOverlays();
        this.scheduleSnapshotSync(true);
      }
      return redactedCount;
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
      this._ensureAllPageRootsMaterialized();
      var self = this;
      var graph = this.ui.editor.graph;
      var model = graph.getModel();
      var removed = 0;

      if (graph.isEditing && graph.isEditing() && graph.cellEditor && typeof graph.cellEditor.getEditingCell === 'function') {
        var editingCell = graph.cellEditor.getEditingCell();
        var editingNid = editingCell ? getCellNoteId(editingCell) : null;
        if (editingNid && targetSet[editingNid]) {
          graph.stopEditing(true);
        }
      }

      var extractElementNoteId = function (val) {
        if (val && typeof val === 'object' && val.nodeType === 1 && typeof val.getAttribute === 'function') {
          var attr = val.getAttribute('aexusNoteId');
          if (attr && String(attr).trim().length > 0) {
            return String(attr).trim().toUpperCase();
          }
        }
        return null;
      };
      var stripNoteIdFromUndoValue = function (val) {
        var vNid = extractElementNoteId(val);
        if (!vNid || !targetSet[vNid]) return val;
        var cloned = val.cloneNode(true);
        cloned.removeAttribute('aexusNoteId');
        removed++;
        return cloned;
      };
      var isLikelyMxCellObject = function (obj) {
        return Boolean(obj && typeof obj === 'object' && !obj.nodeType && ('value' in obj || 'children' in obj || typeof obj.getChildCount === 'function'));
      };
      var stripDiagramPageObject = function (pgObj) {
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
          var psNid = getCellNoteId(pSub[ps]);
          if (psNid && targetSet[psNid]) {
            removeCellNoteIdSilently(pSub[ps]);
            pChanged = true;
            removed++;
          }
        }
        if (pChanged) {
          self._reencodeInactivePageNode(pgObj);
        }
      };

      // 1) Strip active page `model.cells` FIRST
      var cells = model.cells || {};
      var currentChanged = false;
      for (var cid in cells) {
        if (!Object.prototype.hasOwnProperty.call(cells, cid)) continue;
        var nid = getCellNoteId(cells[cid]);
        if (nid && targetSet[nid]) {
          removeCellNoteIdSilently(cells[cid]);
          removed++;
          currentChanged = true;
        }
      }

      // 2) Strip ALL inactive `this.ui.pages` BEFORE `undoManager.history`
      if (Array.isArray(this.ui.pages)) {
        for (var p = 0; p < this.ui.pages.length; p++) {
          var pg = this.ui.pages[p];
          if (!pg || pg === this.ui.currentPage || !pg.root) continue;
          var pageRemoved = false;
          var sub = [];
          this._collectSubtreeFromCell(pg.root, sub);
          for (var s = 0; s < sub.length; s++) {
            var snid = getCellNoteId(sub[s]);
            if (snid && targetSet[snid]) {
              removeCellNoteIdSilently(sub[s]);
              removed++;
              pageRemoved = true;
            }
          }
          if (pageRemoved) {
            this._reencodeInactivePageNode(pg);
          }
        }
      }

      // 3) Strip ALL `undoManager.history` entries
      if (this.ui.editor.undoManager && Array.isArray(this.ui.editor.undoManager.history)) {
        var hist = this.ui.editor.undoManager.history;
        for (var hi = 0; hi < hist.length; hi++) {
          var uEdit = hist[hi];
          var uChanges = (uEdit && uEdit.changes) ? uEdit.changes : [];
          for (var uiIdx = 0; uiIdx < uChanges.length; uiIdx++) {
            var uch = uChanges[uiIdx];
            if (!uch) continue;
            if ('value' in uch && !isLikelyMxCellObject(uch.value)) {
              uch.value = stripNoteIdFromUndoValue(uch.value);
            }
            if ('previous' in uch && !isLikelyMxCellObject(uch.previous)) {
              uch.previous = stripNoteIdFromUndoValue(uch.previous);
            }
            if (uch.repairIntent && uch.repairIntent.values) {
              if ('undo' in uch.repairIntent.values && !isLikelyMxCellObject(uch.repairIntent.values.undo)) {
                uch.repairIntent.values.undo = stripNoteIdFromUndoValue(uch.repairIntent.values.undo);
              }
              if ('redo' in uch.repairIntent.values && !isLikelyMxCellObject(uch.repairIntent.values.redo)) {
                uch.repairIntent.values.redo = stripNoteIdFromUndoValue(uch.repairIntent.values.redo);
              }
            }
            if (uch.relatedPage) stripDiagramPageObject(uch.relatedPage);
            if (uch.page) stripDiagramPageObject(uch.page);
            if (uch.previousPage) stripDiagramPageObject(uch.previousPage);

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
                var dsNid = getCellNoteId(detachedSub[ds]);
                if (dsNid && targetSet[dsNid]) {
                  removeCellNoteIdSilently(detachedSub[ds]);
                  removed++;
                }
              }
            }
          }
        }
      }

      if (currentChanged || removed > 0) {
        if (currentChanged) {
          this._markPageDirty(this.ui.currentPage);
        }
        if (Array.isArray(this.ui.pages)) {
          for (var up = 0; up < this.ui.pages.length; up++) {
            var inactivePage = this.ui.pages[up];
            if (inactivePage && inactivePage !== this.ui.currentPage) {
              this._reencodeInactivePageNode(inactivePage);
            }
          }
        }
        this.refreshAllCellOverlays();
        this._emitSelectionState();
        this.scheduleSnapshotSync(true);
      }
      return removed;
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

    createAndBindNoteForCell: function (cellId) {
      if (!this.ui) return null;
      var graph = this.ui.editor.graph;
      var cell = cellId ? graph.getModel().getCell(cellId) : graph.getSelectionCell();
      if (!cell || !graph.getModel().isVertex(cell)) return null;

      var existing = getCellNoteId(cell);
      if (existing && this._hasLiveBoundNote(existing)) return existing;

      var freshId = generateUUIDv4();
      var rawLabel = getCellRawLabel(graph, cell);
      var cleanTitle = getCellEffectivePlainTitle(graph, cell);
      var pageMeta = this._currentPageMeta();

      stampCellNoteIdSilently(cell, freshId);
      this._markPendingBoundNoteId(freshId);
      this._markPageDirty(this.ui.currentPage);
      this.refreshAllCellOverlays();
      this._emitSelectionState();

      postMessageToNative('nodesCreated', {
        diagramId: this.diagramId,
        nodes: [{
          diagramId: this.diagramId,
          pageId: pageMeta.pageId,
          pageName: pageMeta.pageName,
          cellId: cell.id,
          label: rawLabel,
          plainTitle: cleanTitle,
          noteId: freshId,
          clonedFromNoteId: null
        }]
      });
      this.scheduleSnapshotSync();
      return freshId;
    },

    bindCellToExistingNote: function (cellId, noteId, noteTitle) {
      if (!this.ui || !noteId) return false;
      var graph = this.ui.editor.graph;
      var cell = cellId ? graph.getModel().getCell(cellId) : graph.getSelectionCell();
      if (!cell || !graph.getModel().isVertex(cell)) return false;

      var normId = String(noteId).toUpperCase();
      var currentRaw = getCellRawLabel(graph, cell);
      var nextLabel = currentRaw;
      if (!getCellEffectivePlainTitle(graph, cell) && noteTitle) {
        nextLabel = '<b>' + escapeHtml(noteTitle) + '</b>';
      }
      stampCellNoteIdSilently(cell, normId, nextLabel);
      this._markPendingBoundNoteId(normId);
      this._markPageDirty(this.ui.currentPage);
      graph.view.invalidate(cell, false, false);
      graph.view.validate();
      this.refreshAllCellOverlays();
      this._emitSelectionState();
      this.scheduleSnapshotSync(true);
      return true;
    },

    unbindCell: function (cellId) {
      if (!this.ui) return false;
      var graph = this.ui.editor.graph;
      var cell = cellId ? graph.getModel().getCell(cellId) : graph.getSelectionCell();
      if (!cell) return false;
      var prevNid = getCellNoteId(cell);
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
          var nid = String(n.noteId).toUpperCase();
          var col = i % cols;
          var row = Math.floor(i / cols);
          var x = baseX + col * 260;
          var y = baseY + row * 124;
          var sw = palette[i % palette.length];

          var doc = mxUtils.createXmlDocument();
          var uo = doc.createElement('UserObject');
          var titleHtml = '<b>' + escapeHtml(n.title || 'Untitled Note') + '</b>';
          if (n.subtitle) {
            titleHtml += '<div data-aexus-spec="1" style="margin-top:3px;font-size:11px;color:#64748B;">' + escapeHtml(n.subtitle) + '</div>';
          }
          uo.setAttribute('label', titleHtml);
          uo.setAttribute('aexusNoteId', nid);
          this._markPendingBoundNoteId(nid);

          var style = 'rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=' + sw.fill +
            ';strokeColor=' + sw.stroke + ';fontColor=' + sw.text +
            ';strokeWidth=2;fontSize=13;fontFamily=PingFang SC;spacing=8;';
          var v = graph.insertVertex(parent, null, uo, x, y, 216, 82, style);
          createdCells.push(v);
          cellByNoteId[nid] = v;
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
          '<div data-aexus-spec="1" style="margin-top:3px;font-size:11px;color:#475569;">' +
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
          var style = 'rounded=1;arcSize=12;whiteSpace=wrap;html=1;fillColor=#F5F3FF;strokeColor=#7C3AED;fontColor=#3B0764;strokeWidth=1.8;fontSize=12.5;fontFamily=PingFang SC;spacing=6;';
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
    // 5.7 Cross-Page Spotlight Jump & 120Hz Topological Walkthrough Engine
    // -----------------------------------------------------------------------
    spotlightTarget: function (pageId, cellId, noteId) {
      var ui = this.ui;
      if (!ui || !ui.editor || !ui.editor.graph) return false;
      this._ensureAllPageRootsMaterialized();

      if (pageId && Array.isArray(ui.pages)) {
        for (var i = 0; i < ui.pages.length; i++) {
          if (ui.pages[i].getId() === pageId && ui.pages[i] !== ui.currentPage) {
            ui.selectPage(ui.pages[i]);
            break;
          }
        }
      }

      var graph = ui.editor.graph;
      var model = graph.getModel();
      var normNid = noteId ? String(noteId).toUpperCase() : null;
      var target = cellId ? model.getCell(cellId) : null;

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
      if (!target && Array.isArray(ui.pages) && ui.pages.length > 1) {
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

      var self = this;
      setTimeout(function () {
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
          if (ui.actions.get('zoomIn')) ui.actions.get('zoomIn').funct();
          return true;
        case 'zoomOut':
          if (ui.actions.get('zoomOut')) ui.actions.get('zoomOut').funct();
          return true;
        case 'resetZoom':
          if (ui.actions.get('resetView')) ui.actions.get('resetView').funct();
          return true;
        case 'fitWindow':
          if (ui.actions.get('fitWindow')) ui.actions.get('fitWindow').funct();
          return true;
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
          var svgEl = graph.getSvg(bgColor, 1, 16, true, null, true, false, null, null, false);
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
        var svgEl = graph.getSvg('#FFFFFF', 1, 20, true, null, true, false, null, null, false);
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
