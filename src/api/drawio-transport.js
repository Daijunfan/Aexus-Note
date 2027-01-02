/* Shared by the production custom protocol and the Manager's local browser route. */
(function () {
  'use strict';

  function parseValidParentOrigin(raw) {
    if (!raw || raw === 'null' || raw === '*') return null;
    try {
      var parsed = new URL(raw);
      if (!/^(?:https?|tauri|app|aexus|capacitor):$/i.test(parsed.protocol)) return null;
      return parsed.origin && parsed.origin !== 'null' ? parsed.origin : null;
    } catch (_) {
      return null;
    }
  }
  var expectedOrigin = parseValidParentOrigin(new URLSearchParams(window.location.search).get('parentOrigin'));
  var parentOrigin = expectedOrigin;
  var generation = 0;
  var touched = true;
  function markTouched() {
    if (touched) return;
    touched = true;
    var bridge = window.AexusDrawioBridge;
    emit({ type: 'canvasTouched', payload: { diagramId: bridge && bridge.diagramId || null } });
  }
  var methods = new Set([
    'loadDiagram', 'setLanguage', 'setDiagramPreferences', 'setChromeStyle',
    'setGridPreferences', 'syncNoteMetadataOverlays', 'refreshAllCellOverlays',
    'editCellLabel', 'selectPageById', 'insertNewPage', 'duplicateCurrentPage',
    'renamePageById', 'removePageById', 'flushSnapshotNow', 'restoreSnapshotDirty',
    'updateNoteTitleFromNative', 'redactLockedNotesAcrossAllPages',
    'unbindNotesFromAllPages', 'autoBindAllUnboundPrimaryVertices',
    'bindCellToExistingNote', 'unbindCell',
    'insertNotesOnCanvas', 'projectNoteSpecOntoCell', 'expandDownstreamChildren',
    'focusAndSelectCell', 'spotlightTarget', 'getTopologicalWalkthroughSteps',
    'runAutoLayout', 'setToolMode', 'setAdvancedShapesDrawerVisible',
    'toggleAdvancedShapesDrawer', 'fitCanvas', 'setZoomScale',
    'insertQuickShape', 'applyStylePreset', 'updateSelectionStyle',
    'alignOrDistributeSelection', 'performCommand', 'exportRasterPng',
    '_exportDrawioXmlToNative', '_exportSvgToNative', '_exportPdfToNative',
    'isComposing'
  ]);

  function send(message) {
    if (!parentOrigin) return;
    window.parent.postMessage(message, parentOrigin);
  }

  function emit(message) {
    if (!message || typeof message.type !== 'string') return;
    send({
      channel: 'aexus-drawio',
      type: message.type,
      payload: message.payload || {},
      ts: message.ts || Date.now()
    });
  }

  window.__AEXUS_CROSS_NATIVE__ = Object.freeze({ postMessage: emit });

  // The protocol substitutes the native PostConfig lookup too, for sealed WK objects.
  try {
    window.webkit = window.webkit || {};
    window.webkit.messageHandlers = window.webkit.messageHandlers || {};
    window.webkit.messageHandlers.aexusDrawio = window.__AEXUS_CROSS_NATIVE__;
  } catch (_) {
    // __AEXUS_CROSS_NATIVE__ remains available to the adapted PostConfig.
  }

  // Match DrawioStudioStore.handleCanvasDropToken; prefixes are case-sensitive.
  var identifierPattern = /^(?:(?:aexus-note|note|aexus-folder|folder):)?[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

  function isTextInput(element) {
    if (!element || element.nodeType !== 1 || element.classList.contains('mxTypingShim')) return false;
    var tag = String(element.tagName || '').toUpperCase();
    if (tag === 'TEXTAREA' || tag === 'SELECT') return true;
    if (tag === 'INPUT') {
      return !/^(?:button|checkbox|radio|submit|reset|file|color|range)$/.test(String(element.type || 'text').toLowerCase());
    }
    return Boolean(element.isContentEditable);
  }

  function allowedDropEffect(transfer) {
    switch (transfer.effectAllowed) {
      case 'all': case 'uninitialized': case 'copy': case 'copyLink': case 'copyMove': return 'copy';
      case 'link': case 'linkMove': return 'link';
      case 'move': return 'move';
      default: return null;
    }
  }

  function identifierDropContext(event) {
    var bridge = window.AexusDrawioBridge;
    var graph = bridge && bridge.ui && bridge.ui.editor && bridge.ui.editor.graph;
    var target = event.target && (event.target.nodeType === 1 ? event.target : event.target.parentElement);
    if (window.parent === window || !graph || typeof bridge.diagramId !== 'string' || !bridge.diagramId ||
        !target || !graph.container || !graph.container.contains(target) ||
        bridge.isApplyingExternalSync || bridge.isComposing() ||
        (typeof graph.isEnabled === 'function' && !graph.isEnabled()) ||
        (typeof graph.isEditing === 'function' && graph.isEditing()) ||
        isTextInput(target) || isTextInput(document.activeElement) ||
        target.closest('[inert], [disabled], [aria-disabled="true"]') ||
        (document.body && document.body.inert) || document.documentElement.inert) return null;
    var transfer = event.dataTransfer;
    if (!transfer) return null;
    var types = Array.prototype.map.call(transfer.types || [], function (type) { return String(type).toLowerCase(); });
    if (types.indexOf('text/plain') === -1 || types.indexOf('files') !== -1 ||
        (transfer.files && transfer.files.length > 0)) return null;
    for (var index = 0; transfer.items && index < transfer.items.length; index += 1) {
      if (transfer.items[index].kind === 'file') return null;
    }
    var effect = allowedDropEffect(transfer);
    if (!effect) return null;
    var raw = '';
    try { raw = transfer.getData('text/plain'); } catch (_) { /* Protected drag data is unavailable until drop. */ }
    var token = raw.trim();
    return { bridge: bridge, transfer: transfer, effect: effect, raw: raw, token: identifierPattern.test(token) ? token : null };
  }

  document.addEventListener('dragover', function (event) {
    var context = identifierDropContext(event);
    if (!context || (context.raw && !context.token)) return;
    // Protected dragover data may expose only MIME types. A tentative text target
    // enables drop; unrelated content is never consumed by the actual drop handler.
    event.preventDefault();
    context.transfer.dropEffect = context.effect;
    if (context.token) event.stopPropagation();
  }, true);

  document.addEventListener('drop', function (event) {
    var context = identifierDropContext(event);
    if (!context || !context.token || !Number.isFinite(event.clientX) || !Number.isFinite(event.clientY)) return;
    event.preventDefault();
    event.stopPropagation();
    context.transfer.dropEffect = context.effect;
    emit({
      type: 'dropIdentifierString',
      payload: {
        diagramId: context.bridge.diagramId,
        token: context.token,
        // PostConfig.insertNotesOnCanvas performs the graph transform exactly once.
        dropPoint: { x: Math.max(0, event.clientX), y: Math.max(0, event.clientY) }
      }
    });
  }, true);

  function padText(zh, en) {
    var lang = String((document.documentElement && document.documentElement.lang) || '').toLowerCase();
    if (!lang) {
      try { lang = String(new URLSearchParams(window.location.search).get('lang') || '').toLowerCase(); }
      catch (_e) { lang = ''; }
    }
    return lang.indexOf('zh') === 0 ? zh : en;
  }

  function checkedSnapshot(bridge, expectedId, onlyWhenChanged) {
    if (!bridge || !bridge.ui || !bridge.ui.editor || !bridge.ui.editor.graph) {
      throw new Error(padText('画板尚未就绪。', 'The Pad canvas is not ready.'));
    }
    if (bridge.isComposing()) {
      throw new Error(padText('请先完成当前输入法组合，再保存画板。', 'Finish the current text composition before saving the Pad.'));
    }
    var diagramId = bridge.diagramId;
    if (!diagramId || (expectedId && diagramId !== expectedId)) {
      throw new Error(padText('画板已切换，未能捕获之前的快照。', 'The Pad changed before its snapshot could be captured.'));
    }
    var skipClean = Boolean(onlyWhenChanged);
    var before = generation;
    var snapshot = bridge.flushSnapshotNow(true, false, skipClean);
    var graph = bridge.ui && bridge.ui.editor && bridge.ui.editor.graph;
    var canMarkClean = !bridge.isComposing() && !(graph && graph.isEditing()) && !bridge._snapshotDirty;
    if (skipClean && snapshot === null && bridge.diagramId === diagramId && before === generation) {
      if (canMarkClean) touched = false;
      return null;
    }
    if (!snapshot || snapshot.diagramId !== diagramId || bridge.diagramId !== diagramId ||
        before !== generation || typeof snapshot.xmlContent !== 'string' ||
        !Array.isArray(snapshot.bindings)) {
      throw new Error(padText('未能确认画板快照。', 'The Pad snapshot could not be confirmed.'));
    }
    if (canMarkClean) touched = false;
    return snapshot;
  }

  window.addEventListener('message', function (event) {
    if (event.source !== window.parent || window.parent === window) return;
    var message = event.data;
    if (!message || message.channel !== 'aexus-drawio-command' ||
        typeof message.requestId !== 'string' || typeof message.method !== 'string') return;
    if (!expectedOrigin || event.origin !== expectedOrigin) return;
    parentOrigin = expectedOrigin;
    var bridge = window.AexusDrawioBridge;
    var originAtCall = expectedOrigin;
    function result(value, error) {
      window.parent.postMessage({
        channel: 'aexus-drawio-result',
        requestId: message.requestId,
        result: value === undefined ? null : value,
        error: error
      }, originAtCall);
    }
    try {
      var value;
      if (message.method === '__status') {
        value = {
          ready: Boolean(bridge && bridge.ui),
          diagramId: bridge && bridge.diagramId || null,
          generation: generation,
          composing: Boolean(bridge && bridge.isComposing())
        };
      } else if (message.method === '__flushChecked') {
        var flushArgs = Array.isArray(message.args) ? message.args : [];
        value = checkedSnapshot(bridge, flushArgs[0], flushArgs[1]);
      } else {
        if (!bridge || !bridge.ui) throw new Error(padText('画板引擎仍在加载中。', 'The Pad engine is still loading.'));
        if (!methods.has(message.method) || typeof bridge[message.method] !== 'function') {
          throw new Error(padText('不支持的画板命令：' + message.method, 'Unsupported Pad command: ' + message.method));
        }
        var callArgs = Array.isArray(message.args) ? message.args : [];
        var compositionSafe = message.method === 'isComposing' ||
          message.method === 'restoreSnapshotDirty' ||
          message.method === 'redactLockedNotesAcrossAllPages' ||
          message.method === 'unbindNotesFromAllPages' ||
          message.method === 'syncNoteMetadataOverlays' ||
          (message.method === 'flushSnapshotNow' && callArgs[0] === true);
        if (bridge.isComposing() && !compositionSafe) {
          throw new Error(padText('请先完成当前输入法组合，再执行此画板命令。', 'Finish the current text composition before this Pad command.'));
        }
        value = bridge[message.method].apply(bridge, callArgs);
        if (message.method === 'loadDiagram' && value !== false) {
          generation += 1;
          touched = true;
        } else if (message.method === 'restoreSnapshotDirty') {
          touched = true;
        }
      }
      Promise.resolve(value).then(function (value) {
        result(value);
      }).catch(function (error) {
        result(null, String(error && error.message || error));
      });
    } catch (error) {
      result(null, String(error && error.message || error));
    }
  });

  ['pointerdown', 'mousedown', 'keydown', 'input', 'beforeinput', 'compositionstart', 'paste', 'cut', 'drop', 'focusin'].forEach(function (type) {
    document.addEventListener(type, markTouched, { capture: true, passive: true });
  });

  var lastActivity = 0;
  var lastWheelInteract = 0;
  ['pointerdown', 'keydown', 'input', 'wheel'].forEach(function (type) {
    document.addEventListener(type, function (event) {
      if (!event.isTrusted) return;
      var now = Date.now();
      if (type === 'pointerdown') {
        emit({ type: 'canvasInteract', payload: {} });
      } else if (type === 'wheel' && now - lastWheelInteract >= 200) {
        lastWheelInteract = now;
        emit({ type: 'canvasInteract', payload: {} });
      }
      if (now - lastActivity < 1000) return;
      lastActivity = now;
      emit({ type: 'userActivity', payload: {} });
    }, { capture: true, passive: true });
  });

  var compositionEndTimer = null;
  var isComposing = false;
  document.addEventListener('compositionstart', function () {
    isComposing = true;
    if (compositionEndTimer !== null) {
      clearTimeout(compositionEndTimer);
      compositionEndTimer = null;
    }
    emit({ type: 'htmlInputCompositionChanged', payload: { composing: true } });
  }, true);
  function endComposition(delay) {
    if (compositionEndTimer !== null) {
      clearTimeout(compositionEndTimer);
      compositionEndTimer = null;
    }
    if (!isComposing) return;
    if (delay > 0) {
      compositionEndTimer = setTimeout(function () {
        compositionEndTimer = null;
        if (!isComposing) return;
        isComposing = false;
        emit({ type: 'htmlInputCompositionChanged', payload: { composing: false } });
      }, delay);
    } else {
      isComposing = false;
      emit({ type: 'htmlInputCompositionChanged', payload: { composing: false } });
    }
  }
  document.addEventListener('compositionend', function () { endComposition(45); }, true);
  window.addEventListener('blur', function (event) {
    if (event && event.target !== window) return;
    endComposition(0);
  }, false);

  emit({ type: 'transportReady', payload: {} });
})();
