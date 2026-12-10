/**
 * Standalone DEBUG-only Manager probe for the hidden Tauri main webview.
 * Use the debug audit environment with a new database, new result file and
 * AEXUS_CROSS_AUDIT_TIMEOUT_MS=120000. Replace each quoted sentinel once with
 * a JSON string literal in a temporary copy. Never run against a working store.
 *
 * Seed exactly one unlocked root note with two attachments via the CLI.
 * Use a four-page PDF with visible first-page ink and a nonempty .txt file.
 * The only write is one compare-and-set soft deletion of that same note.
 * Retain the original PNGs from before deletion for independent comparison.
 */
(function nativeAttachmentProbe() {
  'use strict';
  if (window.__AEXUS_MANAGER_ATTACHMENT_PROBE_STARTED__) return;
  window.__AEXUS_MANAGER_ATTACHMENT_PROBE_STARTED__ = true;

  const AUDIT_ROOT = "__MANAGER_AUDIT_ROOT__";
  const NOTE = "__MANAGER_ATTACHMENT_NOTE_ID__";
  const PDF = "__MANAGER_PDF_ATTACHMENT_ID__";
  const TXT = "__MANAGER_TXT_ATTACHMENT_ID__";
  const MALFORMED = 'not-an-attachment-uuid';
  const MISSING = '00000000-0000-0000-0000-000000000000';
  const ICON = 'get_attachment_file_icon';
  const PREVIEW = 'get_attachment_pdf_preview';
  const UNAVAILABLE = 'The saved attachment is unavailable in the current note session.';
  const NON_PDF = 'Select a PDF attachment to preview its first page.';
  const DEADLINE_MS = 100000;
  const start = performance.now();
  const internal = window.__TAURI_INTERNALS__;
  const report = {
    version: 1, stage: 'native-attachment-probe', startedAt: new Date().toISOString(),
    status: 'RUNNING', ok: false, environment: { visibility: document.visibilityState },
    checks: [], artifacts: {}, mutation: { attempted: false, confirmed: false },
    limitations: [
      'Decoded pixels and a four-page count establish nonblank native artwork. Compare the retained PNG with page one independently to confirm page identity.',
      'The probe does not open files or verify interactive system actions.',
    ],
  };
  const elapsed = () => Math.round(performance.now() - start);
  function assert(condition, message) { if (!condition) throw new Error(message); }
  function describe(error) {
    return error instanceof Error ? error.message : typeof error === 'string' ? error : JSON.stringify(error);
  }
  function sameId(value, expected) {
    return typeof value === 'string' && value.toUpperCase() === expected.toUpperCase();
  }
  let finished = false;
  let pending = 0;
  let fixture;
  let root;
  let database;
  let attachments;
  const passed = id => report.checks.some(check => check.id === id && check.status === 'PASS');

  function bounded(promise, ms, label) {
    let timer;
    const deadline = new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error(label + ' timed out after ' + ms + ' ms')), ms);
    });
    return Promise.race([promise, deadline]).finally(() => clearTimeout(timer));
  }
  function invoke(command, args) {
    assert(!finished && elapsed() < DEADLINE_MS, 'Probe deadline reached');
    assert(internal && typeof internal.invoke === 'function', 'Real Tauri IPC is required');
    assert(command === 'request' || command === ICON || command === PREVIEW, 'Unsupported native command');
    pending++;
    const result = Promise.resolve().then(() => internal.invoke(command, args)).finally(() => { pending--; });
    return bounded(result, command === PREVIEW ? 24000 : 11000, command);
  }
  function read(operation, payload = {}) {
    assert(['status', 'doctor', 'tree.list', 'note.get', 'attachment.list', 'attachment.get', 'trash.list']
      .includes(operation), 'Unsupported database read');
    return invoke('request', { operation, payload });
  }
  function artwork(command, id) {
    assert(passed('fixture-ownership') && [PDF, TXT, MALFORMED, MISSING].includes(id),
      'Artwork requires a verified synthetic fixture');
    assert(command === ICON || command === PREVIEW, 'Unsupported artwork command');
    return invoke(command, { id });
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

  function verifyStore(status, deleted) {
    const db = isolatedPath(status.databasePath, 'databasePath', root);
    const files = isolatedPath(status.attachmentsPath, 'attachmentsPath', root);
    assert(db !== files && (!database || (database === db && attachments === files)),
      'The database or attachment directory changed');
    database = db;
    attachments = files;
    assert(status.schemaVersion === 7 && String(status.journalMode).toLowerCase() === 'wal',
      'Expected a Schema v7 SQLite WAL store');
    const counts = status.counts;
    assert(counts.notes === (deleted ? 0 : 1) && counts.deletedNotes === (deleted ? 1 : 0) &&
      counts.attachments === 2 && counts.lockedNotes === 0 && counts.pages === 0,
      'Expected only the known test note, its two attachments and no pages');
    return counts;
  }
  async function isolation() {
    root = verifiedAuditRoot();
    report.environment.auditRoot = root.path;
    report.environment.platform = root.platform;
    for (const id of [NOTE, PDF, TXT]) {
      assert(/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id) && id !== MISSING,
        'Manager must supply three valid non-nil UUIDs');
    }
    assert(new Set([NOTE, PDF, TXT].map(id => id.toUpperCase())).size === 3, 'Duplicate fixture IDs');
    const counts = verifyStore(await read('status'), false);
    const doctor = await read('doctor', { pruneLinks: false });
    verifyStore(doctor, false);
    assert(doctor.healthy === true && doctor.integrityCheck === 'ok' && doctor.foreignKeysEnabled === true &&
      doctor.prunedCrossLinks === 0 && ['foreignKeyViolations', 'missingAttachments', 'brokenCrossLinks']
        .every(key => Array.isArray(doctor[key]) && doctor[key].length === 0), 'The isolated database failed doctor');
    return { database, attachments, counts, healthy: doctor.healthy };
  }
  async function identifyFixture() {
    const tree = await read('tree.list', { includeDeleted: true });
    assert(Array.isArray(tree) && tree.length === 1 && tree[0].kind === 'notes' && sameId(tree[0].id, NOTE) &&
      tree[0].isDeleted === false && tree[0].parent == null, 'The synthetic note must be the only root and have no descendants');
    const note = await read('note.get', { id: NOTE });
    assert(sameId(note.id, NOTE) && note.isLocked === false && note.isDeleted === false &&
      note.pageTrashRootId == null && note.parentNoteId == null && note.parentPageId == null &&
      Array.isArray(note.document?.segments) && note.hasAttachments === true &&
      Number.isFinite(note.updatedAt) && Number.isFinite(note.createdAt), 'Incorrect, inaccessible or unrelated note');
    const list = await read('attachment.list', { noteId: NOTE });
    assert(Array.isArray(list) && list.length === 2, 'The fixture must have exactly two attachments');
    const files = [];
    for (const [id, kind, suffix] of [[PDF, 'pdf', /\.pdf$/i], [TXT, 'file', /\.txt$/i]]) {
      const row = list.find(item => sameId(item.id, id));
      assert(row && sameId(row.noteId, NOTE) && row.kind === kind && suffix.test(row.filename),
        'Unexpected attachment or owner for ' + id);
      const file = await read('attachment.get', { id });
      const path = isolatedPath(file.path, 'attachment.path', root);
      assert(file.id === row.id && file.noteId === note.id && file.filename === row.filename &&
        file.kind === kind && file.byteSize === row.byteSize && Number.isSafeInteger(file.byteSize) &&
        file.byteSize > 0 && Number.isFinite(file.createdAt), 'Unexpected attachment metadata for ' + id);
      assert(path === attachments + '/' + note.id + '/' + file.id + '-' + file.filename,
        'Attachment path does not match its verified owner and ID');
      files.push({ id: file.id, kind, bytes: file.byteSize, createdAt: file.createdAt, path });
    }
    return { noteId: note.id, createdAt: note.createdAt, updatedAt: note.updatedAt, files };
  }

  async function measurePng(url) {
    const prefix = 'data:image/png;base64,';
    assert(typeof url === 'string' && url.startsWith(prefix) && url.length <= 24 * 1024 * 1024,
      'Expected a bounded inline PNG');
    const encoded = url.slice(prefix.length);
    const bytes = atob(encoded);
    assert(bytes.length >= 57 && btoa(bytes) === encoded &&
      bytes.startsWith('\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR') &&
      bytes.endsWith('\x00\x00\x00\x00IEND\xae\x42\x60\x82'), 'Invalid base64 or PNG envelope');
    const uint32 = at => bytes.charCodeAt(at) * 16777216 + bytes.charCodeAt(at + 1) * 65536 +
      bytes.charCodeAt(at + 2) * 256 + bytes.charCodeAt(at + 3);
    const width = uint32(16);
    const height = uint32(20);
    assert(width > 1 && height > 1 && width <= 4096 && height <= 4096, 'Invalid or excessive PNG dimensions');
    const image = new Image();
    const canvas = document.createElement('canvas');
    try {
      await bounded(new Promise((resolve, reject) => {
        image.onload = resolve;
        image.onerror = () => reject(new Error('Native WebView could not decode the PNG'));
        image.src = url;
      }), 6000, 'PNG decode');
      assert(image.naturalWidth === width && image.naturalHeight === height, 'Decoded dimensions differ from IHDR');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d');
      assert(context, 'A detached 2D context is required for pixel verification');
      context.drawImage(image, 0, 0);
      const rgba = context.getImageData(0, 0, width, height).data;
      let visible = 0, ink = 0, varied = false;
      for (let i = 0; i < rgba.length; i += 4) {
        if (rgba[i + 3] > 16) {
          visible++;
          if (Math.min(rgba[i], rgba[i + 1], rgba[i + 2]) < 240) ink++;
        }
        if (rgba[i] !== rgba[0] || rgba[i + 1] !== rgba[1] || rgba[i + 2] !== rgba[2] ||
            rgba[i + 3] !== rgba[3]) varied = true;
      }
      return { bytes: bytes.length, width, height, visible, ink, varied };
    } finally {
      image.onload = image.onerror = null;
      canvas.width = canvas.height = 0;
    }
  }
  async function positive(key, command, id) {
    const result = await artwork(command, id);
    assert(result && sameId(result.id, id), 'Native artwork response ID mismatch');
    const preview = command === PREVIEW;
    const asset = { id: result.id, dataUrl: result.dataUrl };
    if (preview) asset.pageCount = result.pageCount;
    report.artifacts[key] = asset;
    const png = await measurePng(asset.dataUrl);
    asset.png = png;
    assert(png.visible > 0 && png.varied, 'The native artwork is transparent or uniform');
    if (preview) {
      assert(result.pageCount === 4, 'Expected four PDF pages, received ' + result.pageCount);
      assert(png.ink > 0, 'The preview lacks the expected visible first-page content');
      if (root.platform === 'Windows') {
        assert(Math.max(png.width, png.height) === 720, 'Unexpected PDFium first-page scale');
      }
    }
    return { command, id, pageCount: asset.pageCount, png, artifact: 'artifacts.' + key };
  }
  async function rejection(command, id, expected) {
    try {
      await artwork(command, id);
    } catch (error) {
      assert(typeof error === 'string' && error === expected,
        'Expected a specific native refusal, received ' + describe(error));
      return { command, id, rejection: error };
    }
    throw new Error(command + ' unexpectedly returned artwork for ' + id);
  }

  async function trashFixture() {
    assert(!pending && passed('isolation') && passed('fixture-ownership'), 'Unresolved native calls or unverified fixture');
    verifyStore(await read('status'), false);
    const current = await identifyFixture();
    assert(JSON.stringify(current) === JSON.stringify(fixture), 'Fixture changed before the trash operation');
    assert(!finished && !pending && elapsed() + 15000 < DEADLINE_MS && !report.mutation.attempted,
      'Insufficient time or duplicate deletion attempt');
    const payload = { id: NOTE, kind: 'notes', expectedUpdatedAt: fixture.updatedAt };
    report.mutation = { attempted: true, confirmed: false, operation: 'note.delete', payload };
    const result = await invoke('request', { operation: 'note.delete', payload });
    assert(result.deleted === true && result.kind === 'notes' && sameId(result.id, NOTE),
      'Unexpected soft deletion acknowledgement');
    const counts = verifyStore(await read('status'), true);
    const trash = await read('trash.list');
    assert(Array.isArray(trash) && trash.length === 1 && sameId(trash[0].id, NOTE) &&
      trash[0].kind === 'notes' && trash[0].isDeleted === true, 'The same synthetic owner was not found in Trash');
    report.mutation.confirmed = true;
    return { noteId: result.id, deleted: result.deleted, counts };
  }

  // All cases are registered before any IPC so failures and the global deadline
  // leave an explicit result for each dependent assertion.
  const cases = [];
  function register(id, work, dependency) {
    const record = { id, status: 'PENDING' };
    report.checks.push(record);
    cases.push({ record, work, dependency });
  }
  register('isolation', isolation);
  register('fixture-ownership', async () => {
    fixture = await identifyFixture();
    return fixture;
  }, 'isolation');
  register('pdf-icon', () => positive('pdfIcon', ICON, PDF), 'fixture-ownership');
  register('txt-icon', () => positive('txtIcon', ICON, TXT), 'fixture-ownership');
  register('pdf-first-page', () => positive('pdfPreview', PREVIEW, PDF), 'fixture-ownership');
  register('reject-non-pdf', () => rejection(PREVIEW, TXT, NON_PDF), 'fixture-ownership');
  for (const [label, id] of [['malformed', MALFORMED], ['missing', MISSING]]) {
    register('reject-' + label + '-icon', () => rejection(ICON, id, UNAVAILABLE), 'fixture-ownership');
    register('reject-' + label + '-preview', () => rejection(PREVIEW, id, UNAVAILABLE), 'fixture-ownership');
  }
  register('trash-same-owner', trashFixture, 'fixture-ownership');
  for (const [prior, command, id] of [['pdf-icon', ICON, PDF], ['txt-icon', ICON, TXT], ['pdf-first-page', PREVIEW, PDF]]) {
    register('reject-trashed-' + prior, async () => {
      const refusal = await rejection(command, id, UNAVAILABLE);
      assert(passed(prior), 'The refusal was observed but access was never established while live');
      return refusal;
    }, 'trash-same-owner');
  }

  const deadline = setTimeout(() => { void finish('Global attachment probe timeout'); }, DEADLINE_MS);
  async function finish(reason) {
    if (finished) return;
    finished = true;
    clearTimeout(deadline);
    if (reason) report.error = reason;
    for (const check of report.checks) {
      if (check.status === 'PENDING' || check.status === 'RUNNING') {
        check.status = check.status === 'RUNNING' ? 'FAIL' : 'BLOCKED';
        check.error = reason || 'Check did not complete';
      }
    }
    const count = status => report.checks.filter(entry => entry.status === status).length;
    report.summary = { total: report.checks.length, pass: count('PASS'), fail: count('FAIL'), blocked: count('BLOCKED') };
    report.ok = !reason && report.mutation.confirmed && report.summary.pass === report.summary.total;
    report.status = report.ok ? 'PASS' : report.summary.fail || reason ? 'FAIL' : 'BLOCKED';
    report.elapsedMs = elapsed();
    report.environment.finalVisibility = document.visibilityState;
    try {
      await internal.invoke('audit_report', { result: report });
    } catch (error) {
      // Only the Rust deadline can issue a fallback report. Never open a UI.
      console.error('Native attachment audit report failed', describe(error));
    }
  }
  (async () => {
    for (const { record, work, dependency } of cases) {
      if (finished) return;
      if (dependency && !passed(dependency)) {
        record.status = 'BLOCKED';
        record.error = 'Prerequisite did not pass: ' + dependency;
        continue;
      }
      const before = elapsed();
      record.status = 'RUNNING';
      try {
        const evidence = await work();
        if (!finished) Object.assign(record, { status: 'PASS', evidence });
      } catch (error) {
        if (!finished) Object.assign(record, { status: 'FAIL', error: describe(error) });
      }
      if (!finished) record.elapsedMs = elapsed() - before;
    }
    await finish();
  })().catch(error => { void finish(describe(error)); });
}());
