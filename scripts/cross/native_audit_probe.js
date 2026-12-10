/**
 * Manager-only native smoke probe, evaluated by audit::on_page_load in a DEBUG build.
 * It is deliberately dependency-free and uses the production Tauri/Draw.io wire contracts.
 *
 * Required launch environment (Manager launches; this file never launches anything):
 *   AEXUS_DB_PATH=<audit-root>/<isolated-name>.sqlite
 *   AEXUS_CROSS_AUDIT_RESULT=<audit-root>/<new-result>.json
 *   AEXUS_CROSS_AUDIT_SCRIPT=<absolute path to the Manager's temporary copy>
 *   AEXUS_CROSS_AUDIT_TIMEOUT_MS=120000
 *
 * Replace the single double-quoted AUDIT_ROOT sentinel with the JSON string
 * literal for the exact aexus-cross-manager-<suffix> directory under /tmp
 * (or /private/tmp) or the actual Windows Temp directory. No trailing slash.
 * Use only a temporary copy. Seed an unlocked synthetic note in that isolated
 * database and replace the single NOTE_PDF_ID sentinel with its validated UUID.
 * Missing or invalid IDs leave the note PDF check BLOCKED. The probe never
 * selects an arbitrary note from the database.
 *
 * This probe never opens/shows a window, selects files, plays audio, accesses auth,
 * changes the clipboard, or writes database records. export_vector_pdf itself uses
 * the product's hidden/unfocused in-memory native PDF renderer. audit_report writes
 * only the backend's prevalidated destination and exits the hidden audit application.
 *
 * Both hosts use the same native audit_snapshot IPC. Rust checks the hidden
 * main window before selecting WKWebView.takeSnapshot or WebView2.CapturePreview.
 * A valid native PNG never substitutes for the real firstFrameReady event.
 *
 * Sources: src/api/index.ts, drawio.ts, drawio-transport.js, pdf.ts;
 * src-tauri/src/{audit.rs,commands.rs,pdf/mod.rs,note_output/mod.rs};
 * Resources/drawio-bridge/PostConfig.js.
 * Not a browser mock. No browser RPC fallback and no synthetic successful responses.
 */
(function nativeAuditProbe() {
  'use strict';
  if (window.__AEXUS_MANAGER_NATIVE_PROBE_STARTED__) return;
  window.__AEXUS_MANAGER_NATIVE_PROBE_STARTED__ = true;

  const AUDIT_ROOT = "__MANAGER_AUDIT_ROOT__";
  const START = performance.now();
  const LIMIT_MS = 80000;
  // Bound the entire transport plus independent native snapshots. The production
  // acknowledgement has its own unchanged 12-second limit.
  const FRAME_LIMIT_MS = 55000;
  const PDF_LIMIT_MS = 50000;
  const DIAGRAM_ID = 'C20586D8-C100-4D2A-B000-000000000001';
  const NOTE_PDF_ID = '__MANAGER_NOTE_PDF_ID__';
  const NOTE_PDF_CHECK = {
    id: 'native-note-pdf', status: 'PENDING', command: 'export_note_pdf',
    basis: 'native Tauri command against a Manager-seeded synthetic note',
  };
  const CORE_IDS = ['native-ipc-isolated-database', 'offline-drawio-roundtrip', 'native-vector-pdf'];
  const timers = new Set();
  const cleanup = new Set();
  let finished = false;
  const internal = window.__TAURI_INTERNALS__;
  const report = {
    version: 1,
    stage: 'native-audit-probe',
    startedAt: new Date().toISOString(),
    ok: false,
    coreOk: false,
    status: 'RUNNING',
    requiredManagerTimeoutMs: 120000,
    javascriptDeadlineMs: LIMIT_MS,
    scope: 'Real native IPC, offline Draw.io protocol, SVG vector PDF and stored note PDF',
    environment: { href: location.href, origin: location.origin, userAgent: navigator.userAgent },
    checks: [...CORE_IDS.map(id => ({ id, status: 'PENDING' })), NOTE_PDF_CHECK],
    // Preserve the original capability field with the same live check outcome.
    capabilities: { nativeNotePdf: NOTE_PDF_CHECK },
    artifacts: {},
    diagnostics: { pageErrors: [], unhandledRejections: [], cspViolations: [] },
    limitations: [
      'PDF magic/metadata validate a real returned document, not text selection, foreignObject fidelity, vector preservation, pagination or visual parity. Manager must parse/render the retained PDF.',
      'Native note PDF validates the seeded note ID and PDF envelope. Content, page geometry and visual fidelity require independent inspection of artifacts.notePdf.data.',
      'The native command checks host visibility. Document visibility and focus are recorded separately and may differ from host window state.',
      'A hidden parent rAF control cannot directly observe cross-origin iframe scheduling. The genuine child firstFrameReady is always required for PASS.',
      'PNG marker detection confirms the synthetic graph geometry only. Inspect the unmodified native captures for fidelity.',
      'This is a hidden native smoke probe, not full UI/UX or performance acceptance.',
      'Database path canonicalization is enforced by the Rust audit gate; JS additionally checks the reported database and attachments paths against this exact isolated Manager root.',
    ],
  };

  class Blocked extends Error {
    constructor(message) { super(message); this.name = 'Blocked'; }
  }
  function message(error) {
    if (error instanceof Error) return error.message;
    if (typeof error === 'string') return error;
    try { return JSON.stringify(error); } catch (_) { return String(error); }
  }
  function assert(condition, text) {
    if (!condition) throw new Error(text);
  }
  function boundedAppend(list, value) {
    if (!finished && list.length < 30) list.push(value);
  }
  function listen(target, type, listener) {
    target.addEventListener(type, listener);
    const dispose = () => target.removeEventListener(type, listener);
    cleanup.add(dispose);
    return () => { dispose(); cleanup.delete(dispose); };
  }
  function schedule(fn, milliseconds) {
    const timer = setTimeout(() => { timers.delete(timer); fn(); }, milliseconds);
    timers.add(timer);
    return timer;
  }
  function unschedule(timer) {
    clearTimeout(timer);
    timers.delete(timer);
  }
  function timeout(promise, milliseconds, label) {
    return new Promise((resolve, reject) => {
      const timer = schedule(() => reject(new Error(label + ' exceeded ' + milliseconds + ' ms')), milliseconds);
      Promise.resolve(promise).then(value => {
        unschedule(timer); resolve(value);
      }, error => { unschedule(timer); reject(error); });
    });
  }
  function nativeInvoke(command, args) {
    if (!internal || typeof internal.invoke !== 'function') {
      return Promise.reject(new Blocked('Real __TAURI_INTERNALS__.invoke is unavailable; browser/mock fallback is forbidden.'));
    }
    if (!['request', 'export_vector_pdf', 'export_note_pdf', 'audit_snapshot', 'audit_report'].includes(command)) {
      return Promise.reject(new Error('Probe command is outside the read-only/synthetic allowlist: ' + command));
    }
    if (command === 'request' && !['status', 'doctor'].includes(args.operation)) {
      return Promise.reject(new Error('Probe database operation is outside its allowlist.'));
    }
    if (command === 'export_note_pdf' && (finished || args.id !== NOTE_PDF_ID ||
        !report.checks.some(entry => entry.id === 'native-ipc-isolated-database' && entry.status === 'PASS'))) {
      return Promise.reject(new Error('Note export requires the preselected fixture and a verified isolated database.'));
    }
    return internal.invoke(command, args);
  }
  // Rust checks the real temp_dir, symlinks, reparse points, sidecars and
  // result before opening SQLite. Compare only local, unambiguous paths here.
  function normalizePath(value, kind, platform) {
    assert(typeof value === 'string' && !/[\x00-\x1f\x7f]/.test(value), kind + ' is not a valid path');
    if (platform === 'macOS') {
      assert(value.startsWith('/') && !value.includes('\\'), kind + ' must be an absolute POSIX path');
      assert(value.slice(1).split('/').every(part => part && part !== '.' && part !== '..'),
        kind + ' contains an empty or relative path component');
      return value.startsWith('/tmp/') ? '/private' + value : value;
    }
    // canonicalize() returns a verbatim drive path on Windows. A verbatim
    // slash is data, so never silently reinterpret it as a separator.
    if (value.startsWith('\\\\?\\')) {
      assert(!value.includes('/'), kind + ' contains a verbatim slash');
      value = value.slice(4);
    }
    assert(/^[a-z]:[\\/]/i.test(value), kind + ' must be an absolute local drive path');
    const parts = value.slice(3).split(/[\\/]/);
    for (const part of parts) {
      assert(part && !/[<>:"|?*]|[. ]$/.test(part) &&
        !/^(?:con|prn|aux|nul|conin\$|conout\$|(?:com|lpt)[0-9¹²³])(?:\.|$)/i.test(part),
        kind + ' contains an ambiguous Windows path component');
    }
    return value[0].toUpperCase() + ':/' + parts.join('/');
  }
  function verifiedAuditRoot() {
    assert(typeof AUDIT_ROOT === 'string' && !AUDIT_ROOT.includes('__MANAGER_'),
      'Manager must replace the audit root placeholder in a temporary copy');
    const platform = /^Win/i.test(navigator.platform) ? 'Windows' : /^Mac/i.test(navigator.platform) ? 'macOS' : '';
    assert(platform, 'Expected a native macOS or Windows webview');
    const path = normalizePath(AUDIT_ROOT, 'Manager audit root', platform);
    const base = path.slice(0, path.lastIndexOf('/'));
    const directory = path.slice(path.lastIndexOf('/') + 1);
    assert(/^aexus-cross-manager-[A-Za-z0-9_-]+$/.test(directory), 'Expected one dedicated Manager audit directory');
    const validBase = platform === 'macOS' ? base === '/private/tmp' :
      /^[A-Z]:\/(?:Users\/[^/]+\/AppData\/Local\/Temp|Windows\/(?:System)?Temp|AexusCrossAudit\/tmp)$/i.test(base);
    assert(validBase, 'Manager audit root must be a direct child of an approved temporary directory');
    return { platform, path };
  }
  function isolatedPath(value, kind, root) {
    const canonical = normalizePath(value, kind, root.platform);
    assert(canonical.startsWith(root.path + '/'), kind + ' escaped the specific Manager audit root: ' + value);
    return canonical;
  }
  async function check(id, work) {
    const entry = report.checks.find(item => item.id === id);
    if (finished) return false;
    entry.status = 'RUNNING';
    const began = performance.now();
    try {
      const evidence = await work();
      if (!finished) Object.assign(entry, { status: 'PASS', elapsedMs: Math.round(performance.now() - began), evidence });
      return !finished;
    } catch (error) {
      if (!finished) Object.assign(entry, {
        status: error instanceof Blocked ? 'BLOCKED' : 'FAIL',
        elapsedMs: Math.round(performance.now() - began),
        error: message(error),
      });
      return false;
    }
  }
  async function finish(reason) {
    if (finished) return;
    finished = true;
    if (reason) report.error = reason;
    for (const dispose of Array.from(cleanup)) {
      try { dispose(); } catch (error) {
        (report.cleanupErrors || (report.cleanupErrors = [])).push(message(error));
      }
    }
    cleanup.clear();
    for (const timer of timers) clearTimeout(timer);
    timers.clear();
    for (const entry of report.checks) {
      if (entry.status === 'PENDING' || entry.status === 'RUNNING') {
        entry.status = reason ? 'FAIL' : 'BLOCKED';
        entry.error = reason || 'Prerequisite prevented execution; no success is assumed.';
      }
    }
    report.coreOk = report.checks.every(entry => entry.status === 'PASS');
    report.ok = report.coreOk && Object.values(report.capabilities).every(item => item.status === 'PASS') && !reason;
    report.status = report.ok ? 'PASS' :
      report.checks.some(entry => entry.status === 'FAIL') || reason ? 'FAIL' : 'BLOCKED';
    report.finishedAt = new Date().toISOString();
    report.elapsedMs = Math.round(performance.now() - START);
    report.cleanupCompleted = !report.cleanupErrors;
    window.__AEXUS_MANAGER_NATIVE_PROBE_REPORT__ = report;
    try {
      await nativeInvoke('audit_report', { result: report });
    } catch (error) {
      // If native reporting itself is unavailable, the Rust bounded deadline writes FAIL.
      // Do not print PDF bytes or claim that an in-memory report was persisted.
      window.__AEXUS_MANAGER_NATIVE_PROBE_REPORT_ERROR__ = message(error);
    }
  }

  listen(window, 'error', event => boundedAppend(report.diagnostics.pageErrors, {
    message: event.message || 'Resource load error',
    filename: event.filename || null,
    line: event.lineno || null,
  }));
  listen(window, 'unhandledrejection', event => boundedAppend(report.diagnostics.unhandledRejections, message(event.reason)));
  listen(document, 'securitypolicyviolation', event => boundedAppend(report.diagnostics.cspViolations, {
    directive: event.effectiveDirective, blockedURI: event.blockedURI, sourceFile: event.sourceFile,
  }));
  schedule(() => { void finish('JavaScript probe exceeded its bounded ' + LIMIT_MS + ' ms deadline.'); }, LIMIT_MS);

  async function ipcProbe() {
    const root = verifiedAuditRoot();
    report.environment.auditRoot = root.path;
    report.environment.platform = root.platform;
    report.environment.captureApi = root.platform === 'Windows'
      ? 'WebView2.CapturePreview(PNG)' : 'WKWebView.takeSnapshot';
    report.environment.captureGuard = root.platform === 'Windows'
      ? 'audit_snapshot checks Tauri visibility and IsWindowVisible on the controller parent HWND'
      : 'audit_snapshot checks Tauri window visibility';
    const status = await timeout(nativeInvoke('request', { operation: 'status', payload: {} }), 10000, 'Native status');
    assert(status && typeof status === 'object', 'status did not return an object');
    const database = isolatedPath(status.databasePath, 'databasePath', root);
    const attachments = isolatedPath(status.attachmentsPath, 'attachmentsPath', root);
    assert(status.schemaVersion === 7, 'Expected Schema v7; got ' + status.schemaVersion);
    assert(String(status.journalMode).toLowerCase() === 'wal', 'Expected SQLite WAL');
    // Validate both paths before doctor can inspect any attachment files.
    const doctor = await timeout(nativeInvoke('request', { operation: 'doctor', payload: { pruneLinks: false } }), 10000, 'Native doctor');
    assert(doctor && typeof doctor === 'object', 'doctor did not return an object');
    assert(isolatedPath(doctor.databasePath, 'doctor.databasePath', root) === database, 'doctor switched databases');
    assert(isolatedPath(doctor.attachmentsPath, 'doctor.attachmentsPath', root) === attachments, 'doctor switched attachment roots');
    assert(doctor.healthy === true, 'doctor did not report a healthy isolated store');
    assert(doctor.integrityCheck === 'ok', 'doctor integrity check failed');
    assert(doctor.foreignKeysEnabled === true, 'SQLite foreign keys are disabled');
    for (const key of ['foreignKeyViolations', 'missingAttachments', 'brokenCrossLinks']) {
      assert(Array.isArray(doctor[key]) && doctor[key].length === 0, 'doctor.' + key + ' is not empty');
    }
    assert(doctor.prunedCrossLinks === 0, 'Read-only doctor unexpectedly pruned links');
    return { database, attachments, status, doctor, transport: 'Tauri invoke(request), no browser RPC fallback' };
  }

  // The markers belong to actual mxGraph cells. Never draw diagnostic pixels
  // over the webview. The detached canvas below only reads the native PNG.
  const GRAPH_INK = [
    { id: 'audit-node-a', label: 'AEXUS_NATIVE_NODE_ALPHA', color: '#1BA39C' },
    { id: 'audit-node-b', label: 'AEXUS_NATIVE_NODE_BETA', color: '#EF9B39' },
    { id: 'audit-edge', label: 'NATIVE_ROUNDTRIP', color: '#6A36CD' },
  ];
  const elapsed = () => Math.round(performance.now() - START);
  const FRAME_EVENT_MS = 12000;

  function parseGraphMarkup(source, type, root) {
    assert(typeof source === 'string' && source.length > 0, 'Missing ' + root + ' source');
    const parsed = new DOMParser().parseFromString(source, type);
    assert(parsed.documentElement.localName === root && !parsed.getElementsByTagName('parsererror').length,
      'Invalid ' + root + ' document');
    return parsed;
  }
  function verifyXml(snapshot) {
    const parsed = parseGraphMarkup(snapshot.xmlContent, 'application/xml', 'mxfile');
    const pages = parsed.getElementsByTagName('diagram');
    assert(pages.length === 1 && pages[0].getAttribute('id') === 'audit-page', 'Wrong XML page');
    const cells = Array.from(pages[0].getElementsByTagName('mxCell'));
    const vertices = cells.filter(node => node.getAttribute('vertex') === '1');
    const edges = cells.filter(node => node.getAttribute('edge') === '1');
    assert(vertices.length === 2 && edges.length === 1 && snapshot.nodeCount === 2 &&
      snapshot.edgeCount === 1 && snapshot.pageCount === 1, 'Expected two vertices, one edge and one page');
    for (const marker of GRAPH_INK.slice(0, 2)) {
      const vertex = vertices.find(cell => cell.getAttribute('id') === marker.id);
      assert(vertex && vertex.getAttribute('value') === marker.label, 'Wrong XML vertex or label: ' + marker.id);
    }
    const edge = edges[0];
    assert(edge.getAttribute('id') === GRAPH_INK[2].id && edge.getAttribute('value') === GRAPH_INK[2].label &&
      edge.getAttribute('source') === GRAPH_INK[0].id && edge.getAttribute('target') === GRAPH_INK[1].id,
    'Real XML roundtrip did not retain the labelled directed edge');
    return { pageId: 'audit-page', vertices: vertices.length, edges: edges.length, directed: true };
  }
  function verifySvg(snapshot) {
    const parsed = parseGraphMarkup(snapshot.svgPreview, 'image/svg+xml', 'svg');
    const root = parsed.documentElement;
    assert(root.namespaceURI === 'http://www.w3.org/2000/svg', 'Bad SVG namespace');
    const viewBox = (root.getAttribute('viewBox') || '').trim().split(/[\s,]+/).map(Number);
    assert(viewBox.length === 4 && viewBox.every(Number.isFinite) && viewBox[2] > 0 && viewBox[3] > 0, 'Invalid SVG viewport');
    for (const [index, marker] of GRAPH_INK.entries()) {
      const group = root.querySelector('g[data-cell-id="' + marker.id + '"]');
      assert(group && group.textContent.includes(marker.label), 'Missing SVG cell or label: ' + marker.id);
      const shape = index < 2 ? group.querySelector('rect') : group.querySelector('path[d]');
      assert(shape && (index === 2 ? shape.getAttribute('d').trim().length > 0 :
        Number(shape.getAttribute('width')) > 0 && Number(shape.getAttribute('height')) > 0),
      'Missing SVG shape geometry: ' + marker.id);
      assert((shape.getAttribute(index < 2 ? 'fill' : 'stroke') || '').toUpperCase() === marker.color,
        'Missing SVG fixture color: ' + marker.id);
    }
    return { viewBox, labels: GRAPH_INK.map(item => item.label), svgLength: snapshot.svgPreview.length };
  }

  function observeParentFrames(trace) {
    // The real iframe has a different origin. This control can establish the
    // parent scheduler's state only. It cannot dispatch or replace bridge events.
    const control = trace.parentRaf = {
      scope: 'parent document only, child scheduler not directly observable',
      available: typeof window.requestAnimationFrame === 'function',
      requestedAtMs: elapsed(), visibility: [], callbacks: [],
    };
    const sample = () => control.visibility.push({ atMs: elapsed(), state: document.visibilityState, hidden: document.hidden });
    sample();
    const unlisten = listen(document, 'visibilitychange', sample);
    let handle;
    function onFrame(timestamp) {
      control.callbacks.push({ atMs: elapsed(), timestamp, visibility: document.visibilityState });
      if (control.callbacks.length < 2) handle = window.requestAnimationFrame(onFrame);
    }
    if (control.available) handle = window.requestAnimationFrame(onFrame);
    return () => {
      if (handle !== undefined) window.cancelAnimationFrame(handle);
      unlisten();
      sample();
      control.endAtMs = elapsed();
      control.hiddenThroughout = control.visibility.every(item => item.hidden && item.state === 'hidden');
    };
  }

  function captureViewport() {
    return {
      width: window.innerWidth, height: window.innerHeight, devicePixelRatio: window.devicePixelRatio,
      visibility: document.visibilityState, hidden: document.hidden, focused: document.hasFocus(),
    };
  }
  // ipc::Response contains the original PNG. Tauri may deliver a buffer
  // or serialize octets. Reject coercions (e.g. wrapping 256 to zero).
  function nativePng(response, sample) {
    sample.responseType = Object.prototype.toString.call(response);
    let png;
    if (response instanceof ArrayBuffer) png = new Uint8Array(response);
    else if (response instanceof Uint8Array) png = response;
    else if (Array.isArray(response) &&
        response.every(byte => Number.isInteger(byte) && byte >= 0 && byte <= 255)) {
      png = Uint8Array.from(response);
    } else throw new Error('Expected native PNG binary IPC, received ' + sample.responseType);
    assert(png.length > 64 && png.length <= 128 * 1024 * 1024 &&
      [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82].every((b, i) => png[i] === b),
      'Snapshot did not contain a bounded PNG with an IHDR chunk');
    const header = new DataView(png.buffer, png.byteOffset, png.byteLength);
    sample.png = { bytes: png.byteLength, width: header.getUint32(16), height: header.getUint32(20) };
    assert(sample.png.width && sample.png.height, 'Native snapshot has empty dimensions');
    return png;
  }
  async function measureNativePaint(base64, sample) {
    const { bounds, viewport } = sample;
    const image = new Image();
    const decoded = new Promise((resolve, reject) => {
      image.onload = resolve;
      image.onerror = () => reject(new Error('The native webview could not decode the captured PNG'));
      image.src = 'data:image/png;base64,' + base64;
    });
    try { await timeout(decoded, 4000, 'Native PNG decode'); }
    finally { image.onload = null; image.onerror = null; }
    assert(image.naturalWidth === sample.png.width && image.naturalHeight === sample.png.height,
      'Decoded native snapshot dimensions do not match its PNG header');
    assert(viewport.width > 0 && viewport.height > 0 && viewport.width === sample.afterCapture.width &&
      viewport.height === sample.afterCapture.height && viewport.devicePixelRatio === sample.afterCapture.devicePixelRatio &&
      ['left', 'top', 'right', 'bottom'].every(key => bounds[key] === sample.boundsAfterCapture[key]),
      'Cannot map a snapshot to an empty or changing native viewport');
    const sx = image.naturalWidth / viewport.width;
    const sy = image.naturalHeight / viewport.height;
    assert(Number.isFinite(sx) && Number.isFinite(sy) && sx > 0 && sy > 0 && Math.abs(sx - sy) < .05,
      'Native viewport-to-PNG scale is not uniform');
    const x0 = Math.max(0, Math.floor(bounds.left * sx));
    const y0 = Math.max(0, Math.floor(bounds.top * sy));
    const width = Math.min(image.naturalWidth, Math.ceil(bounds.right * sx)) - x0;
    const height = Math.min(image.naturalHeight, Math.ceil(bounds.bottom * sy)) - y0;
    assert(width > 0 && height > 0 && width * height <= 18000000, 'Invalid native iframe pixel region');
    const canvas = document.createElement('canvas');
    canvas.width = width; canvas.height = height;
    const context = canvas.getContext('2d', { willReadFrequently: true });
    assert(context, 'No detached 2D context for PNG measurement');
    let rgba;
    try {
      context.drawImage(image, x0, y0, width, height, 0, 0, width, height);
      rgba = context.getImageData(0, 0, width, height).data;
    } finally { canvas.width = canvas.height = 0; }
    const markers = GRAPH_INK.map(item => ({
      id: item.id, rgb: item.color.slice(1).match(/../g).map(value => parseInt(value, 16)),
      count: 0, left: width, right: -1, top: height, bottom: -1,
    }));
    const markerAt = new Uint8Array(width * height);
    let opaquePixels = 0, nonWhitePixels = 0;
    // A small sRGB tolerance accommodates native color conversion. Require
    // substantial interiors at the measured scale and a separate connector.
    for (let i = 0; i < rgba.length; i += 4) {
      if (rgba[i + 3] < 224) continue;
      opaquePixels += 1;
      if (Math.min(rgba[i], rgba[i + 1], rgba[i + 2]) < 240) nonWhitePixels++;
      for (let n = 0; n < markers.length; n++) {
        const m = markers[n];
        if (Math.abs(rgba[i] - m.rgb[0]) > 18 || Math.abs(rgba[i + 1] - m.rgb[1]) > 18 ||
            Math.abs(rgba[i + 2] - m.rgb[2]) > 18) continue;
        const pixel = i / 4, x = pixel % width, y = Math.floor(pixel / width);
        markerAt[pixel] = n + 1;
        m.count++;
        m.left = Math.min(x, m.left); m.right = Math.max(x, m.right);
        m.top = Math.min(y, m.top); m.bottom = Math.max(y, m.bottom);
        break;
      }
    }
    // Antialiased text outside a node can contain isolated pixels within
    // the same RGB tolerance as its fill. Keep every raw bound above, but
    // measure the two interiors as distinct four-connected components.
    function largestFill(marker, index) {
      const color = index + 1;
      const queue = new Uint32Array(marker.count);
      let length = 0, components = 0;
      let largest = { count: 0, left: width, right: -1, top: height, bottom: -1 };
      function enqueue(pixel) {
        if (markerAt[pixel] !== color) return;
        markerAt[pixel] = 0;
        queue[length++] = pixel;
      }
      for (let row = marker.top; row <= marker.bottom; row++) {
        for (let col = marker.left; col <= marker.right; col++) {
          const seed = row * width + col;
          if (markerAt[seed] !== color) continue;
          components++;
          let left = col, right = col, top = row, bottom = row;
          length = 0;
          enqueue(seed);
          for (let cursor = 0; cursor < length; cursor++) {
            const pixel = queue[cursor];
            const x = pixel % width, y = Math.floor(pixel / width);
            left = Math.min(left, x); right = Math.max(right, x);
            top = Math.min(top, y); bottom = Math.max(bottom, y);
            if (x > 0) enqueue(pixel - 1);
            if (x + 1 < width) enqueue(pixel + 1);
            if (y > 0) enqueue(pixel - width);
            if (y + 1 < height) enqueue(pixel + width);
          }
          if (length > largest.count) largest = { count: length, left, right, top, bottom };
        }
      }
      return { id: marker.id, ...largest, components, outsideLargest: marker.count - largest.count };
    }
    const nodeFills = markers.slice(0, 2).map(largestFill);
    const [a, b] = nodeFills;
    const edge = markers[2];
    const nodePainted = m => m.count >= 1000 * sx * sy && m.right - m.left >= 60 * sx &&
      m.bottom - m.top >= 24 * sy;
    const edgeMid = (edge.left + edge.right) / 2;
    const edgeY = (edge.top + edge.bottom) / 2;
    const gapTop = Math.max(a.top, b.top), gapBottom = Math.min(a.bottom, b.bottom);
    const connector = { count: 0, leftHalf: 0, rightHalf: 0, required: 8 * sx * sy, edgeMid, edgeY };
    // The edge label can interrupt the stroke. Count actual purple pixels
    // between the two fills, without inferring any pixels under the label.
    for (let y = gapTop + 1; y < gapBottom; y++) {
      for (let x = a.right + 1; x < b.left; x++) {
        if (markerAt[y * width + x] !== 3) continue;
        connector.count++;
        if (x < (a.right + b.left) / 2) connector.leftHalf++;
        else connector.rightHalf++;
      }
    }
    const graphPainted = nodePainted(a) && nodePainted(b) && a.right < b.left &&
      connector.count >= connector.required && edgeMid > a.right && edgeMid < b.left &&
      edgeY > gapTop && edgeY < gapBottom;
    return {
      graphPainted, markers, nodeFills, connector, opaquePixels, nonWhitePixels, tolerance: 18,
      transparentOrWhite: nonWhitePixels === 0,
      imageWidth: image.naturalWidth, imageHeight: image.naturalHeight,
      framePixels: { x: x0, y: y0, width, height }, scale: { x: sx, y: sy },
      fullFrameInViewport: bounds.left >= 0 && bounds.top >= 0 && bounds.right <= viewport.width &&
        bounds.bottom <= viewport.height,
    };
  }

  async function drawioProbe() {
    if (!internal || typeof internal.convertFileSrc !== 'function') {
      throw new Blocked('Native convertFileSrc is unavailable; a browser URL is not an acceptable substitute.');
    }
    const url = new URL(internal.convertFileSrc('index.html', 'aexus-drawio'), location.href);
    const windows = report.environment.platform === 'Windows';
    assert(windows ? url.origin === 'http://aexus-drawio.localhost' : url.protocol === 'aexus-drawio:',
      'convertFileSrc did not produce the offline protocol URL for this platform');
    const parameters = {
      offline: '1', stealth: '1', pwa: '0', splash: '0', drafts: '0',
      nowarn: '1', picker: '0', browser: '0', sync: 'none', db: '0',
      gapi: '0', od: '0', ms365: '0', tr: '0', gh: '0', gl: '0',
      'math-output': 'svg', lang: 'en', dark: '0', parentOrigin: location.origin,
    };
    for (const [key, value] of Object.entries(parameters)) url.searchParams.set(key, value);
    const frame = document.createElement('iframe');
    frame.title = 'Manager isolated native Draw.io audit';
    frame.tabIndex = -1;
    frame.setAttribute('aria-hidden', 'true');
    // Nonzero layout is necessary for the real firstFrameReady double-rAF. The native
    // parent window remains hidden/unfocused; do not call show(), open(), or focus().
    frame.style.cssText = 'position:fixed;left:0;top:0;width:1000px;height:700px;border:0;pointer-events:none;z-index:2147483647;';
    const events = [];
    const drawioDiagnostics = { url: url.toString(), events, parentVisibility: document.visibilityState };
    report.artifacts.drawioDiagnostics = drawioDiagnostics;
    const waiters = new Set();
    const pending = new Map();
    let serial = 0;
    let disposed = false;
    let initialLoad = false;
    let stopParentFrames = null;
    const expectedOrigin = url.origin;
    const sourceOrigin = expectedOrigin === 'null' ? url.protocol + '//' + url.host : expectedOrigin;
    function dispose() {
      if (disposed) return;
      disposed = true;
      if (stopParentFrames) { stopParentFrames(); stopParentFrames = null; }
      window.removeEventListener('message', receive);
      frame.removeEventListener('load', loaded);
      frame.removeEventListener('error', loadError);
      for (const item of pending.values()) {
        unschedule(item.timer); item.reject(new Error('Audit iframe disposed before command completion'));
      }
      pending.clear();
      for (const item of waiters) {
        unschedule(item.timer); item.reject(new Error('Audit iframe disposed before event completion'));
      }
      waiters.clear();
      frame.remove();
      cleanup.delete(dispose);
    }
    function receive(event) {
      if (disposed || event.source !== frame.contentWindow) return;
      if (event.origin !== sourceOrigin) return;
      const data = event.data;
      if (!data || typeof data !== 'object') return;
      if (data.channel === 'aexus-drawio-result' && typeof data.requestId === 'string') {
        const item = pending.get(data.requestId);
        if (!item) return;
        pending.delete(data.requestId); unschedule(item.timer);
        if (data.error !== undefined && data.error !== null) item.reject(new Error(String(data.error)));
        else item.resolve(data.result);
      } else if (data.channel === 'aexus-drawio' && typeof data.type === 'string') {
        const observed = { type: data.type, payload: data.payload || {}, origin: event.origin, atMs: Math.round(performance.now() - START) };
        if (events.length < 100) events.push(observed);
        if (observed.type === 'firstFrameReady' && observed.payload.diagramId === DIAGRAM_ID &&
            !drawioDiagnostics.observedFirstFrame) drawioDiagnostics.observedFirstFrame = observed;
        for (const item of Array.from(waiters)) {
          if (item.type === observed.type && item.predicate(observed.payload)) {
            waiters.delete(item); unschedule(item.timer); item.resolve(observed);
          }
        }
      }
    }
    function loaded() {
      if (initialLoad) {
        drawioDiagnostics.frameReloaded = true;
        for (const item of pending.values()) { unschedule(item.timer); item.reject(new Error('Draw.io frame reloaded during a real command')); }
        pending.clear();
      }
      initialLoad = true;
    }
    function loadError() {
      drawioDiagnostics.frameLoadError = true;
      for (const item of waiters) { unschedule(item.timer); item.reject(new Error('Native Draw.io iframe load failed')); }
      waiters.clear();
    }
    function eventOnce(type, predicate, milliseconds) {
      const observed = events.find(item => item.type === type && predicate(item.payload));
      if (observed) return Promise.resolve(observed);
      return new Promise((resolve, reject) => {
        const item = { type, predicate, resolve, reject, timer: null };
        item.timer = schedule(() => {
          waiters.delete(item);
          const error = new Error('Real Draw.io event timed out: ' + type);
          error.name = 'BridgeEventTimeout';
          reject(error);
        }, milliseconds);
        waiters.add(item);
      });
    }
    function call(method, ...args) {
      assert(!disposed && frame.contentWindow, 'Draw.io iframe is unavailable');
      const requestId = 'manager-native-audit:' + (++serial);
      return new Promise((resolve, reject) => {
        const timer = schedule(() => { pending.delete(requestId); reject(new Error('Real Draw.io command timed out: ' + method)); }, 10000);
        pending.set(requestId, { resolve, reject, timer });
        try {
          frame.contentWindow.postMessage(
            { channel: 'aexus-drawio-command', requestId, method, args },
            expectedOrigin === 'null' ? '*' : expectedOrigin,
          );
        } catch (error) { pending.delete(requestId); unschedule(timer); reject(error); }
      });
    }
    cleanup.add(dispose);
    window.addEventListener('message', receive);
    frame.addEventListener('load', loaded);
    frame.addEventListener('error', loadError);
    const ready = eventOnce('ready', () => true, 25000);
    frame.src = url.toString();
    (document.body || document.documentElement).appendChild(frame);

    const xml = '<mxfile host="Aexus Native Audit"><diagram id="audit-page" name="Native Audit"><mxGraphModel grid="0"><root>' +
      '<mxCell id="0"/><mxCell id="1" parent="0"/>' +
      '<mxCell id="audit-node-a" value="AEXUS_NATIVE_NODE_ALPHA" style="rounded=1;whiteSpace=wrap;html=1;fillColor=' + GRAPH_INK[0].color + ';" vertex="1" parent="1"><mxGeometry x="60" y="80" width="200" height="80" as="geometry"/></mxCell>' +
      '<mxCell id="audit-node-b" value="AEXUS_NATIVE_NODE_BETA" style="rounded=1;whiteSpace=wrap;html=1;fillColor=' + GRAPH_INK[1].color + ';" vertex="1" parent="1"><mxGeometry x="390" y="80" width="200" height="80" as="geometry"/></mxCell>' +
      '<mxCell id="audit-edge" value="NATIVE_ROUNDTRIP" style="edgeStyle=orthogonalEdgeStyle;html=1;endArrow=classic;strokeWidth=4;strokeColor=' + GRAPH_INK[2].color + ';" edge="1" parent="1" source="audit-node-a" target="audit-node-b"><mxGeometry relative="1" as="geometry"/></mxCell>' +
      '</root></mxGraphModel></diagram></mxfile>';
    const timings = drawioDiagnostics;
    timings.markers = GRAPH_INK;
    timings.signals = {};
    timings.paintSamples = [];
    const signals = timings.signals;

    async function observe(name, action) {
      const record = signals[name] = { status: 'RUNNING', startedMs: elapsed() };
      try {
        record.evidence = await action();
        record.status = 'PASS';
      } catch (error) {
        record.error = message(error);
        record.status = error && error.name === 'BridgeEventTimeout' ? 'TIMEOUT' :
          error instanceof Blocked ? 'BLOCKED' : 'FAIL';
      }
      record.endedMs = elapsed();
      return record;
    }
    async function readModel(before) {
      const checked = await observe('flushChecked', async () => {
        const snapshot = await call('__flushChecked', DIAGRAM_ID);
        timings.graphSnapshot = snapshot;
        assert(snapshot && snapshot.diagramId === DIAGRAM_ID, 'Snapshot belongs to a different diagram');
        assert(Array.isArray(snapshot.bindings) && snapshot.bindings.length === 0,
          'Unbound fixture unexpectedly created note bindings');
        return { diagramId: snapshot.diagramId, bindings: snapshot.bindings };
      });
      const snapshot = timings.graphSnapshot;
      if (snapshot && snapshot.diagramId === DIAGRAM_ID) {
        await Promise.all([
          observe('xml', () => verifyXml(snapshot)),
          observe('svg', () => verifySvg(snapshot)),
        ]);
      } else {
        for (const key of ['xml', 'svg']) signals[key] = { status: 'BLOCKED', error: checked.error };
      }
      await observe('generation', async () => {
        const after = timings.after = await call('__status');
        assert(after && after.ready === true && after.diagramId === DIAGRAM_ID &&
          after.generation === before.generation + 1, 'Expected precisely one successful production loadDiagram');
        return after;
      });
    }
    async function samplePaint(phase) {
      if (disposed || finished) return;
      const sample = {
        phase, atMs: elapsed(), visibility: document.visibilityState, status: 'RUNNING',
        command: 'audit_snapshot', captureApi: report.environment.captureApi, viewport: captureViewport(),
      };
      timings.paintSamples.push(sample);
      try {
        const bounds = frame.getBoundingClientRect().toJSON();
        sample.bounds = bounds;
        // The native operation itself has a 12 s callback timeout. Give its
        // IPC response time to return an actual error rather than masking it.
        const response = await timeout(nativeInvoke('audit_snapshot', {}), 14000, sample.captureApi);
        if (disposed || finished) return;
        sample.receivedMs = elapsed();
        sample.afterCapture = captureViewport();
        sample.boundsAfterCapture = frame.getBoundingClientRect().toJSON();
        const png = nativePng(response, sample);
        let raw = '';
        for (let offset = 0; offset < png.length; offset += 16384) raw += String.fromCharCode(...png.subarray(offset, offset + 16384));
        const data = btoa(raw);
        if (report.artifacts.hiddenWebview) {
          report.artifacts.hiddenWebviewInitial = report.artifacts.hiddenWebview;
          timings.paintSamples[0].artifact = 'artifacts.hiddenWebviewInitial';
        }
        report.artifacts.hiddenWebview = {
          data, bytes: png.length, mimeType: 'image/png', phase, captureApi: sample.captureApi,
          width: sample.png.width, height: sample.png.height,
        };
        sample.artifact = 'artifacts.hiddenWebview';
        sample.measurement = await measureNativePaint(data, sample);
        sample.status = sample.measurement.graphPainted ? 'PASS' : 'MARKERS_NOT_CONFIRMED';
      } catch (error) {
        sample.error = message(error);
        sample.nativeErrorStage = error && typeof error.stage === 'string' ? error.stage : null;
        sample.status = sample.nativeErrorStage === 'snapshot-platform' ? 'BLOCKED' : 'FAIL';
      }
      sample.endedMs = elapsed();
      return sample;
    }
    async function roundtrip() {
      const readyEvent = await ready;
      const before = await call('__status');
      timings.before = before;
      assert(before && before.ready === true, 'ready did not correspond to a real Draw.io UI');
      // Register before load, accept only a fresh production postMessage from
      // this iframe with the right diagram ID, and never synthesize an ACK.
      const isAck = payload => payload.diagramId === DIAGRAM_ID;
      assert(!timings.observedFirstFrame,
        'Unexpected firstFrameReady before loadDiagram');
      stopParentFrames = observeParentFrames(timings);
      const frameStart = elapsed();
      const ack = observe('firstFrameReady', async () => {
        try {
          const event = await eventOnce('firstFrameReady', isAck, FRAME_EVENT_MS);
          assert(event.atMs - frameStart <= FRAME_EVENT_MS, 'Production firstFrameReady arrived after its deadline');
          return event;
        } finally {
          if (stopParentFrames) { stopParentFrames(); stopParentFrames = null; }
        }
      });
      timings.eventDeadlineMs = FRAME_EVENT_MS;
      const loadResult = await call('loadDiagram', DIAGRAM_ID, xml, {
        title: 'Manager Native Audit', language: 'en', darkMode: false,
        autoBindNewNodes: false, metadataOverlays: [], showGrid: false, chromeStyle: 'freeformClean',
      });
      timings.loadResult = loadResult;
      timings.frameBounds = frame.getBoundingClientRect().toJSON();
      assert(loadResult !== false, 'Real loadDiagram rejected the supplied XML');
      // A timer only schedules independent measurements. It never advances,
      // fires or substitutes for the production double-rAF event.
      await new Promise(resolve => schedule(resolve, 650));
      assert(!disposed && !finished, 'Draw.io audit ended before measurements');
      timings.documentVisibility = document.visibilityState;
      const [frameSignal, initial] = await Promise.all([ack, samplePaint('after-load'), readModel(before)]);
      assert(!disposed && !finished, 'Draw.io audit ended during measurements');
      let latest = initial;
      const refusedHost = sample => ['snapshot-visibility', 'snapshot-scope', 'snapshot-host'].includes(sample.nativeErrorStage);
      if (!refusedHost(initial) && initial.status !== 'BLOCKED' &&
          (frameSignal.status !== 'PASS' || initial.status !== 'PASS')) {
        if (initial.status !== 'PASS' && frameSignal.status === 'PASS') {
          await new Promise(resolve => schedule(resolve, 1000));
        }
        latest = await samplePaint('verification');
      }
      assert(!disposed && !finished, 'Draw.io audit ended before classification');
      const raf = timings.parentRaf;
      const modelFailures = ['flushChecked', 'generation', 'xml', 'svg'].filter(key => signals[key].status !== 'PASS');
      const seenFrame = timings.observedFirstFrame;
      const firstFrameEvent = frameSignal.evidence;
      const diagnose = (code, detail, blocked = false) => {
        timings.diagnosis = { code, detail, atMs: elapsed() };
        if (blocked) throw new Blocked(code + ': ' + detail);
        throw new Error(code + ': ' + detail);
      };
      if (refusedHost(latest)) diagnose('NATIVE_HOST_CHECK_REJECTED', latest.error);
      if (modelFailures.length) diagnose('GRAPH_SNAPSHOT_INVALID',
        modelFailures.map(key => key + ': ' + signals[key].error).join(' | '));
      if (timings.frameReloaded || timings.frameLoadError) diagnose('IFRAME_NAVIGATION_FAILED',
        'The offline frame reloaded or failed during the observation');
      if (latest.status === 'BLOCKED') diagnose('NATIVE_SNAPSHOT_UNAVAILABLE', latest.error, true);
      if (latest.status === 'FAIL') diagnose('NATIVE_SNAPSHOT_ERROR', latest.error);
      if (!latest.measurement.fullFrameInViewport) diagnose('FRAME_CLIPPED',
        'The entire audit frame was not inside the native viewport. Inspect retained PNG before attributing a renderer fault.');
      if (latest.measurement.transparentOrWhite) diagnose('BLANK_NATIVE_CAPTURE',
        'The native frame crop has no opaque non-white pixels. The underlying render versus snapshot cause is unresolved.');
      if (latest.status !== 'PASS') diagnose('GRAPH_PAINT_NOT_CONFIRMED',
        'XML and SVG passed, but the native frame pixels did not confirm both nodes and the directed connector. Inspect the retained PNG.');
      if (frameSignal.status !== 'PASS') {
        if (seenFrame) diagnose('FIRST_FRAME_LATE', 'The real event was observed only outside its 12-second deadline.');
        const cleanPage = Object.values(report.diagnostics).every(items => !items.length);
        if (frameSignal.status === 'TIMEOUT' && raf.hiddenThroughout && raf.available &&
            raf.callbacks.length === 0 && cleanPage && initial.status === 'PASS') {
          diagnose(windows ? 'BLOCKED_HIDDEN_WEBVIEW2_RAF' : 'BLOCKED_HIDDEN_WEBKIT_RAF',
            'Both native snapshots contain the fixture. The hidden parent received zero rAF callbacks through the real event deadline. ' +
            'The child firstFrameReady was absent. Parent suspension is directly observed; cross-origin child scheduling is an inference.', true);
        }
        diagnose('FIRST_FRAME_UNCONFIRMED_WITH_PAINT',
          'The graph was observed in a native bitmap, but the required production firstFrameReady failed: ' + frameSignal.error);
      }
      timings.diagnosis = { code: 'PRODUCTION_FRAME_AND_PAINT_VERIFIED', atMs: elapsed() };
      const snapshot = timings.graphSnapshot;
      return {
        url: url.toString(), transport: 'native custom protocol and production postMessage bridge',
        readyEvent, firstFrameEvent, before, after: timings.after, events,
        snapshot: { diagramId: snapshot.diagramId, nodeCount: snapshot.nodeCount, edgeCount: snapshot.edgeCount,
          pageCount: snapshot.pageCount, bindings: snapshot.bindings, xmlContent: snapshot.xmlContent,
          svgPreviewLength: snapshot.svgPreview.length },
        bitmap: latest.artifact, captureApi: latest.captureApi,
        png: latest.png, viewport: latest.viewport, diagnostics: 'artifacts.drawioDiagnostics',
      };
    }
    try { return await timeout(roundtrip(), FRAME_LIMIT_MS, 'Offline Draw.io roundtrip'); }
    catch (error) {
      if (!timings.diagnosis) timings.diagnosis = { code: 'TRANSPORT_OR_LOAD_ERROR', detail: message(error), atMs: elapsed() };
      throw error;
    } finally { dispose(); }
  }

  async function pdfProbe() {
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="640" height="360" viewBox="0 0 640 360">' +
      '<rect width="640" height="360" fill="#fffdf7"/><rect x="22" y="22" width="596" height="316" rx="14" fill="none" stroke="#6b5b45" stroke-width="2"/>' +
      '<text x="42" y="76" font-family="Helvetica,Arial,sans-serif" font-size="24" fill="#233344">AEXUS_NATIVE_VECTOR_TEXT_7029</text>' +
      '<path d="M42 102 L598 102" fill="none" stroke="#217dad" stroke-width="3"/>' +
      '<foreignObject x="42" y="128" width="550" height="160"><div xmlns="http://www.w3.org/1999/xhtml" style="font-family:Helvetica,Arial,sans-serif;font-size:20px;color:#273747;">' +
      '<strong>AEXUS_NATIVE_FOREIGN_OBJECT_7031</strong><div style="margin-top:14px;">Native HTML inside SVG: text, layout, and wrapping.</div>' +
      '</div></foreignObject></svg>';
    let file;
    try {
      file = await timeout(nativeInvoke('export_vector_pdf', { request: {
        svgMarkup: svg, width: 640, height: 360,
        filename: 'manager-native-vector.pdf', diagramId: DIAGRAM_ID,
      } }), PDF_LIMIT_MS, 'Native vector PDF');
    } catch (error) {
      const detail = message(error);
      if (/unknown command|command .* not found|not implemented|unimplemented|not available on/i.test(detail)) {
        throw new Blocked('The real native PDF command is unavailable: ' + detail);
      }
      throw error;
    }
    assert(file && file.format === 'pdf' && file.mimeType === 'application/pdf' && file.isBase64 === true,
      'Native PDF response metadata does not match the production contract');
    assert(file.filename === 'manager-native-vector.pdf' && file.diagramId === DIAGRAM_ID,
      'Native PDF response does not identify the requested synthetic document');
    assert(typeof file.data === 'string' && file.data.length > 20 && file.data.length <= 4 * 1024 * 1024,
      'Native PDF base64 is missing or unexpectedly large for the small fixture');
    const bytes = atob(file.data);
    assert(bytes.startsWith('%PDF-'), 'Returned native bytes lack the %PDF- magic');
    assert(bytes.slice(-2048).includes('%%EOF'), 'Returned native PDF lacks an EOF marker');
    const artifact = {
      filename: file.filename, mimeType: file.mimeType, isBase64: true, data: file.data,
      byteLength: bytes.length, header: bytes.slice(0, 16), svgInput: svg,
      expectedTextMarkers: ['AEXUS_NATIVE_VECTOR_TEXT_7029', 'AEXUS_NATIVE_FOREIGN_OBJECT_7031'],
      managerFollowUp: 'Decode this base64 from the audit JSON, parse text and page geometry, and inspect/render PDF. Magic alone does not establish foreignObject or vector fidelity.',
    };
    if (!finished) report.artifacts.vectorPdf = artifact;
    return {
      command: 'export_vector_pdf', width: 640, height: 360,
      byteLength: bytes.length, header: bytes.slice(0, 16), eofPresent: true,
      filename: file.filename, diagramId: file.diagramId, artifact: 'artifacts.vectorPdf',
      contentFidelity: 'NOT_YET_VERIFIED: Manager must parse/render retained bytes',
    };
  }

  async function notePdfProbe() {
    if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(NOTE_PDF_ID) ||
        NOTE_PDF_ID === '00000000-0000-0000-0000-000000000000') {
      throw new Blocked('A pre-seeded synthetic note UUID is required in the temporary probe copy.');
    }
    let file;
    try {
      file = await timeout(nativeInvoke('export_note_pdf', { id: NOTE_PDF_ID }), PDF_LIMIT_MS, 'Native note PDF');
    } catch (error) {
      const detail = message(error);
      if (/unknown command|command .* not found|not implemented|unimplemented|not available on/i.test(detail)) {
        throw new Blocked('The native note PDF command is unavailable: ' + detail);
      }
      throw error;
    }
    assert(file && typeof file.id === 'string' && file.id.toUpperCase() === NOTE_PDF_ID.toUpperCase(),
      'Native note PDF response does not identify the selected synthetic note');
    assert(file.format === 'pdf' && file.mimeType === 'application/pdf' && file.isBase64 === true,
      'Native note PDF response metadata does not match NotePdfFile');
    assert(typeof file.filename === 'string' && file.filename.endsWith('.pdf') &&
      file.filename.slice(0, -4).replace(/[. ]/g, '').length > 0 &&
      !/[\u0000-\u001f\u007f-\u009f\\/:*?"<>|]/.test(file.filename),
      'Native note PDF did not return a safe, nonempty PDF filename');
    assert(typeof file.data === 'string' && file.data.length > 20 && file.data.length <= 4 * 1024 * 1024,
      'Native note PDF base64 is missing or unexpectedly large for this synthetic fixture');
    const bytes = atob(file.data);
    assert(btoa(bytes) === file.data, 'Native note PDF data is not canonical standard base64');
    assert(bytes.startsWith('%PDF-'), 'Native note PDF lacks the %PDF- magic');
    assert(bytes.slice(-2048).includes('%%EOF'), 'Native note PDF lacks an EOF marker');
    const metadata = {
      id: file.id, filename: file.filename, format: file.format, mimeType: file.mimeType,
      isBase64: true, byteLength: bytes.length, header: bytes.slice(0, 16), eofPresent: true,
    };
    if (!finished) report.artifacts.notePdf = {
      ...metadata, data: file.data,
      managerFollowUp: 'Use an independent PDF reader to check the source text markers, page count, page dimensions and rendered content against the seeded note.',
    };
    return {
      ...metadata, command: 'export_note_pdf', requestedId: NOTE_PDF_ID, artifact: 'artifacts.notePdf',
      contentFidelity: 'NOT_YET_VERIFIED: Manager must parse/render retained bytes',
    };
  }

  (async () => {
    const ipcPassed = await check('native-ipc-isolated-database', ipcProbe);
    if (ipcPassed) {
      await Promise.all([
        check('offline-drawio-roundtrip', drawioProbe),
        check('native-vector-pdf', pdfProbe),
        check(NOTE_PDF_CHECK.id, notePdfProbe),
      ]);
    } else {
      for (const entry of report.checks) {
        if (entry.status === 'PENDING') {
          entry.status = 'BLOCKED';
          entry.error = 'Native IPC or explicit isolated database verification failed; remaining native operations were not attempted.';
        }
      }
    }
    await finish();
  })().catch(error => { void finish('Unhandled probe failure: ' + message(error)); });
}());
