import * as fs from 'node:fs/promises';
import path from 'node:path';
import { createHash, randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export class Blocked extends Error {}
export const assert = (ok, message) => { if (!ok) throw new Error(message); };
export const sha = value => createHash('sha256').update(value).digest('hex');
export const now = () => new Date().toISOString();
export const array = value => Array.isArray(value) ? value : Array.isArray(value?.items) ? value.items : [];
export const paragraphs = note => (note?.document?.segments ?? []).flatMap(segment => segment.richText?.paragraphs ?? []);
export const runs = note => paragraphs(note).flatMap(paragraph => paragraph.runs ?? []);
export const noteText = note => paragraphs(note).map(paragraph => (paragraph.runs ?? []).map(run => run.text ?? '').join('')).join('\n');
export const segment = (note, kind) => (note?.document?.segments ?? []).map(value => value[kind]).find(Boolean);
export const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
export const inside = (child, parent) => child === parent || child.startsWith(parent + path.sep);
const SOURCE_ROOT = fileURLToPath(new URL('../../../', import.meta.url));

export function parseArgs(argv) {
  const args = { baseUrl: 'http://127.0.0.1:1420', bridgeUrl: 'http://127.0.0.1:14731', engines: 'both', timeout: 15000 };
  const fields = { '--db': 'db', '--output': 'output', '--base-url': 'baseUrl', '--bridge-url': 'bridgeUrl',
    '--engines': 'engines', '--include': 'include', '--timeout-ms': 'timeout' };
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--help') {
      process.stdout.write('Required: --db NEW_ISOLATED_SQLITE --output NEW_EMPTY_DIR\n' +
        'Optional: --engines chromium|webkit|both --include CASE_ID_REGEX --timeout-ms 15000\n' +
        'Root must start the real frozen Vite and RPC bridge. No services are started by this driver.\n');
      return null;
    }
    const field = fields[argv[i]];
    if (!field || i + 1 >= argv.length) throw new Blocked('Unknown/incomplete argument: ' + argv[i]);
    args[field] = argv[++i];
  }
  if (!args.db || !args.output) throw new Blocked('--db and --output are required');
  if (!['chromium', 'webkit', 'both'].includes(args.engines)) throw new Blocked('Invalid --engines');
  args.engineNames = args.engines === 'both' ? ['chromium', 'webkit'] : [args.engines];
  args.timeout = Number(args.timeout);
  if (!Number.isFinite(args.timeout) || args.timeout < 1000 || args.timeout > 60000) throw new Blocked('Invalid timeout');
  for (const field of ['baseUrl', 'bridgeUrl']) {
    const url = new URL(args[field]);
    if (url.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(url.hostname) ||
        url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
      throw new Blocked('Only loopback HTTP origins are permitted');
    }
    args[field] = url.origin;
  }
  if (args.include) {
    try { args.pattern = new RegExp(args.include); }
    catch (error) { throw new Blocked('Invalid --include: ' + error.message); }
  }
  return args;
}

export class Harness {
  constructor(args, definitions) {
    this.args = args;
    this.definitions = definitions;
    this.cases = definitions.filter(test => !args.pattern || args.pattern.test(test.id));
    if (!this.cases.length) throw new Blocked('No selected cases');
    this.results = [];
    this.rpcLog = [];
    this.secrets = [];
    this.runId = randomUUID();
    this.password = 'Audit-' + randomUUID();
    this.secrets.push(this.password, this.password + '-incorrect');
    this.passwordInitialized = false;
    this.created = [];
    this.safetyVerified = false;
    this.startedAt = now();
  }
  redact(value) {
    if (typeof value === 'string') return this.secrets.reduce((text, secret) => text.split(secret).join('[REDACTED]'), value);
    if (Array.isArray(value)) return value.map(item => this.redact(item));
    if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key, item]) =>
      [key, /password|passphrase|credential|privatekey/i.test(key) ? '[REDACTED]' : this.redact(item)]));
    return value;
  }
  async json(url, options = {}) {
    const response = await fetch(url, { ...options, signal: AbortSignal.timeout(this.args.timeout) });
    const body = await response.json();
    if (!response.ok) throw new Blocked('HTTP ' + response.status + ' from isolated service: ' + JSON.stringify(this.redact(body)));
    return body;
  }
  async rpc(operation, payload = {}, test = null, purpose = 'independent_observation') {
    if (!this.safetyVerified && operation !== 'status') throw new Blocked('No write/read beyond status before isolation verification');
    const start = Date.now();
    const envelope = await this.json(this.args.baseUrl + '/__aexus_rpc', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ operation, payload }),
    });
    const record = this.redact({ source: 'manager_RPC', operation, payload, purpose, ok: envelope.ok,
      error: envelope.error, elapsedMs: Date.now() - start, responseSha256: sha(JSON.stringify(envelope)),
      dataId: envelope.data?.id, updatedAt: envelope.data?.updatedAt, at: now() });
    this.rpcLog.push(record);
    if (test) test.result.rpc.push(record);
    if (envelope.ok !== true || !Object.hasOwn(envelope, 'data')) throw new Error('Real RPC failed: ' + operation + ' ' + JSON.stringify(this.redact(envelope.error)));
    return envelope.data;
  }
  async verify() {
    const status = await this.rpc('status');
    const actual = await fs.realpath(status.databasePath);
    assert(actual === this.database, 'RPC is not using the requested isolated database');
    assert(status.schemaVersion === 7 && String(status.journalMode).toLowerCase() === 'wal', 'Schema7/WAL not established');
    assert(status.counts && typeof status.counts === 'object', 'status lacks actual counts');
    const attachments = await fs.realpath(status.attachmentsPath);
    assert(inside(attachments, path.dirname(this.database)), 'Attachments are outside the isolated DB directory');
    this.attachments = attachments;
    this.safetyVerified = true;
    return status;
  }
  async prepare() {
    this.database = await fs.realpath(path.resolve(this.args.db));
    const parts = this.database.split(path.sep);
    if (!parts.some(part => part.startsWith('aexus-manager-') || part === 'test-results') ||
        !parts.some(part => part.startsWith('browser-functional-') || part.startsWith('functional-')) ||
        parts.includes('AexusNotes') || inside(this.database, '/Users/djf/develop/CS/Aexus-Notes')) {
      throw new Blocked('Require a disposable functional DB in a Manager-owned isolated directory');
    }
    const stat = await fs.stat(this.database);
    if (!stat.isFile() || stat.nlink !== 1) throw new Blocked('DB must be an independent regular file with exactly one hardlink');
    const requested = path.resolve(this.args.output);
    const parent = await fs.realpath(path.dirname(requested));
    this.output = path.join(parent, path.basename(requested));
    if (!this.output.split(path.sep).some(part => part.startsWith('aexus-manager-') || part === 'test-results') ||
        inside(this.output, '/Users/djf/develop/CS/Aexus-Notes') || inside(this.output, '/Applications')) {
      throw new Blocked('Report output must be Manager-owned isolated storage');
    }
    try {
      const existing = await fs.lstat(this.output);
      if (existing.isSymbolicLink() || !existing.isDirectory() || (await fs.readdir(this.output)).length) throw new Blocked('Output must be new/empty');
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      await fs.mkdir(this.output);
    }
    const health = await this.json(this.args.bridgeUrl + '/__aexus_health');
    if (health.bridge !== true || health.rustProcessAlive !== true || await fs.realpath(health.databasePath) !== this.database) {
      throw new Blocked('Health did not establish the actual persistent Rust process and isolated DB');
    }
    this.initialStatus = await this.verify();
    for (const key of ['notes', 'deletedNotes', 'attachments', 'workspaceDatabases', 'workspaceItems', 'drawioDiagrams', 'topology', 'pages']) {
      if (this.initialStatus.counts[key] !== 0) throw new Blocked('Functional driver requires a fresh disposable DB; nonempty ' + key);
    }
    this.originalSettings = await this.rpc('settings.get');
    await this.rpc('settings.update', { 'aexus.onboarding.completed.v2': true, appearance: 'light', language: 'zhHans', zoomScale: 1,
      defaultFontSize: 15.5, sidebarWidth: 286, newNoteStartsWith: 'body',
      enableMarkdownShortcuts: true, enableMathNotes: false, sortCheckedItemsToBottom: false,
      useBiometricsForLockedNotes: false, autoLockMinutes: 0 }, null, 'explicit_isolated_test_setup');
    const moduleFiles = (await fs.readdir(new URL('./', import.meta.url))).filter(name => name.endsWith('.mjs')).sort();
    const moduleHashes = Object.fromEntries(await Promise.all(moduleFiles.map(async name => [name, sha(await fs.readFile(new URL(name, import.meta.url)))])));
    this.setup = { health, initialStatus: this.initialStatus, database: this.database, attachments: this.attachments, moduleHashes,
      sourceRoot: SOURCE_ROOT, scriptSha256: sha(await fs.readFile(new URL('../functional_acceptance.mjs', import.meta.url))),
      runId: this.runId, requireFreshDatabase: true, sameSessionAcrossSelectedEngines: this.args.engineNames.length > 1,
      fixturePolicy: 'Every case creates unique real entities; entire DB is disposable. No existing user records are allowed.' };
    await this.writeReport();
  }
  async writeReport(extra = {}) {
    if (!this.output) return;
    const expected = this.cases.length * this.args.engineNames.length;
    const counts = this.results.reduce((result, item) => ({ ...result, [item.status]: (result[item.status] ?? 0) + 1 }),
      { PASSED: 0, FAILED: 0, BLOCKED: 0, NOT_IMPLEMENTED: 0 });
    const complete = this.results.length === expected && !extra.setupError;
    const report = { schemaVersion: 1, suite: 'genuine_functional_browser_acceptance', startedAt: this.startedAt, updatedAt: now(),
      status: complete && this.results.every(item => item.status === 'PASSED') ? 'PASSED' : complete ? 'FAILED' : 'INCOMPLETE',
      complete, expectedCases: expected, recordedCases: this.results.length, counts,
      selectedEngines: this.args.engineNames, selectedCases: this.cases.map(test => test.id),
      outsideSelection: this.definitions.filter(test => !this.cases.includes(test)).map(test => test.id),
      plannedCases: this.definitions.map(({ id, title }) => ({ id, title })), setup: this.setup,
      functionalCompletenessClaim: false, pixelParityClaim: false, nativePerformanceClaim: false,
      exclusions: ['Microphone/device recording', 'Touch ID/Windows Hello', 'real OS IME composition',
        'native Save/Print dialogs', 'native window controls', 'native frame-rate guarantees',
        'sound playback, microphone capture and native speech recognition',
        'native database picker/import, directory backup and restore, bulk file export, PDF and RTF',
        '30 day automatic trash expiry and clock boundary cases',
        'all Smart Folder predicate types, native cross-platform shortcut dispatch and OS permissions'],
      results: this.results, rpcLog: this.rpcLog, createdEntities: this.created, ...extra };
    await fs.writeFile(path.join(this.output, 'functional-report.json'), JSON.stringify(this.redact(report), null, 2) + '\n');
  }
  async run() {
    const playwright = await import('playwright');
    for (const name of this.args.engineNames) {
      let browser;
      try { browser = await playwright[name].launch({ headless: true }); }
      catch (error) {
        for (const definition of this.cases) this.results.push({ engine: name, id: definition.id, title: definition.title,
          status: 'BLOCKED', reason: 'Headless engine unavailable: ' + String(error.message), startedAt: now(), finishedAt: now() });
        await this.writeReport(); continue;
      }
      try {
        for (const definition of this.cases) {
          const test = new TestContext(this, browser, name, definition);
          try {
            await this.verify();
            if (typeof definition.run !== 'function') throw new Blocked('NOT_IMPLEMENTED: this planned case has no executable driver yet');
            await definition.run(test);
            await test.checkErrors();
            test.result.status = 'PASSED';
          } catch (error) {
            test.result.status = error instanceof Blocked ? String(error.message).startsWith('NOT_IMPLEMENTED:') ? 'NOT_IMPLEMENTED' : 'BLOCKED' : 'FAILED';
            test.result.reason = this.redact(String(error.message || error));
          } finally {
            await test.finish();
            this.results.push(test.result);
            await this.writeReport();
          }
        }
      } finally { await browser.close(); }
    }
  }
}

export class TestContext {
  constructor(harness, browser, engine, definition) {
    this.h = harness; this.browser = browser; this.engine = engine; this.contexts = []; this.pages = [];
    this.pending = new Set(); this.allowed = []; this.closed = false;
    this.result = { id: definition.id, title: definition.title, engine, status: 'BLOCKED',
      startedAt: now(), actions: [], rpc: [], evidence: [], console: [], pageErrors: [], requestFailures: [], expectedErrors: [] };
    this.prefix = 'QA-' + definition.id + '-' + engine + '-' + harness.runId.slice(0, 8);
  }
  assert(ok, message) { assert(ok, message); }
  block(message) { throw new Blocked(message); }
  evidence(label, value) { this.result.evidence.push({ label, value: this.h.redact(value), at: now() }); }
  async rpc(op, payload = {}, purpose = 'independent_observation') { return this.h.rpc(op, payload, this, purpose); }
  async until(read, predicate, message, timeout = this.h.args.timeout) {
    const deadline = Date.now() + timeout; let last; let lastError;
    while (Date.now() < deadline) {
      try { last = await read(); if (predicate(last)) return last; } catch (error) { lastError = error; }
      await new Promise(resolve => setTimeout(resolve, 80));
    }
    this.evidence('failed_poll_last_value', last);
    throw new Error(message + (lastError ? ': ' + lastError.message : ''));
  }
  async action(description, fn) {
    const item = { kind: 'real_UI', description, startedAt: now() }; this.result.actions.push(item);
    const value = await fn(); item.finishedAt = now(); return value;
  }
  expectError(rule) { this.allowed.push({ ...rule, used: 0 }); this.result.expectedErrors.push({ operation: rule.operation,
    id: rule.id, code: rule.code, messagePattern: rule.message?.source, minimum: rule.minimum ?? 1 }); }
  isExpected(record) {
    if (record.ok === true) return false;
    return this.allowed.some(rule => rule.operation === record.operation &&
      (!rule.id || rule.id === record.payload?.id) && (!rule.code || rule.code === record.error?.code) &&
      (!rule.message || rule.message.test(String(record.error?.message ?? record.error))));
  }
  async newPage() {
    const context = await this.browser.newContext({ viewport: { width: 1440, height: 948 }, deviceScaleFactor: 2,
      colorScheme: 'light', locale: 'zh-CN', timezoneId: 'Asia/Shanghai', acceptDownloads: true, permissions: [] });
    this.contexts.push(context);
    const page = await context.newPage(); this.pages.push(page); page.setDefaultTimeout(this.h.args.timeout);
    page.on('dialog', async dialog => { this.result.pageErrors.push({ message: 'Unexpected browser dialog: ' + dialog.type() }); await dialog.dismiss(); });
    page.on('console', message => { if (!this.closed && ['error', 'warning'].includes(message.type())) this.result.console.push(
      this.h.redact({ type: message.type(), text: message.text(), url: message.location().url })); });
    const contextNumber = this.contexts.length;
    page.on('pageerror', error => {
      if (!this.closed) this.result.pageErrors.push(this.h.redact({
        message: error.message, stack: String(error.stack ?? ''), contextNumber, at: now(),
        latestAction: this.result.actions.at(-1), latestUIOperation: this.result.rpc.findLast(e => e.source === 'browser_UI')?.operation,
      }));
    });
    page.on('requestfailed', request => { if (!this.closed) this.result.requestFailures.push({ url: request.url(), failure: request.failure() }); });
    page.on('response', response => {
      if (this.closed || !response.url().endsWith('/__aexus_rpc')) return;
      const task = (async () => {
        let request;
        try { request = response.request().postDataJSON(); } catch {}
        try {
          const envelope = await response.json();
          this.result.rpc.push(this.h.redact({ source: 'browser_UI', operation: request?.operation, payload: request?.payload,
            httpStatus: response.status(), ok: envelope.ok, error: envelope.error, dataId: envelope.data?.id,
            updatedAt: envelope.data?.updatedAt, responseSha256: sha(JSON.stringify(envelope)), at: now() }));
        } catch (error) {
          this.result.rpc.push({ source: 'browser_UI', operation: request?.operation, payload: this.h.redact(request?.payload),
            ok: false, error: { code: 'invalid_response', message: String(error) } });
        }
      })();
      this.pending.add(task); task.finally(() => this.pending.delete(task));
    });
    const response = await page.goto(this.h.args.baseUrl, { waitUntil: 'domcontentloaded' });
    assert(response?.ok(), 'Actual app entry failed');
    await page.locator('.ax-app').waitFor({ state: 'visible' });
    await page.waitForFunction(() => document.documentElement.lang.toLowerCase().startsWith('zh'));
    return page;
  }
  async navigate(page, section, id) {
    this.result.actions.push({ kind: 'production_store_test_control', method: 'flushWorkspaceChanges/navigateTo', section, id });
    await page.evaluate(async ({ section, id }) => {
      const { useWorkspaceStore, flushWorkspaceChanges } = await import('/src/store/index.ts');
      await flushWorkspaceChanges();
      const state = useWorkspaceStore.getState();
      state.setSidebarVisible(true); state.setFocusMode(false); state.setGlobalSearchOpen(false); state.setInspectorVisible(false);
      state.navigateTo(section, id);
    }, { section, id });
    await page.waitForFunction(async ({ section, id }) => {
      const state = (await import('/src/store/index.ts')).useWorkspaceStore.getState();
      return state.section === section && state.selectedId === id;
    }, { section, id });
  }
  async selected(page) { return page.evaluate(async () => (await import('/src/store/index.ts')).useWorkspaceStore.getState().selectedId); }
  async flush(page) {
    this.result.actions.push({ kind: 'production_store_test_control', method: 'flushWorkspaceChanges' });
    await page.evaluate(async () => { await (await import('/src/store/index.ts')).flushWorkspaceChanges(); });
    await Promise.allSettled([...this.pending]);
  }
  async clickVisibleCenter(page, control) {
    await control.scrollIntoViewIfNeeded();
    // Use a real pointer click with verified coordinates. WebKit's injected
    // Playwright hit-target interceptor can receive non-finite coordinates.
    const point = await this.until(() => control.evaluate(element => {
      const rect = element.getBoundingClientRect();
      const x = rect.left + rect.width / 2;
      const y = rect.top + rect.height / 2;
      if (element.matches(':disabled') || !Number.isFinite(x) || !Number.isFinite(y)) return null;
      return element.contains(element.ownerDocument.elementFromPoint(x, y)) ? { x, y } : null;
    }), Boolean, 'The target is not hittable at its visible center');
    if (this.engine === 'webkit') {
      // A DOM hit can be correct while headless WebKit still maps pointer
      // coordinates outside the viewport. Confirm real hover before the single click.
      await this.until(async () => {
        await page.mouse.move(point.x, point.y);
        return control.evaluate(el => el.matches(':hover'));
      }, Boolean, 'WebKit pointer did not reach the visible control');
    } else await page.mouse.move(point.x, point.y);
    await page.mouse.click(point.x, point.y, { delay: 30 });
  }
  async createNote(page) {
    await this.navigate(page, 'notes', null);
    const previous = new Set(array(await this.rpc('note.list')).map(note => note.id));
    await this.action('Click the actual sidebar New Note control', () => this.clickVisibleCenter(page,
      page.locator('.ax-sidebar-host').getByRole('button', { name: /^新建笔记$/ })));
    const id = await this.until(() => this.selected(page), value => typeof value === 'string' && !previous.has(value), 'UI did not create/select a new note');
    await page.locator('.ax-note-editor[data-note-id="' + id + '"] .ax-editor-prosemirror').first().waitFor({ state: 'visible' });
    const note = await this.rpc('note.get', { id });
    assert(note.id === id, 'Created note ID differs from persistent record');
    this.h.created.push({ case: this.result.id, engine: this.engine, kind: 'note', id });
    this.evidence('created_note', { id, updatedAt: note.updatedAt });
    return { id, note, editor: page.locator('.ax-note-editor[data-note-id="' + id + '"] .ax-editor-prosemirror').first() };
  }
  async saveNote(page, id, predicate, message) {
    await this.flush(page);
    const note = await this.until(() => this.rpc('note.get', { id }), predicate, message);
    this.evidence('persisted_note', { id: note.id, updatedAt: note.updatedAt, document: note.document });
    return note;
  }
  async reloadNote(id, expectedText) {
    const page = await this.newPage(); await this.navigate(page, 'notes', id);
    const editor = page.locator('.ax-note-editor[data-note-id="' + id + '"]');
    await editor.waitFor({ state: 'visible' });
    if (expectedText) await this.until(() => editor.innerText(), text => text.includes(expectedText), 'Fresh context did not render persisted note text');
    this.evidence('fresh_context_reload', { id, expectedText: expectedText ?? null });
    return page;
  }
  async capture(page, label) {
    if (await page.locator('input[type=password]').evaluateAll(nodes => nodes.some(node => node.value))) {
      this.evidence('capture_omitted', { label, reason: 'A password input is populated' }); return;
    }
    const directory = path.join(this.h.output, this.engine); await fs.mkdir(directory, { recursive: true });
    const name = this.result.id + '-' + label.replace(/[^a-z0-9_-]/gi, '_') + '.png';
    const bytes = await page.screenshot({ path: path.join(directory, name), type: 'png', scale: 'device', fullPage: false });
    assert(bytes.readUInt32BE(16) === 2880 && bytes.readUInt32BE(20) === 1896, 'Actual screenshot is not native DPR2 viewport size');
    this.evidence('screenshot', { path: path.join(directory, name), sha256: sha(bytes), dpr: 2, resized: false, masked: false });
  }
  async checkErrors() {
    await Promise.allSettled([...this.pending]);
    const badRpc = this.result.rpc.filter(record => record.source === 'browser_UI' && record.ok !== true && !this.isExpected(record));
    assert(!badRpc.length, 'Unexpected actual browser RPC error: ' + JSON.stringify(badRpc));
    for (const rule of this.allowed) {
      const matches = this.result.rpc.filter(record => record.source === 'browser_UI' && record.ok !== true &&
        rule.operation === record.operation && (!rule.id || record.payload?.id === rule.id) &&
        (!rule.code || record.error?.code === rule.code) && (!rule.message || rule.message.test(String(record.error?.message ?? record.error))));
      assert(matches.length >= (rule.minimum ?? 1), 'Expected real error did not occur: ' + rule.operation);
    }
    assert(!this.result.pageErrors.length, 'Unhandled page error: ' + JSON.stringify(this.result.pageErrors));
    assert(!this.result.console.some(item => item.type === 'error'), 'Unexpected console.error: ' + JSON.stringify(this.result.console));
    assert(!this.result.requestFailures.length, 'Actual request failed: ' + JSON.stringify(this.result.requestFailures));
  }
  async finish() {
    const last = this.pages.at(-1);
    if (last && !last.isClosed()) {
      try { await this.capture(last, this.result.status.toLowerCase()); }
      catch (error) { this.result.captureError = String(error.message); if (this.result.status === 'PASSED') this.result.status = 'FAILED'; }
    }
    this.closed = true;
    for (const context of this.contexts.reverse()) {
      try { await context.close(); } catch (error) { this.result.closeError = String(error.message); this.result.status = 'FAILED'; }
    }
    this.result.finishedAt = now();
  }
}
