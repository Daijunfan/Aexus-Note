#!/usr/bin/env node
/**
 * Manager-only genuine headless smoke/capture driver. AUTHORED, NOT EXECUTED.
 *
 * node scripts/cross/browser_acceptance.mjs --db /tmp/aexus-cross-manager-ID/browser-run/qa.sqlite
 *   --reference-manifest /tmp/.../reference/audit-manifest.json --output /tmp/.../browser-captures
 * Optional: --base-url http://127.0.0.1:1420 --bridge-url http://127.0.0.1:14731
 *   --entities JSON_FILE_OR_INLINE --timeout-ms 30000
 *   --engines chromium|webkit|both --include REGEX_OR_EXACT_PNG_NAMES
 * Managed alternative to --db: --manage-bridge --cli REAL_RUST_CLI --case-root NEW_ISOLATED_DIR
 *
 * Entities: noteId, pageId, padId, mapId, databaseId, emptyDatabaseId,
 * mapNodeId, mapEdgeId, searchQuery. Ambiguous fixture catalogs are BLOCKED.
 * Uses both installed Playwright engines by default, always headless and DPR 2.
 * Targeted selections are reported as scoped runs, never full-suite acceptance.
 * Does not build/install services, open product windows, intercept responses, mock data, render
 * substitute pages, inject fixture HTML, mask, resize or beautify screenshots.
 *
 * All writes use verified isolated DBs. The driver changes preferences, view
 * selection and a temporary slash-trigger block; genuine app autosaves remain active.
 * The original page is saved before that UI edit and its blocks are restored
 * with a fresh CAS token after the browser closes. updatedAt may advance.
 * No content is created to conceal a missing fixture.
 * Navigation uses the real Zustand store and is recorded as test control.
 * PASSED means only the listed smoke assertions passed; pixel/UX parity is
 * never inferred from screenshot creation. Unhandled/absent controls do not pass.
 */
import * as fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { createManagedRuntime } from './browser_runtime.mjs';

class Blocked extends Error {}
class Failed extends Error {}
const SCRIPT_FILE = fileURLToPath(import.meta.url);
const SOURCE_ROOT = path.resolve(path.dirname(SCRIPT_FILE), '../..');
const nodeRequire = createRequire(import.meta.url);
const SOURCES = [
  'src/App.tsx', 'src/api/index.ts', 'src/api/drawio-transport.js', 'src/store/index.ts',
  'Resources/drawio-bridge/PostConfig.js', 'Resources/drawio-bridge/PreConfig.js',
  'src/components/shell/Toolbar.tsx', 'src/components/shell/GlobalSearch.tsx',
  'src/components/shell/SettingsPanel.tsx', 'src/components/shell/usePreferences.ts',
  'src/components/notes/NotePane.tsx', 'src/components/inspector/NoteInspector.tsx',
  'src/components/notes/AttachmentView.tsx', 'src/components/notes/TrashView.tsx',
  'src/components/sidebar/Sidebar.tsx', 'src/components/sidebar/UtilitySidebars.tsx',
  'src/components/workspace/BlockPageEditor.tsx', 'src/components/workspace/BlockTree.tsx',
  'src/components/workspace/BlockMenu.tsx', 'src/components/workspace/RichBlockInput.tsx',
  'src/components/workspace/useDurableDraft.ts', 'src/components/workspace/api.ts',
  'src/components/sidebar/ActivityRail.tsx', 'src/components/sidebar/ui.tsx',
  'src/components/pad/PadWorkspace.tsx', 'src/components/pad/PadHeader.tsx',
  'src/components/pad/PadFrame.tsx', 'src/components/pad/PadToolbar.tsx', 'src/components/map/MapWorkspace.tsx',
  'src/components/map/MapObjects.tsx', 'src/components/workspace/PagesWorkspace.tsx',
  'src/components/workspace/DatabaseWorkspace.tsx', 'src/components/workspace/ui.tsx',
  'scripts/cross/rpc_bridge.py', 'scripts/cross/browser_acceptance.mjs', 'scripts/cross/browser_runtime.mjs',
  'src/components/shell/shell.css', 'src/components/common/Dialog.tsx',
  'src/components/workspace/BlockEmbeds.tsx', 'src/components/workspace/domain.ts',
  'crates/aexus-note-core/src/catalog.rs', 'crates/aexus-note-core/src/settings.rs',
  'src/components/common/models.ts', 'package.json', 'package-lock.json', 'vite.config.ts',
];
const VIEW_NAMES = {
  table: /^(表格|Table)$/, board: /^(看板|Board)$/, timeline: /^(时间轴|Timeline)$/,
  list: /^(列表|List)$/, calendar: /^(日历|Calendar)$/, gallery: /^(画廊|Gallery)$/,
};
const settingsTabs = {
  general: /^(通用|常规|General)$/, editor: /^(编辑器|Editor)$/,
  lock: /^(笔记锁|笔记锁定|Note Lock)$/, data: /^(数据与备份|Data & Backup)$/,
};
const REFERENCE_AUDIT = '/tmp/aexus-cross-manager-wind9n3j/main-ref/Sources/AexusNotesApp/OffscreenVisualAudit.swift';
const now = () => new Date().toISOString();
const sha = value => createHash('sha256').update(value).digest('hex');
const json = value => JSON.stringify(value, null, 2) + '\n';
const ensure = (condition, message) => { if (!condition) throw new Failed(message); };
const inside = (child, parent) => child === parent || child.startsWith(parent + path.sep);
const safeFile = value => /^[A-Za-z0-9_.-]+\.png$/.test(value) && !value.includes('..');
const canonical = value => JSON.stringify(value, (_key, item) =>
  item && typeof item === 'object' && !Array.isArray(item)
    ? Object.fromEntries(Object.keys(item).sort().map(key => [key, item[key]])) : item);
function pageContent(value) {
  const copy = { ...value };
  delete copy.updatedAt;
  return copy;
}
let args;
let output;
let manifest;
let plans = [];
let engines = ['chromium', 'webkit'];
let entities = {};
let expectedDB;
let managedRuntime;
let activeCase;
let activeReferenceState = null;
let frozenSourceFiles;
let safetyVerified = false;
let originalSettings;
let preferencesWritten = false;
const originalViewConfigs = new Map();
const results = [];
const rpcLog = [];
const setupEvidence = {};
const finalIssues = [];

function parseArgs(argv) {
  const out = { baseUrl: 'http://127.0.0.1:1420', bridgeUrl: 'http://127.0.0.1:14731',
    timeout: 30000, engines: 'both' };
  const names = {
    '--db': 'db', '--reference-manifest': 'manifest', '--output': 'output',
    '--base-url': 'baseUrl', '--bridge-url': 'bridgeUrl', '--entities': 'entities',
    '--timeout-ms': 'timeout', '--engines': 'engines', '--include': 'include',
    '--cli': 'cli', '--case-root': 'caseRoot',
  };
  for (let index = 0; index < argv.length; index += 1) {
    if (argv[index] === '--manage-bridge') { out.manageBridge = true; continue; }
    if (argv[index] === '--help') {
      process.stdout.write('Required: --reference-manifest JSON --output NEW_EMPTY_DIR\n' +
        'Storage: --db ISOLATED_SQLITE (external bridge), OR --manage-bridge --cli REAL_RUST_CLI --case-root NEW_ISOLATED_DIR\n' +
        'Optional: --entities JSON_FILE_OR_INLINE --base-url URL --bridge-url URL --timeout-ms 30000\n' +
        '  --engines chromium|webkit|both (default both)\n' +
        '  --include REGEX_OR_EXACT_PNG_NAMES (comma-separated exact names or a filename regex)\n');
      process.exit(0);
    }
    const key = names[argv[index]];
    if (!key || index + 1 >= argv.length) throw new Blocked('Unknown/incomplete argument: ' + argv[index]);
    out[key] = argv[++index];
  }
  for (const key of ['manifest', 'output']) if (!out[key]) throw new Blocked('Missing --' + key);
  if (out.manageBridge) {
    if (out.db) throw new Blocked('--db is external-bridge mode; managed mode uses explicit --case-root per-case copies');
    if (!out.cli || !out.caseRoot) throw new Blocked('--manage-bridge requires --cli and --case-root');
  } else if (!out.db) throw new Blocked('External bridge mode requires an explicit isolated --db');
  out.timeout = Number(out.timeout);
  if (!Number.isFinite(out.timeout) || out.timeout < 1000 || out.timeout > 60000) {
    throw new Blocked('--timeout-ms must be between 1000 and 60000');
  }
  if (!['chromium', 'webkit', 'both'].includes(out.engines)) {
    throw new Blocked('--engines must be chromium, webkit or both');
  }
  if (out.include !== undefined && !out.include.trim()) throw new Blocked('--include cannot be empty');
  for (const key of ['baseUrl', 'bridgeUrl']) {
    const url = new URL(out[key]);
    if (url.protocol !== 'http:' || !['127.0.0.1', 'localhost'].includes(url.hostname) ||
        url.username || url.password || url.search || url.hash || url.pathname !== '/') {
      throw new Blocked('Only plain loopback HTTP origins are accepted: ' + key);
    }
    out[key] = url.origin;
  }
  return out;
}

async function readJSON(value) {
  if (value.trimStart().startsWith('{') || value.trimStart().startsWith('[')) return JSON.parse(value);
  return JSON.parse(await fs.readFile(path.resolve(value), 'utf8'));
}

async function prepare() {
  args = parseArgs(process.argv.slice(2));
  engines = args.engines === 'both' ? ['chromium', 'webkit'] : [args.engines];
  const outputArgument = path.resolve(args.output);
  // Resolve the existing parent before mkdir so a parent symlink cannot cause
  // even a temporary directory write in the strictly read-only original tree.
  const parentOutput = await fs.realpath(path.dirname(outputArgument));
  const requestedOutput = path.join(parentOutput, path.basename(outputArgument));
  if (inside(requestedOutput, '/Users/djf/develop/CS/Aexus-Notes') ||
      inside(requestedOutput, '/Applications') || requestedOutput === '/') {
    throw new Blocked('Refusing protected output path');
  }
  try {
    const existing = await fs.lstat(requestedOutput);
    if (!existing.isDirectory() || existing.isSymbolicLink() ||
        (await fs.readdir(requestedOutput)).length) throw new Blocked('Output must be a new/empty directory');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    await fs.mkdir(requestedOutput, { recursive: true });
  }
  output = await fs.realpath(requestedOutput);
  if (inside(output, '/Users/djf/develop/CS/Aexus-Notes') || inside(output, '/Applications')) {
    output = undefined;
    throw new Blocked('Output resolves into a protected location');
  }
  manifest = await readJSON(args.manifest);
  if (!Array.isArray(manifest.captures) || !manifest.captures.length || manifest.deviceScaleFactor !== 2) {
    throw new Blocked('Reference manifest must contain real captures at deviceScaleFactor 2');
  }
  for (const capture of manifest.captures) {
    if (!safeFile(capture.file) || !Number.isInteger(capture.width) || !Number.isInteger(capture.height) ||
        capture.width <= 0 || capture.height <= 0 || capture.pixelWidth !== capture.width * 2 ||
        capture.pixelHeight !== capture.height * 2) throw new Blocked('Invalid 2x reference capture metadata');
  }
  if (new Set(manifest.captures.map(item => item.file)).size !== manifest.captures.length) {
    throw new Blocked('Duplicate reference capture filenames');
  }
  const available = manifest.captures.map(capture => ({ ...capture, referenceFile: capture.file }));
  const base = manifest.captures.find(capture => capture.file === '01_notes_light.png');
  if (!base) throw new Blocked('Reference manifest lacks 01_notes_light.png');
  const tableBase = manifest.captures.find(capture => capture.file.startsWith('db_02_') && capture.appearance === 'light') || base;
  available.push({ ...tableBase, file: 'smoke_pages_table.png', referenceFile: null, view: 'table', smoke: 'database' });
  plans = selectPlans(available);
  entities = args.entities ? await readJSON(args.entities) : {};
  if (!entities || Array.isArray(entities) || typeof entities !== 'object') throw new Blocked('--entities must be an object');
  if (args.manageBridge) {
    managedRuntime = await createManagedRuntime({
      caseRoot: args.caseRoot, referenceManifestPath: args.manifest, sourceRoot: SOURCE_ROOT,
      cli: args.cli, bridgeUrl: args.bridgeUrl, timeout: args.timeout,
    });
    setupEvidence.managedRuntime = managedRuntime.describe();
    setupEvidence.storageMode = 'independent_per_capture_copies_and_owned_real_Rust_bridge';
  } else {
    expectedDB = await fs.realpath(path.resolve(args.db));
    const parts = expectedDB.split(path.sep);
    if (!(/^\/(?:private\/)?tmp\//.test(expectedDB) &&
          parts.some(part => part.startsWith('aexus-cross-manager-')) &&
          parts.some(part => part.startsWith('browser-')))) {
      throw new Blocked('--db must be a copied fixture under /tmp/aexus-cross-manager-*/browser-*');
    }
    const dbStat = await fs.stat(expectedDB);
    if (!dbStat.isFile() || dbStat.nlink !== 1) throw new Blocked('DB must be an independent regular file, not a hard link');
    if (manifest.database) {
      const referenceDB = await fs.realpath(manifest.database);
      const refStat = await fs.stat(referenceDB);
      if (referenceDB === expectedDB || (refStat.dev === dbStat.dev && refStat.ino === dbStat.ino)) {
        throw new Blocked('Never use or mutate the original reference database');
      }
    }
    setupEvidence.storageMode = 'explicit_external_bridge_database';
  }
  setupEvidence.sourceRoot = SOURCE_ROOT;
  setupEvidence.script = { file: SCRIPT_FILE, realPath: await fs.realpath(SCRIPT_FILE),
    sha256: sha(await fs.readFile(SCRIPT_FILE)) };
  setupEvidence.db = expectedDB;
  setupEvidence.referenceManifest = path.resolve(args.manifest);
  setupEvidence.referenceManifestSha256 = sha(await fs.readFile(path.resolve(args.manifest)));
  setupEvidence.referenceCommit = manifest.referenceCommit;
  setupEvidence.entitiesArgument = entities;
  frozenSourceFiles = await sourceFileDigests();
  setupEvidence.sourceFreeze = { root: await fs.realpath(SOURCE_ROOT),
    files: frozenSourceFiles, sha256: sha(canonical(frozenSourceFiles)),
    coverage: 'Explicit sourceEvidence files only; not a claim that unlisted repository files were hashed' };
}

async function sourceFileDigests() {
  return Promise.all(SOURCES.map(async file => {
    const bytes = await fs.readFile(path.join(SOURCE_ROOT, file));
    return { file, bytes: bytes.length, sha256: sha(bytes) };
  }));
}
async function verifySourceFreeze() {
  if (!frozenSourceFiles) return;
  const actual = await sourceFileDigests();
  if (canonical(actual) !== canonical(frozenSourceFiles)) throw new Blocked('The recorded source snapshot changed during this run');
}

function selectPlans(available) {
  let selected = available;
  let mode = 'all';
  if (args.include !== undefined) {
    const requested = args.include.split(',').map(name => name.trim());
    if (requested.every(safeFile)) {
      const unknown = requested.filter(name => !available.some(capture => capture.file === name));
      if (unknown.length) throw new Blocked('--include has unknown exact filename(s): ' + unknown.join(', '));
      const names = new Set(requested);
      selected = available.filter(capture => names.has(capture.file));
      mode = 'exact_filenames';
    } else {
      let pattern;
      try { pattern = new RegExp(args.include); }
      catch (error) { throw new Blocked('Invalid --include filename regex: ' + error.message); }
      selected = available.filter(capture => pattern.test(capture.file));
      mode = 'filename_regex';
    }
    if (!selected.length) throw new Blocked('--include matched no real capture plan');
  }
  const chosen = new Set(selected.map(capture => capture.file));
  setupEvidence.selection = {
    engines, include: args.include ?? null, mode,
    availablePlans: available.length, selectedPlans: selected.length,
    selectedFiles: selected.map(capture => capture.file),
    excludedBySelection: available.filter(capture => !chosen.has(capture.file)).map(capture => capture.file),
    fullReferenceCoverage: selected.filter(capture => capture.referenceFile).length === manifest.captures.length,
    bothEnginesSelected: engines.length === 2,
    fullAvailableSuiteSelected: selected.length === available.length && engines.length === 2,
    exclusionMeaning: 'Outside this explicitly selected run; not executed, not skipped as passed',
  };
  return selected;
}

async function recordScreenshotContract() {
  // Read the actual installed primary source. A changed screenshotter contract
  // must be inspected before accepting its component rasterization as 2x.
  const packageFile = nodeRequire.resolve('playwright-core/package.json');
  const packageMetadata = JSON.parse(await fs.readFile(packageFile, 'utf8'));
  const implementationFile = path.join(path.dirname(packageFile), 'lib/coreBundle.js');
  let source;
  try { source = await fs.readFile(implementationFile, 'utf8'); }
  catch (error) { throw new Blocked('Cannot inspect installed Playwright screenshot rounding: ' + error.message); }
  const normalized = source.replace(/\s+/g, ' ');
  const roundingBody = 'static enclosingIntRect(rect) { const x = Math.floor(rect.x + 1e-3); ' +
    'const y = Math.floor(rect.y + 1e-3); const x2 = Math.ceil(rect.x + rect.width - 1e-3); ' +
    'const y2 = Math.ceil(rect.y + rect.height - 1e-3); return { x, y, width: x2 - x, height: y2 - y }; }';
  const sourceVerified = normalized.includes(roundingBody) &&
    normalized.includes('documentRect.x += scrollOffset.x; documentRect.y += scrollOffset.y;') &&
    normalized.includes('helper.enclosingIntRect(documentRect)');
  setupEvidence.screenshotRounding = {
    packageFile, packageVersion: packageMetadata.version,
    implementationFile, implementationSha256: sha(source), sourceVerified,
    cssRect: 'floor(x+0.001), floor(y+0.001), ceil(x+width-0.001), ceil(y+height-0.001)',
    documentCoordinates: 'locator.boundingBox + main window.scrollX/scrollY',
    pixelDimensions: 'exact integer CSS enclosing width/height multiplied by deviceScaleFactor 2',
    tolerancePixels: 0,
  };
  if (!sourceVerified) throw new Blocked('Installed Playwright element rounding differs from the inspected contract');
}

async function fetchJSON(url, options = {}) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(args.timeout) });
  const contentType = response.headers.get('content-type') || '';
  if (!contentType.includes('application/json')) throw new Blocked('Expected real JSON from ' + url);
  const data = await response.json();
  if (!response.ok) throw new Blocked('HTTP ' + response.status + ': ' + JSON.stringify(data));
  return data;
}

async function rpc(operation, payload = {}) {
  const start = Date.now();
  const envelope = await fetchJSON(args.baseUrl + '/__aexus_rpc', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ operation, payload }),
  });
  rpcLog.push({ case: activeCase?.key ?? null, database: expectedDB,
    operation, payload, ok: envelope.ok, error: envelope.error,
    elapsedMs: Date.now() - start, responseSha256: sha(JSON.stringify(envelope)), at: now() });
  if (envelope.ok !== true || !Object.hasOwn(envelope, 'data')) {
    throw new Blocked('Real RPC failed: ' + operation + ' ' + JSON.stringify(envelope.error));
  }
  return envelope.data;
}

async function verifyStatus() {
  const status = await rpc('status');
  if (!status || typeof status.databasePath !== 'string') throw new Blocked('status lacks actual databasePath');
  const actual = await fs.realpath(status.databasePath);
  if (actual !== expectedDB) throw new Blocked('RPC database differs from required isolated --db');
  if (status.schemaVersion !== 7 || String(status.journalMode).toLowerCase() !== 'wal' ||
      !status.counts || typeof status.counts !== 'object') {
    throw new Blocked('Real status did not establish Schema v7 + WAL + counts');
  }
  if (typeof status.attachmentsPath !== 'string') throw new Blocked('status lacks attachmentsPath');
  const actualAttachments = await fs.realpath(status.attachmentsPath);
  if (!inside(actualAttachments, path.dirname(expectedDB))) {
    throw new Blocked('RPC attachments directory is outside the isolated DB directory');
  }
  safetyVerified = true;
  return status;
}

const catalogs = {};
async function preflight() {
  setupEvidence.health = await fetchJSON(args.bridgeUrl + '/__aexus_health');
  if (setupEvidence.health.bridge !== true || setupEvidence.health.rustProcessAlive !== true) {
    throw new Blocked('Bridge does not report a live real Rust session');
  }
  setupEvidence.status = await verifyStatus();
  const snapshot = await rpc('catalog.snapshot');
  if (!snapshot || !Array.isArray(snapshot.notes) || !Array.isArray(snapshot.pages) ||
      !Array.isArray(snapshot.folders) || !snapshot.notes.length) {
    throw new Blocked('Real fixture workspace is missing/nonconforming; nothing will be fabricated');
  }
  setupEvidence.workspace = {
    revision: snapshot.revision, counts: snapshot.counts,
    notes: snapshot.notes.map(item => ({ id: item.id, title: item.title })),
    pages: snapshot.pages.map(item => ({ id: item.id, title: item.title, linkedNoteId: item.linkedNoteId })),
    folders: snapshot.folders.map(item => ({ id: item.id, name: item.name })),
  };
  const operations = {
    note: 'note.list', page: 'pages.list', pad: 'canvas.list',
    map: 'topology.list', database: 'workspace.database.list',
  };
  for (const [kind, operation] of Object.entries(operations)) {
    try {
      const list = await rpc(operation);
      if (!Array.isArray(list)) throw new Blocked(operation + ' is not an array');
      catalogs[kind] = list;
    } catch (error) { catalogs[kind] = { blocked: String(error.message || error) }; }
  }
  originalSettings = await rpc('settings.get');
  if (!originalSettings || Array.isArray(originalSettings) || typeof originalSettings !== 'object') {
    throw new Blocked('settings.get did not return actual preferences');
  }
  const evidence = { health: setupEvidence.health, status: setupEvidence.status,
    workspace: setupEvidence.workspace, catalogs: { ...catalogs }, database: expectedDB };
  if (activeCase) activeCase.backendPreflight = evidence;
  await fs.writeFile(path.join(activeCase?.directory || output, 'backend_preflight.json'), json(evidence));
}

function chooseEntity(kind, preferred, overrideKey) {
  const list = catalogs[kind];
  if (!Array.isArray(list)) throw new Blocked(kind + ' catalog unavailable: ' + JSON.stringify(list));
  const explicit = entities[overrideKey || kind + 'Id'];
  const ui = activeReferenceState;
  const referenceId = ({ note: ui?.navigation?.selectedNoteID,
    page: ui?.workspace?.activePageID,
    pad: ui?.drawio?.activeDiagramID || ui?.drawio?.canvasDiagramID,
    map: ui?.topology?.activeMapID,
    database: ui?.workspace?.activeDatabaseID ||
      (ui?.workspace?.activePageID && ui?.workspace?.inlineDatabaseIDs?.length === 1 ? ui.workspace.inlineDatabaseIDs[0] : null) ||
      ui?.workspace?.selectedDatabaseID,
  })[kind];
  const id = explicit || referenceId || preferred;
  if (id) {
    const matches = list.filter(item => String(item.id).toLowerCase() === String(id).toLowerCase() ||
      (kind === 'page' && String(item.linkedNoteId).toLowerCase() === String(id).toLowerCase()));
    if (matches.length === 1) return { entity: matches[0], source: explicit ? 'explicit_entities_argument' :
      referenceId ? 'per_capture_reference_ui_state' : 'reference_manifest_id' };
    throw new Blocked('Cannot resolve exact ' + kind + ' fixture ID ' + id);
  }
  if (activeReferenceState) throw new Blocked('Per-capture UI state has no exact ' + kind + ' selection; no arbitrary entity will be substituted');
  if (list.length === 1) return { entity: list[0], source: 'only_actual_entity_in_fixture_catalog' };
  throw new Blocked('Ambiguous/missing ' + kind + ' fixture; supply --entities. Actual IDs: ' +
    list.map(item => item.id).join(', '));
}

async function assertVisible(locator, description) {
  await locator.waitFor({ state: 'visible', timeout: args.timeout });
  ensure(await locator.count() === 1, description + ' is ambiguous');
}
async function click(locator, description, result) {
  await assertVisible(locator, description);
  ensure(await locator.isEnabled(), description + ' is disabled');
  await locator.click();
  result.actions.push({ kind: 'real_UI_click', description });
}
// WebKit's locator-click interceptor can throw in injected expectHitTarget while a settings dialog opens.
// Use a physical pointer at the verified center of the actual control. Keep all pageerror checks enabled.
async function clickSettingsControl(page, locator, description, result) {
  await assertVisible(locator, description);
  await settle(page);
  await locator.scrollIntoViewIfNeeded();
  const rect = await locator.boundingBox();
  ensure(rect && [rect.x, rect.y, rect.width, rect.height].every(Number.isFinite) &&
    rect.width > 0 && rect.height > 0, description + ' has no finite hit area');
  const point = { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 };
  ensure(Number.isFinite(point.x) && Number.isFinite(point.y), description + ' center is not finite');
  const hit = await locator.evaluate((button, { x, y }) => {
    const current = button.getBoundingClientRect();
    return button.isConnected && !button.disabled && button.getAttribute('aria-disabled') !== 'true' &&
      Math.abs(current.left + current.width / 2 - x) < 0.5 &&
      Math.abs(current.top + current.height / 2 - y) < 0.5 &&
      button.contains(document.elementFromPoint(x, y));
  }, point);
  ensure(hit && await locator.isEnabled(), description + ' center moved or is not interactive');
  await page.mouse.click(point.x, point.y);
  result.actions.push({ kind: 'real_UI_click', description, method: 'verified_mouse_center', rect, point });
}
async function settle(page) {
  await page.evaluate(async () => {
    if (document.fonts) await document.fonts.ready;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  });
}
async function navigate(page, section, id, result) {
  await page.evaluate(async ({ section, id, navigation }) => {
    const store = await import('/src/store/index.ts');
    await store.flushWorkspaceChanges();
    const state = store.useWorkspaceStore.getState();
    state.setSidebarVisible(navigation?.sidebarExpanded ?? true);
    state.setFocusMode(navigation?.focusMode ?? false);
    state.setGlobalSearchOpen(false); state.setInspectorVisible(false);
    state.navigateTo(section, id);
  }, { section, id, navigation: activeReferenceState?.navigation ?? null });
  result.actions.push({ kind: 'test_control', module: '/src/store/index.ts',
    methods: ['flushWorkspaceChanges', 'navigateTo', 'setSidebarVisible', 'setFocusMode',
      'setGlobalSearchOpen', 'setInspectorVisible'], section, id });
  await page.locator('.ax-app[data-section="' + section + '"]').waitFor({ state: 'visible' });
}
async function notesScreen(page, capture, result) {
  const chosen = chooseEntity('note', capture.selectedNoteID || manifest.primaryNoteID);
  result.fixture = { kind: 'note', id: chosen.entity.id, source: chosen.source };
  const note = await rpc('note.get', { id: chosen.entity.id });
  if (note.isLocked && !note.isUnlocked) throw new Blocked('Selected reference fixture note is locked');
  await navigate(page, 'notes', chosen.entity.id, result);
  await assertVisible(page.locator('.ax-note-pane'), 'Actual note pane');
  ensure((await page.locator('.ax-note-pane').getAttribute('aria-label')) === note.title,
    'Rendered note identity/title differs from the actual backend');
  await assertVisible(page.locator('.ax-note-editor-scroll'), 'Actual note editor');
  ensure((await page.locator('.ax-note-editor-scroll').innerText()).trim().length > 0,
    'Reference note content has not rendered');
  return note;
}

function classify(capture) {
  const file = capture.file;
  if (capture.smoke === 'database') return 'database';
  if (file.startsWith('01_')) return 'notes';
  if (file.startsWith('02_notion_')) return 'page';
  if (file.startsWith('02b_slash_menu_')) return 'slash';
  if (file.startsWith('db_')) return 'database';
  if (file.startsWith('03')) return 'pad';
  if (file.startsWith('04') || file.startsWith('05_') || file.startsWith('06_')) return 'map';
  if (file.startsWith('07')) return 'inspector';
  if (file.startsWith('08')) return 'search';
  if (file.startsWith('09')) return 'menu';
  if (file.startsWith('10_settings_')) return 'settings';
  if (file.startsWith('11_attachments_')) return 'attachments';
  if (file.startsWith('12_trash_')) return 'trash';
  return 'unimplemented_in_this_smoke_driver';
}

function captureViewport(capture) {
  const standalone = Boolean(capture.component && capture.component !== 'MainWorkspaceView') ||
    ['slash', 'menu', 'settings'].includes(classify(capture));
  if (!standalone) return { width: capture.width,
    height: capture.height + (capture.component === 'MainWorkspaceView' ? 48 : 0) };
  const base = manifest.captures.find(item => item.file === '01_notes_light.png');
  const boundedMenu = capture.file.startsWith('09b_') && classify(capture) === 'menu';
  // Swift standalone component dimensions are not native window dimensions.
  // Render the actual application at desktop width; capture only its real DOM
  // component. The bounded-height reference deliberately retains a real short
  // viewport stress case, never a CSS max-height override or synthetic padding.
  return {
    width: Math.max(860, base.width, capture.width),
    height: boundedMenu ? capture.height : Math.max(720, base.height, capture.height),
  };
}

async function fitReferenceWorkspace(page, capture, result) {
  if (capture.component !== 'MainWorkspaceView') return;
  const workspace = page.locator('.ax-app > .ax-workspace');
  await assertVisible(workspace, 'Actual application workspace content');
  const desired = capture.scope?.bounds || { x: 0, y: 0, width: capture.width, height: capture.height };
  const adjustments = [];
  let bounds;
  for (let attempt = 0; attempt < 3; attempt += 1) {
    await settle(page);
    bounds = await workspace.boundingBox();
    ensure(bounds && bounds.width > 0 && bounds.height > 0, 'Actual workspace has no measurable content bounds');
    const viewport = page.viewportSize();
    if (bounds.width === desired.width && bounds.height === desired.height) break;
    const next = {
      width: viewport.width + Math.ceil(desired.width - bounds.width),
      height: viewport.height + Math.ceil(desired.height - bounds.height),
    };
    ensure(Number.isInteger(next.width) && Number.isInteger(next.height) && next.width >= 860 && next.height > 0,
      'Reference content cannot be reached by an ordinary desktop viewport resize');
    adjustments.push({ before: viewport, measuredWorkspace: bounds, next });
    await page.setViewportSize(next);
  }
  await settle(page);
  bounds = await workspace.boundingBox();
  result.viewport = page.viewportSize();
  result.workspaceGeometry = {
    selector: '.ax-app > .ax-workspace', bounds, desiredReferenceBounds: desired,
    appViewport: result.viewport, adjustments,
    exactLogicalSizeMatch: bounds?.width === desired.width && bounds?.height === desired.height,
    candidateToolbar: await page.locator('.ax-toolbar').boundingBox(),
    nativeToolbarReferenceCoverage: 'NOT_CAPTURED',
    referenceScope: capture.scope ?? { kind: 'source-view-content', sourceView: 'MainWorkspaceView',
      nativeToolbarIncluded: false, nativeWindowChromeIncluded: false },
    method: 'Resize only the real browser viewport using measured app content; keep all toolbar and portal DOM intact',
  };
  ensure(result.workspaceGeometry.exactLogicalSizeMatch,
    'Real workspace logical bounds do not match the declared reference content scope');
}

async function visibleOverlayGeometry(page, bounds) {
  return page.evaluate(workspace => Array.from(document.querySelectorAll(
    '.ax-dialog,.ax-sidebar-menu,.ax-floating-menu,.ax-inspector-drawer'
  )).filter(node => node.getClientRects().length && getComputedStyle(node).visibility !== 'hidden')
    .map(node => {
      const rect = node.getBoundingClientRect();
      const item = { x: rect.x, y: rect.y, width: rect.width, height: rect.height };
      return { tag: node.tagName, classes: node.className, role: node.getAttribute('role'),
        bounds: item, workspaceRelativeBounds: { ...item, x: rect.x - workspace.x, y: rect.y - workspace.y },
        fullyInsideWorkspace: rect.left >= workspace.x && rect.top >= workspace.y &&
          rect.right <= workspace.x + workspace.width && rect.bottom <= workspace.y + workspace.height };
    }), bounds);
}

async function flushRealDraft(page, result, purpose) {
  await page.evaluate(async () => {
    const store = await import('/src/store/index.ts');
    await store.flushWorkspaceChanges();
  });
  result.actions.push({ kind: 'test_control', module: '/src/store/index.ts',
    method: 'flushWorkspaceChanges', purpose });
}

async function utilityScreen(page, capture, result, kind) {
  // In the Swift Trash captures, selectedNoteID is already deleted. Keep it out of
  // active Notes navigation and resolve it only against typed rows from trash.list.
  if (kind === 'attachments') {
    await notesScreen(page, { ...capture, selectedNoteID: manifest.primaryNoteID }, result);
  } else {
    await navigate(page, 'notes', null, result);
  }
  const selectedNoteID = activeReferenceState?.navigation?.selectedNoteID ?? capture.selectedNoteID ?? null;
  let deletedNote = null;
  await click(page.getByRole('button', { name: /^(更多视图|More Views)$/ }),
    'Activity rail More Views', result);
  const menu = page.locator('.ax-sidebar-menu');
  await assertVisible(menu, 'Actual utility dropdown');
  await click(menu.getByRole('menuitemcheckbox', { name: kind === 'attachments'
    ? /附件中心|Attachments/ : /最近删除|Recently Deleted/ }), 'Navigate to ' + kind, result);
  await page.locator('.ax-app[data-section="' + kind + '"]').waitFor({ state: 'visible' });
  const root = page.locator(kind === 'attachments' ? '.ax-attachment-workspace' : '.ax-trash-workspace');
  await assertVisible(root, 'Actual ' + kind + ' workspace');
  const operation = kind === 'attachments' ? 'attachment.list' : 'trash.list';
  const rows = await rpc(operation);
  ensure(Array.isArray(rows), operation + ' did not return an actual array');
  let visibleRows = rows;
  if (kind === 'attachments') {
    const snapshot = await rpc('catalog.snapshot');
    ensure(Array.isArray(snapshot.notes), 'Attachment visibility needs the actual note catalog');
    const owners = new Map(snapshot.notes.map(note => [note.id, note]));
    visibleRows = rows.filter(item => {
      const owner = owners.get(item.noteId);
      return owner && owner.isLocked !== true && owner.isDeleted !== true;
    });
    const categories = page.locator('.ax-attachments-sidebar .ax-attachment-categories');
    const all = categories.locator('button.ax-attachment-category').filter({
      has: page.locator('.ax-attachment-category-text strong').filter({ hasText: /^(全部附件|All Attachments)$/ }),
    });
    await all.waitFor({ state: 'visible' });
    ensure(await all.count() === 1, 'Expected one All Attachments sidebar filter');
    if (await all.getAttribute('aria-pressed') !== 'true') await click(all, 'Show all attachment kinds', result);
    await root.getByRole('textbox', { name: /^(搜索附件|Search Attachments)$/ }).fill('');
    result.actions.push({ kind: 'real_UI_input', value: '', purpose: 'clear attachment search' });
  } else {
    const all = page.locator('.ax-trash-sidebar .ax-trash-filters').getByRole('button', { name: /^(全部|All)\s*\d*$/ });
    if (await all.getAttribute('aria-pressed') !== 'true') await click(all, 'Show all trash kinds', result);
    ensure(rows.every(row => ['notes', 'notion'].includes(row.kind) && row.isDeleted === true),
      'Trash contains an unsupported kind or a non-deleted record');
    if (selectedNoteID) {
      const matches = rows.filter(row => row.kind === 'notes' && row.isDeleted === true &&
        typeof row.id === 'string' && row.id.toLowerCase() === selectedNoteID.toLowerCase());
      if (matches.length !== 1) throw new Blocked('Cannot resolve a unique typed deleted note in trash.list for ' + selectedNoteID);
      deletedNote = matches[0];
    }
  }
  await root.locator('.ax-loading-state').waitFor({ state: 'hidden' });
  const itemSelector = kind === 'attachments' ? '.ax-attachment-tile' : '.ax-trash-row';
  if (visibleRows.length) {
    await root.locator(itemSelector).first().waitFor({ state: 'visible' });
    await page.waitForFunction(({ selector, count }) => document.querySelectorAll(selector).length === count,
      { selector: (kind === 'attachments' ? '.ax-attachment-workspace ' : '.ax-trash-workspace ') + itemSelector,
        count: visibleRows.length });
    const actualNames = await root.locator(itemSelector + ' strong').allTextContents();
    const fallback = manifest.language === 'zhHans' ? '无标题' : 'Untitled';
    const expectedNames = visibleRows.map(item => kind === 'attachments' ? String(item.filename || '') : String(item.title || fallback));
    ensure(canonical(actualNames.slice().sort()) === canonical(expectedNames.sort()),
      'Rendered ' + kind + ' item identities/titles differ from the real backend');
    if (deletedNote) {
      const name = String(deletedNote.title || fallback);
      if (rows.filter(row => row.kind === 'notes' && String(row.title || fallback) === name).length !== 1) {
        throw new Blocked('Duplicate deleted-note titles prevent unique UI verification of ' + deletedNote.id);
      }
      const group = root.locator('.ax-trash-group').filter({ has: page.getByRole('heading', { name: /^(笔记|Notes)/ }) });
      const titles = await group.locator('.ax-trash-row strong').allTextContents();
      ensure(titles.filter(title => title === name).length === 1, 'Exact deleted note is missing from the visible Notes trash group');
      result.deletedNoteEvidence = { referenceId: selectedNoteID, id: deletedNote.id, kind: deletedNote.kind,
        isDeleted: deletedNote.isDeleted, title: name, source: 'trash.list', uiEvidence: 'unique title in Notes group' };
    }
  } else {
    await assertVisible(root.locator('.ax-empty-state'), 'Actual backend-confirmed empty ' + kind + ' state');
    ensure(await root.locator(itemSelector).count() === 0, 'Empty utility state contains rendered records');
  }
  result.fixture = { kind, source: 'real_RPC_catalog', operation,
    totalCount: rows.length, eligibleCount: visibleRows.length,
    renderedCount: await root.locator(itemSelector).count(),
    ids: visibleRows.map(item => item.id), state: visibleRows.length ? 'actual_entries' : 'actual_empty_state' };
  result.referenceState = {
    source: REFERENCE_AUDIT, sidebarTab: capture.sidebarTab, centerMode: capture.centerMode,
    selectedNoteID,
    candidateComposition: kind === 'attachments' ? 'AttachmentView + AttachmentsSidebar' : 'TrashView + TrashSidebar',
    pixelOrCompositionParityClaimed: false,
  };
}

async function slashScreen(page, capture, result, restoreTasks) {
  const pageReference = manifest.captures.find(item => item.file === '02_notion_page_light.png');
  const chosen = chooseEntity('page', capture.selectedNoteID || pageReference?.selectedNoteID);
  const original = await rpc('pages.get', { id: chosen.entity.id });
  ensure(original && original.id === chosen.entity.id && Array.isArray(original.blocks),
    'Slash interaction needs an actual existing block document');
  if (original.isDeleted) throw new Blocked('Slash fixture page is deleted');
  await navigate(page, 'pages', chosen.entity.id, result);
  await assertVisible(page.locator('.ax-block-page'), 'Actual block page editor for slash commands');
  ensure(await page.locator('.ax-page-title').inputValue() === original.title,
    'Slash fixture identity differs from the actual backend');
  const originalFile = path.join(output, result.engine + '_slash_original_page.json');
  await fs.writeFile(originalFile, json(original));
  result.fixture = { kind: 'page', id: chosen.entity.id, source: chosen.source,
    originalSnapshot: originalFile, originalContentSha256: sha(canonical(pageContent(original))) };
  result.fixtureRestoration = { status: 'PENDING', scope: 'original blocks and all non-updatedAt page fields',
    originalUpdatedAt: original.updatedAt, updatedAtMayAdvance: true };
  // Register cleanup before the first UI mutation; even a later missing control
  // or screenshot failure must not leave the temporary block in the copied DB.
  restoreTasks.push(async () => {
    await verifyStatus();
    const current = await rpc('pages.get', { id: original.id });
    if (canonical(current.blocks) !== canonical(original.blocks)) {
      ensure(Number.isFinite(current.updatedAt), 'Page restore has no finite CAS token');
      await rpc('pages.update', { id: original.id, blocks: original.blocks,
        expectedUpdatedAt: current.updatedAt, duringEditing: true });
    }
    const restored = await rpc('pages.get', { id: original.id });
    const same = canonical(pageContent(restored)) === canonical(pageContent(original));
    result.fixtureRestoration = { ...result.fixtureRestoration, status: same ? 'RESTORED' : 'FAILED',
      restoredContentSha256: sha(canonical(pageContent(restored))), restoredUpdatedAt: restored.updatedAt };
    ensure(same, 'Slash cleanup did not restore the original page content exactly (updatedAt excluded)');
  });
  const originalIds = await page.locator('.ax-block-row').evaluateAll(nodes => nodes.map(node => node.dataset.blockId));
  await click(page.getByRole('button', { name: /^(在页面末尾添加块|Add block at end of page)$/ }),
    'Append temporary paragraph through the real block-page editor', result);
  await page.waitForFunction(ids => {
    const rows = Array.from(document.querySelectorAll('.ax-block-row'));
    return rows.filter(node => !ids.includes(node.dataset.blockId)).length === 1;
  }, originalIds);
  const newIds = await page.locator('.ax-block-row').evaluateAll((nodes, ids) =>
    nodes.map(node => node.dataset.blockId).filter(id => !ids.includes(id)), originalIds);
  ensure(newIds.length === 1 && newIds[0], 'Actual UI did not append exactly one identifiable block');
  const escaped = await page.evaluate(id => CSS.escape(id), newIds[0]);
  const input = page.locator('[data-block-input="' + escaped + '"][contenteditable="true"]');
  await click(input, 'Focus the actual new paragraph', result);
  await input.press('/');
  result.actions.push({ kind: 'real_UI_key', key: '/', targetBlockId: newIds[0] });
  const menu = page.locator('.ax-slash-menu');
  await assertVisible(menu, 'Actual slash command listbox');
  ensure((await input.innerText()).trim() === '/', 'Slash input did not reach the real block editor');
  const options = menu.getByRole('option');
  ensure(await options.count() > 1, 'Slash menu has fewer than two real commands');
  await input.press('ArrowDown');
  result.actions.push({ kind: 'real_UI_key', key: 'ArrowDown',
    purpose: 'match reference selectedIndex 1, query empty' });
  await page.waitForFunction(() => document.querySelectorAll('.ax-slash-menu [role="option"]')[1]?.getAttribute('aria-selected') === 'true');
  const bounds = await menu.boundingBox();
  ensure(bounds && bounds.x >= 0 && bounds.y >= 0 &&
    bounds.x + bounds.width <= result.viewport.width + 0.5 && bounds.y + bounds.height <= result.viewport.height + 0.5,
    'Actual slash menu is clipped outside the viewport');
  await flushRealDraft(page, result, 'await actual slash-trigger save before capture');
  const persisted = await rpc('pages.get', { id: original.id });
  const block = persisted.blocks?.find(item => item.id === newIds[0]);
  ensure(block?.text === '/', 'The real slash-trigger block was not persisted by the backend');
  result.slash = { query: '', selectedIndex: 1, commandCount: await options.count(),
    commandLabels: await options.locator('strong').allTextContents(), temporaryBlockId: newIds[0],
    referenceStateSource: REFERENCE_AUDIT, referenceCategory: 'all', referencePadding: 24,
    candidatePaddingSynthesized: false, persistenceVerified: true };
  result.captureTarget = '.ax-slash-menu';
  result.captureKind = 'component';
}

async function applyReferencePadZoom(page, frame, referencePad, result) {
  const percent = referencePad?.zoomPercent;
  if (!Number.isFinite(percent)) throw new Blocked('Reference Pad zoomPercent was not exposed as a finite number');
  const scale = percent / 100;
  if (scale < 0.2 || scale > 4) throw new Blocked('Reference Pad zoom is outside production setZoomScale limits');
  // PadWorkspace schedules fitCanvas 140ms after code/note split changes.
  // Allow that actual layout effect to finish, then use the same production
  // bridge setter used by PadToolbar's reset control; no CSS transform is applied.
  await settle(page);
  await page.waitForTimeout(180);
  const applied = await frame.evaluate(value => {
    const bridge = window.AexusDrawioBridge;
    if (typeof bridge?.setZoomScale !== 'function') return { supported: false };
    const accepted = bridge.setZoomScale(value);
    return { supported: true, accepted, observedScale: bridge.ui?.editor?.graph?.view?.scale };
  }, scale);
  if (!applied.supported) throw new Blocked('Actual offline production bridge does not expose setZoomScale');
  ensure(applied.accepted === true, 'Production Draw.io zoom setter rejected the reference zoom');
  await frame.waitForFunction(value => window.AexusDrawioBridge?.ui?.editor?.graph?.view?.scale === value,
    scale, { timeout: args.timeout });
  await page.waitForFunction(value => document.querySelector('.pad-zoom-value')?.textContent?.trim() === String(value) + '%',
    percent, { timeout: args.timeout });
  result.actions.push({ kind: 'test_control', source: 'Resources/drawio-bridge/PostConfig.js:setZoomScale',
    publicProductionMethod: 'window.AexusDrawioBridge.setZoomScale', arguments: [scale],
    purpose: 'Reproduce the actual per-capture reference zoom with the real graph and production chrome notification' });
  result.drawio.zoom = {
    referencePercent: percent, requestedScale: scale, observedScale: applied.observedScale,
    toolbarText: await page.locator('.pad-zoom-value').innerText(),
    referencePrecision: 'Published integer percentage; an unexposed sub-percent reference scale is not claimed',
    persistedDocumentContentRewrittenByHarness: false,
  };
}

async function verifyReferencePadZoom(page, result) {
  if (!result.drawio?.zoom) return;
  const iframe = await page.locator('.pad-drawio-frame').elementHandle();
  const frame = iframe ? await iframe.contentFrame() : null;
  ensure(frame, 'Real Draw.io iframe disappeared before final zoom verification');
  const observedScale = await frame.evaluate(() => window.AexusDrawioBridge?.ui?.editor?.graph?.view?.scale);
  const toolbarText = (await page.locator('.pad-zoom-value').innerText()).trim();
  result.drawio.zoom.afterCapture = { observedScale, toolbarText, verifiedAt: now() };
  ensure(observedScale === result.drawio.zoom.requestedScale &&
    toolbarText === String(result.drawio.zoom.referencePercent) + '%',
  'Pad reference zoom drifted during capture; no visual-state pass is allowed');
}

async function performScreen(page, capture, result, restoreTasks) {
  const kind = classify(capture);
  result.screenKind = kind;
  if (kind === 'unimplemented_in_this_smoke_driver') {
    throw new Blocked('No source-backed real interaction driver for unknown reference ' + capture.file);
  }
  if (kind === 'attachments' || kind === 'trash') {
    await utilityScreen(page, capture, result, kind);
    return;
  }
  if (kind === 'slash') {
    await slashScreen(page, capture, result, restoreTasks);
    return;
  }
  if (['notes', 'inspector', 'search', 'menu', 'settings'].includes(kind)) {
    const note = await notesScreen(page, capture, result);
    if (kind === 'inspector') {
      await click(page.locator('.ax-toolbar').getByRole('button', { name: /^(笔记检查器|切换右侧检查器|Toggle Right Inspector|Note Inspector)(?:\s*\([^)]+\))?$/ }),
        'Toolbar inspector', result);
      await assertVisible(page.locator('.ax-note-inspector'), 'Real Inspector');
      ensure(await page.locator('.ax-inspector-section').count() >= 6, 'Inspector has fewer than six sections');
      if (capture.file.includes('drawer')) await assertVisible(page.locator('.ax-inspector-drawer'), 'Narrow-window Inspector drawer');
    }
    if (kind === 'search') {
      await click(page.getByRole('button', { name: /^(全局搜索|Global Search)$/ }), 'Global Search', result);
      const input = page.getByRole('combobox', { name: /^(搜索|Search)$/ });
      await assertVisible(input, 'Real global search input');
      const referenceSearch = activeReferenceState?.search;
      if (referenceSearch) {
        if (typeof referenceSearch.query !== 'string') {
          throw new Blocked('Reference search query was not exposed/observed; no substitute query will be invented');
        }
        // The empty reference is first-open with no pointer or key input in the overlay.
        // Clicking the active tab while results load can leave the pointer over a newly
        // laid-out option, legitimately firing its hover handler and changing selection.
        const query = entities.searchQuery ?? referenceSearch.query;
        const initialQuery = await input.inputValue();
        const firstOpen = query === '' && (referenceSearch.category || 'all') === 'all';
        if (firstOpen) ensure(initialQuery === '', 'First-open search unexpectedly carried a previous query');
        if (initialQuery !== query) await input.fill(query);
        ensure(await input.inputValue() === query, 'Actual search input did not match reference');
        result.actions.push({ kind: initialQuery === query ? 'real_UI_observation' : 'real_UI_input', value: query,
          purpose: 'match per-capture search state', referenceProvenance: referenceSearch.queryProvenance,
          overriddenByEntities: entities.searchQuery !== undefined });
        const categories = { all: /^(全部|All)$/, notes: /^Notes$/, pad: /^Pad$/, map: /^Map$/,
          attachments: /^(附件|Attachments)$/, commands: /^(命令|Commands)$/ };
        const category = referenceSearch.category || 'all';
        if (!categories[category]) throw new Blocked('Unknown real reference search category: ' + JSON.stringify(category));
        // Both the Swift overlay and the real React app switch to commands on the ">" prefix.
        // Enter on the old category strip bubbled to the overlay and ran its first command.
        // Do not execute a command or add a visible scope chip while recreating the palette.
        const host = page.locator('.ax-omni-search');
        const prefixMode = query.trimStart().startsWith('>');
        const usesScopeMenu = await host.getAttribute('data-category') !== null;
        const activeCategory = async () => {
          if (usesScopeMenu) return host.getAttribute('data-category');
          const active = host.locator('.ax-omni-categories button[aria-pressed="true"]');
          await assertVisible(active, 'Active search category');
          const title = (await active.innerText()).trim();
          return Object.keys(categories).find(key => categories[key].test(title)) || null;
        };
        const before = await activeCategory();
        if (firstOpen) ensure(before === 'all', 'First-open search did not default to All');
        if (!prefixMode && before !== category) {
          if (usesScopeMenu) {
            const scope = /^(搜索范围|Search Scope)$/;
            await click(host.getByRole('button', { name: scope }), 'Open search scope', result);
            await click(page.getByRole('menu', { name: scope }).getByRole('menuitemcheckbox', { name: categories[category] }),
              'Choose actual search scope ' + category, result);
          } else {
            await click(host.locator('.ax-omni-categories').getByRole('button', { name: categories[category] }),
              'Choose actual search category ' + category, result);
          }
        }
        const observed = await activeCategory();
        const mode = await host.getAttribute('data-mode');
        const effectiveCategory = prefixMode ? 'commands' : observed;
        result.searchScopeEvidence = { before, observed, mode, effectiveCategory, referenceCategory: category,
          rawCategoryMatches: observed === category, source: prefixMode ? 'real_command_prefix' : 'actual_search_scope' };
        ensure(effectiveCategory === category, 'Actual effective search category did not match reference');
        if (usesScopeMenu && category === 'commands') ensure(mode === 'commands', 'Search did not enter real command mode');
        result.searchReferenceState = referenceSearch;
      } else if (capture.file.includes('commands')) {
        await input.fill('>');
        result.actions.push({ kind: 'real_UI_input', value: '>', purpose: 'command palette' });
      } else if (capture.file.includes('query')) {
        const query = entities.searchQuery || note.title;
        await input.fill(query);
        result.actions.push({ kind: 'real_UI_input', value: query,
          source: entities.searchQuery ? 'explicit_entities_argument' : 'actual_backend_note_title',
          referenceQueryConfirmed: Boolean(entities.searchQuery) });
      }
      await page.locator('#ax-search-results[aria-busy="false"]').waitFor({ state: 'visible' });
      const options = page.locator('#ax-search-results [role="option"]');
      ensure(await options.count() > 0, 'Search/commands returned no real UI results for the fixture');
      if (referenceSearch?.category === 'commands') {
        const commands = await options.evaluateAll(nodes => nodes.map(node => ({
          title: node.querySelector('strong')?.textContent?.trim(),
          badge: node.querySelector('.ax-omni-kind')?.textContent?.trim(),
        })));
        result.searchCommandRows = commands;
        ensure(commands.every(row => row.title && /^(命令|Command)$/.test(row.badge)),
          'Command mode returned rows without command labels');
        if ((await input.inputValue()).trim() === '>') {
          ensure(commands.length === 6 && new Set(commands.map(row => row.title)).size === 6,
            'Unfiltered palette did not show the six distinct reference commands');
        }
      }
      if (referenceSearch && Number.isInteger(referenceSearch.selectedIndex)) {
        ensure(referenceSearch.selectedIndex >= 0 && referenceSearch.selectedIndex < await options.count(),
          'Reference search selection index is unavailable in actual results');
        for (let index = 0; index < referenceSearch.selectedIndex; index += 1) await input.press('ArrowDown');
        await settle(page);
        const observation = await options.evaluateAll(nodes => ({
          selectedIndexes: nodes.flatMap((node, index) => node.getAttribute('aria-selected') === 'true' ? [index] : []),
          hoveredIndexes: nodes.flatMap((node, index) => node.matches(':hover') ? [index] : []),
          selectedOptionIds: nodes.filter(node => node.getAttribute('aria-selected') === 'true').map(node => node.id),
        }));
        result.searchSelectionEvidence = { index: referenceSearch.selectedIndex,
          referenceProvenance: referenceSearch.selectionProvenance, candidateObserved: true,
          ...observation, activeDescendant: await input.getAttribute('aria-activedescendant') };
        ensure(observation.selectedIndexes.length === 1 && observation.selectedIndexes[0] === referenceSearch.selectedIndex,
          'Actual search selection did not match reference: ' + JSON.stringify(result.searchSelectionEvidence));
      } else if (referenceSearch) {
        result.searchSelectionEvidence = { referenceStatus: 'STATE_NOT_EXPOSED', candidateSelectedIndexes:
          await options.evaluateAll(nodes => nodes.flatMap((node, index) => node.getAttribute('aria-selected') === 'true' ? [index] : [])) };
      }
    }
    if (kind === 'menu') {
      await click(page.getByRole('button', { name: /^(更多视图|More Views)$/ }), 'Activity rail More Views', result);
      const menu = page.locator('.ax-sidebar-menu');
      await assertVisible(menu, 'Actual utility dropdown');
      const bounds = await menu.boundingBox();
      ensure(bounds && bounds.x >= 0 && bounds.y >= 0 &&
        bounds.x + bounds.width <= result.viewport.width + 0.5 &&
        bounds.y + bounds.height <= result.viewport.height + 0.5, 'Dropdown is clipped outside its viewport');
      ensure(await menu.getByRole('menuitem').count() > 0, 'Dropdown has no real commands');
      result.captureTarget = '.ax-sidebar-menu';
      result.captureKind = 'component';
    }
    if (kind === 'settings') {
      await clickSettingsControl(page, page.getByRole('button', { name: /^(偏好设置|Settings)$/ }), 'Actual Settings', result);
      const dialog = page.locator('.ax-settings-dialog');
      await assertVisible(dialog, 'Settings dialog');
      const tab = /10_settings_(general|editor|lock|data)_/.exec(capture.file)?.[1];
      if (!tab) throw new Blocked('Unknown Settings reference tab');
      const target = dialog.getByRole('tab', { name: settingsTabs[tab] });
      await clickSettingsControl(page, target, 'Settings ' + tab + ' tab', result);
      const selected = dialog.getByRole('tab', { name: settingsTabs[tab], selected: true });
      await assertVisible(selected, 'Selected Settings ' + tab + ' tab');
      const panel = dialog.getByRole('tabpanel', { name: settingsTabs[tab] });
      await assertVisible(panel, 'Actual Settings ' + tab + ' content');
      const tabId = await selected.getAttribute('id'), panelId = await panel.getAttribute('id');
      ensure(tabId && panelId && await selected.getAttribute('aria-controls') === panelId &&
        await panel.getAttribute('aria-labelledby') === tabId, 'Settings tab and panel are not associated');
      result.settingsSelection = { tab, tabId, panelId };
      result.captureTarget = '.ax-settings-dialog';
      result.captureKind = 'component';
    }
    return;
  }
  if (kind === 'page') {
    const chosen = chooseEntity('page', capture.selectedNoteID);
    result.fixture = { kind: 'page', id: chosen.entity.id, source: chosen.source };
    const actualPage = await rpc('pages.get', { id: chosen.entity.id });
    await navigate(page, 'pages', chosen.entity.id, result);
    await assertVisible(page.locator('.ax-pages-workspace article'), 'Actual block page editor');
    const title = page.locator('.ax-page-title');
    await assertVisible(title, 'Actual block-page title field');
    ensure((await title.inputValue()) === actualPage.title,
      'Selected block-page title differs from the actual backend');
    return;
  }
  if (kind === 'database') {
    const empty = capture.file.startsWith('db_01_');
    if (empty && !entities.emptyDatabaseId && !activeReferenceState) {
      throw new Blocked('Empty Timeline reference needs explicit emptyDatabaseId or its per-capture UI state');
    }
    const chosen = chooseEntity('database', undefined, empty ? 'emptyDatabaseId' : 'databaseId');
    result.fixture = { kind: 'database', id: chosen.entity.id, source: chosen.source };
    const uiWorkspace = activeReferenceState?.workspace;
    const configEntry = Object.entries(uiWorkspace?.configsByDatabaseID || {})
      .find(([id]) => id.toLowerCase() === chosen.entity.id.toLowerCase());
    const referenceConfig = configEntry?.[1];
    const view = capture.view || referenceConfig?.activeViewType || ({ '01': 'timeline', '02': 'board', '03': 'timeline',
      '04': 'calendar', '05': 'gallery', '06': 'list' })[/^db_(\d+)/.exec(capture.file)?.[1]];
    if (!VIEW_NAMES[view]) throw new Blocked('Database reference view is unresolved: ' + JSON.stringify(view));
    let databaseRoot;
    if (uiWorkspace?.activePageID && !uiWorkspace.activeDatabaseID) {
      const parent = chooseEntity('page', uiWorkspace.activePageID);
      const actualPage = await rpc('pages.get', { id: parent.entity.id });
      const flatten = blocks => (blocks || []).flatMap(block => [block,
        ...flatten(block.children), ...(block.columns || []).flatMap(column => flatten(column.blocks))]);
      const matches = flatten(actualPage.blocks).filter(block =>
        String(block.inlineDatabaseId).toLowerCase() === chosen.entity.id.toLowerCase());
      if (matches.length !== 1) throw new Blocked('Reference inline database has no unique real parent-page block');
      await navigate(page, 'pages', parent.entity.id, result);
      ensure(await page.locator('.ax-page-title').inputValue() === actualPage.title,
        'Actual inline database parent page differs from the reference');
      const escaped = await page.evaluate(id => CSS.escape(id), matches[0].id);
      databaseRoot = page.locator('[data-block-id="' + escaped + '"] .ax-inline-database .ax-database');
      result.databaseComposition = { kind: 'inline_in_reference_page', parentPageId: actualPage.id, blockId: matches[0].id };
    } else {
      await navigate(page, 'pages', chosen.entity.id, result);
      databaseRoot = page.locator('.ax-database');
      result.databaseComposition = { kind: 'standalone_database' };
    }
    await assertVisible(databaseRoot, 'Actual relational database in its declared reference context');
    if (!originalViewConfigs.has(chosen.entity.id)) {
      const config = await page.evaluate(async id => {
        const api = await import('/src/api/index.ts');
        const domain = await import('/src/components/workspace/domain.ts');
        return domain.normalizeDatabase(await api.request('workspace.database.get', { id })).advancedConfig;
      }, chosen.entity.id);
      originalViewConfigs.set(chosen.entity.id, config);
      result.actions.push({ kind: 'test_control_read', module: '/src/components/workspace/domain.ts',
        method: 'normalizeDatabase', purpose: 'record the actual original DB view config' });
    }
    const tableSmoke = capture.smoke === 'database' && view === 'table';
    let tableTab;
    if (tableSmoke) {
      const current = await rpc('workspace.database.get', { id: chosen.entity.id });
      const tabs = current?.advancedConfig?.viewTabs;
      const matches = Array.isArray(tabs) ? tabs.filter(tab => tab.viewType === 'table') : [];
      if (matches.length !== 1 || !matches[0].id) throw new Blocked('Expected one existing saved Table view in the selected inline database');
      tableTab = matches[0];
    }
    if (!await databaseRoot.locator('.ax-database-content.view-' + view).count()) {
      let target;
      if (tableSmoke) {
        // The Board fixture already contains six saved tabs. Select Table directly:
        // changing Board's layout through View Options would alter the wrong saved tab.
        const name = !tableTab.name || tableTab.name === 'Table' ? VIEW_NAMES.table : tableTab.name;
        target = databaseRoot.locator('.ax-view-tabs').getByRole('button', { name, exact: true });
      } else {
        const selected = databaseRoot.locator('.ax-view-tab.is-selected');
        await selected.hover();
        result.actions.push({ kind: 'real_UI_hover', purpose: 'Reveal the active tab View Options control' });
        await click(selected.getByRole('button', { name: /^(视图选项|View Options)$/ }),
          'Real selected database View Options', result);
        target = page.getByRole('dialog', { name: /^(视图选项|View Options)$/ })
          .getByRole('menuitem', { name: VIEW_NAMES[view] });
      }
      const saved = page.waitForResponse(response => {
        if (!response.url().endsWith('/__aexus_rpc')) return false;
        try {
          const request = response.request().postDataJSON();
          return request?.operation === 'workspace.view.update' && request.payload?.databaseId === chosen.entity.id;
        } catch { return false; }
      });
      saved.catch(() => undefined);
      await click(target, tableSmoke ? 'Select real saved Table tab' : 'Switch database to ' + view, result);
      const response = await saved, envelope = await response.json();
      ensure(response.ok() && envelope.ok === true, 'Database view change was not persisted by real RPC');
    }
    const content = databaseRoot.locator('.ax-database-content.view-' + view + '[aria-busy="false"]');
    await content.waitFor({ state: 'visible' });
    const rows = await rpc('workspace.item.list', { databaseId: chosen.entity.id, includeCompleted: true });
    ensure(Array.isArray(rows), 'Actual database item endpoint is not an array');
    if (empty) ensure(rows.length === 0, 'Empty Timeline fixture contains rows');
    if (tableSmoke) {
      const db = await rpc('workspace.database.get', { id: chosen.entity.id });
      const config = db.advancedConfig;
      ensure(config.activeViewType === 'table' && config.activeViewTabId === tableTab.id,
        'Actual saved Table tab did not persist as the active view');
      const selected = databaseRoot.locator('.ax-view-tab.is-selected button[aria-current="page"]');
      await assertVisible(selected, 'Selected database view tab');
      const label = (await selected.innerText()).trim();
      ensure(!tableTab.name || tableTab.name === 'Table' ? VIEW_NAMES.table.test(label) : label === tableTab.name,
        'Displayed view tab does not match the persisted Table selection');
      const grid = content.getByRole('table', { name: db.title, exact: true });
      await assertVisible(grid, 'Actual Table for selected database');
      ensure(await grid.getByRole('columnheader').count() > 0, 'Table has no real columns');
      const query = await rpc('workspace.query', { databaseId: db.id, config, query: '',
        viewId: tableTab.id, showCompleted: tableTab.showCompleted ?? true });
      ensure(Array.isArray(query.items) && query.items.length > 0, 'Table smoke needs a populated query result');
      const fallback = manifest.language === 'zhHans' ? '无标题' : 'Untitled';
      const expected = query.items.map(item => item.title || fallback);
      const titles = grid.locator('.ax-table-row .ax-table-title');
      await assertVisible(titles.first(), 'First real Table record');
      const rendered = await titles.allTextContents();
      ensure(canonical(rendered.slice().sort()) === canonical(expected.slice().sort()),
        'Rendered Table titles differ from persisted workspace.query results');
      result.tableEvidence = { databaseId: db.id, savedViewId: tableTab.id, selectedLabel: label,
        columns: await grid.getByRole('columnheader').count(), renderedTitles: rendered, queriedIds: query.items.map(item => item.id) };
    }
    result.database = { view, actualItemCount: rows.length, referenceConfig: referenceConfig ?? null,
      referenceSelectionExplicit: Boolean(activeReferenceState || entities[empty ? 'emptyDatabaseId' : 'databaseId']),
      configFieldsNotAsserted: [...(tableSmoke ? [] : ['activeViewTabId']), 'filters', 'sorts', 'summaries', 'widths', 'timelineAnchorDate'] };
    return;
  }
  if (kind === 'pad') {
    const chosen = chooseEntity('pad');
    result.fixture = { kind: 'pad', id: chosen.entity.id, source: chosen.source };
    const actual = await rpc('canvas.get', { id: chosen.entity.id });
    ensure(typeof actual.xmlContent === 'string' && actual.xmlContent.includes('mx'),
      'Pad fixture has no real Draw.io XML');
    await navigate(page, 'pad', chosen.entity.id, result);
    await assertVisible(page.locator('.pad-drawio-frame'), 'Actual offline Draw.io iframe');
    await page.waitForFunction(() => {
      const cover = document.querySelector('.pad-loading-cover');
      return !cover || !cover.getClientRects().length;
    }, null, { timeout: args.timeout });
    const iframe = await page.locator('.pad-drawio-frame').elementHandle();
    const frame = await iframe.contentFrame();
    ensure(frame && frame.url().startsWith(args.baseUrl + '/__aexus_drawio/'),
      'Pad did not load the real loopback offline app');
    await frame.waitForFunction(() => Array.from(document.querySelectorAll('svg')).some(svg => {
      const box = svg.getBoundingClientRect();
      return box.width > 200 && box.height > 150 && svg.querySelectorAll('path,rect,ellipse,text').length > 2;
    }), null, { timeout: args.timeout });
    result.drawio = { url: frame.url(), actualXmlSha256: sha(actual.xmlContent),
      largeSvgWithGraphicsVerified: true };
    const referencePad = activeReferenceState?.drawio;
    if (referencePad?.selectedCellID) {
      const location = { diagramId: chosen.entity.id, cellId: referencePad.selectedCellID };
      await page.evaluate(detail => window.dispatchEvent(new CustomEvent('aexus:locate-pad', { detail })), location);
      result.actions.push({ kind: 'test_control', event: 'aexus:locate-pad', detail: location,
        source: 'src/components/pad/PadWorkspace.tsx + PadController.consumeFocusTarget',
        purpose: 'Select the actual reference Draw.io cell through production navigation' });
      await frame.waitForFunction(id => window.AexusDrawioBridge?.ui?.editor?.graph?.getSelectionCell()?.id === id,
        referencePad.selectedCellID, { timeout: args.timeout });
      result.drawio.selectedCellId = await frame.evaluate(() => window.AexusDrawioBridge.ui.editor.graph.getSelectionCell().id);
      result.actions.push({ kind: 'test_control_read', source: 'Resources/drawio-bridge/PostConfig.js',
        value: result.drawio.selectedCellId, purpose: 'Observe real Draw.io graph selection' });
    }
    if (referencePad?.codePaneVisible ?? /^03[bc]_/.test(capture.file)) {
      const button = page.getByRole('button', { name: /^(画布代码 \(DSL\)|Canvas Code \(DSL\))$/ });
      if (await button.getAttribute('aria-pressed') !== 'true') await click(button, 'Open Pad DSL split', result);
      const source = page.locator('.pad-workspace textarea.pad-code-editor');
      await assertVisible(source, 'Real Pad DSL textarea');
      await page.waitForFunction(input => input.value.includes('aexus-canvas v1'), await source.elementHandle());
      ensure((await source.inputValue()).includes('aexus-canvas v1'), 'Pad DSL split is not populated from real XML');
    }
    if (referencePad?.splitStudioVisible) {
      const toggle = page.getByRole('button', { name: /^(笔记分屏|Split Note Pane)$/ });
      if (await toggle.getAttribute('aria-pressed') !== 'true') await click(toggle, 'Show actual reference Pad note split', result);
      const pane = page.locator('.pad-split-pane:not([hidden])');
      await assertVisible(pane, 'Actual Pad split note pane');
      const noteId = referencePad.effectiveSplitNoteID || referencePad.splitNoteID;
      if (noteId) {
        const note = await rpc('note.get', { id: noteId });
        if (note.isLocked && !note.isUnlocked) {
          const gate = pane.locator('form.pad-note-unlock-card');
          await assertVisible(gate.getByRole('heading', { name: /^(已锁定笔记|Locked Note)$/ }), 'Real private-note mask');
          await assertVisible(gate.locator('input[type="password"]'), 'Bound-note password entry');
          ensure(await pane.locator('.ax-editor-prosemirror').count() === 0, 'Locked Pad note still has an editor');
        } else {
          await assertVisible(pane.locator('.pad-note-pane > header > strong'), 'Actual bound note heading');
          ensure(await pane.locator('.pad-note-pane > header > strong').innerText() === note.title,
            'Actual split note differs from the reference bound note');
        }
        result.drawio.splitNoteId = noteId;
      } else await assertVisible(pane.locator('.pad-note-empty'), 'Actual source-declared empty split note pane');
    }
    if (referencePad) {
      result.drawio.referenceUiState = referencePad;
      await applyReferencePadZoom(page, frame, referencePad, result);
    }
    return;
  }
  if (kind === 'map') {
    const chosen = chooseEntity('map');
    const actual = await rpc('topology.get', { id: chosen.entity.id });
    result.fixture = { kind: 'map', id: chosen.entity.id, source: chosen.source };
    if (!Array.isArray(actual.nodes) || !actual.nodes.length) throw new Blocked('Reference topology fixture has no nodes');
    await navigate(page, 'map', chosen.entity.id, result);
    await page.locator('.map-node').first().waitFor({ state: 'visible' });
    ensure(await page.locator('.map-node').count() === actual.nodes.length, 'Map rendered node count differs from real store');
    const referenceMap = activeReferenceState?.topology;
    const requestedEdge = entities.mapEdgeId || referenceMap?.selectedEdgeID;
    const requestedNode = entities.mapNodeId || referenceMap?.selectedNodeID;
    if (requestedEdge || (!referenceMap && capture.file.startsWith('05_'))) {
      const edge = requestedEdge ? actual.edges.find(item => item.id.toLowerCase() === requestedEdge.toLowerCase())
        : actual.edges.find(item => typeof item.label === 'string' && item.label.trim());
      if (!edge || !edge.label?.trim()) throw new Blocked('No unique real labeled edge for the requested reference selection');
      const label = page.locator('.map-edge-label').filter({ hasText: edge.label });
      await click(label, 'Actual Map edge label', result);
      ensure((await label.getAttribute('class')).includes('is-selected'), 'Map edge selection did not activate');
      result.selectedEdgeId = edge.id;
    } else if (requestedNode || !referenceMap) {
      const node = requestedNode ? actual.nodes.find(item => item.id.toLowerCase() === requestedNode.toLowerCase()) : actual.nodes[0];
      if (!node) throw new Blocked('Requested Map node is absent');
      const escaped = await page.evaluate(value => CSS.escape(value), node.id);
      const card = page.locator('.map-node[data-node-id="' + escaped + '"]');
      await click(card, 'Actual Map node', result);
      ensure((await card.getAttribute('class')).includes('is-selected'), 'Map node selection did not activate');
      result.selectedNodeId = node.id;
      result.referenceNodeSelectionExplicit = Boolean(entities.mapNodeId || referenceMap?.selectedNodeID);
    } else {
      ensure(await page.locator('.map-node.is-selected,.map-edge-label.is-selected').count() === 0,
        'Reference has no Map selection but the actual app selected an entity');
      result.referenceSelection = 'none';
    }
    const openNodeId = referenceMap?.openNoteNodeID ||
      (!referenceMap && capture.file.startsWith('04b_') ? result.selectedNodeId : null);
    if (openNodeId) {
      const escaped = await page.evaluate(value => CSS.escape(value), openNodeId);
      await click(page.locator('.map-node[data-node-id="' + escaped + '"] .map-node-binding'),
        'Open actual reference bound Map note', result);
      await assertVisible(page.locator('.map-note-container'), 'Real Map split-note preview');
      result.openNoteNodeId = openNodeId;
    }
    if (referenceMap) result.mapReferenceState = referenceMap;
  }
}

function pngSize(buffer) {
  ensure(buffer.length >= 24 && buffer.subarray(1, 4).toString() === 'PNG', 'Screenshot is not PNG');
  return { width: buffer.readUInt32BE(16), height: buffer.readUInt32BE(20) };
}

function enclosingCSSRect(rect) {
  // Exact Playwright Helper.enclosingIntRect from the inspected installed source.
  const x = Math.floor(rect.x + 1e-3);
  const y = Math.floor(rect.y + 1e-3);
  const right = Math.ceil(rect.x + rect.width - 1e-3);
  const bottom = Math.ceil(rect.y + rect.height - 1e-3);
  return { x, y, width: right - x, height: bottom - y };
}

async function measureComponent(page, target) {
  const bounds = await target.boundingBox();
  if (!bounds) throw new Failed('Screenshot target has no real bounds');
  ensure(Object.values(bounds).every(Number.isFinite) && bounds.width > 0 && bounds.height > 0,
    'Screenshot target has invalid real bounds');
  const scrollOffset = await page.evaluate(() => ({ x: window.scrollX, y: window.scrollY }));
  const documentRect = { ...bounds, x: bounds.x + scrollOffset.x, y: bounds.y + scrollOffset.y };
  return { bounds, scrollOffset, documentRect, enclosingCSSRect: enclosingCSSRect(documentRect) };
}

async function captureScreen(page, capture, result, engineDir, diagnostic = false) {
  await settle(page);
  const workspaceContent = capture.component === 'MainWorkspaceView' && !result.captureTarget;
  const selector = result.captureTarget || (workspaceContent ? '.ax-app > .ax-workspace' : null);
  const target = selector ? page.locator(selector) : null;
  if (target) {
    await target.scrollIntoViewIfNeeded();
    await settle(page);
  }
  const before = target ? await measureComponent(page, target) : null;
  const bounds = before?.bounds || { x: 0, y: 0, ...result.viewport };
  const filename = diagnostic ? 'DIAGNOSTIC_' + capture.file : capture.file;
  const destination = path.join(engineDir, filename);
  const options = { path: destination, type: 'png', scale: 'device', caret: 'initial',
    animations: 'allow', omitBackground: false };
  let fullFrame = null;
  let overlays = [];
  if (workspaceContent) {
    const fullFrameFile = path.join(engineDir, 'FULLFRAME_' + filename);
    const bytes = await page.screenshot({ ...options, path: fullFrameFile, fullPage: false });
    const dimensions = pngSize(bytes);
    fullFrame = { file: fullFrameFile, kind: 'complete_actual_app_viewport', ...dimensions,
      deviceScaleFactor: 2, sha256: sha(bytes), capturedAt: now(), toolbarRetained: true,
      resized: false, padded: false, masked: false };
    ensure(dimensions.width === result.viewport.width * 2 && dimensions.height === result.viewport.height * 2,
      'Complete app frame dimensions are not exactly the actual viewport multiplied by 2');
    overlays = await visibleOverlayGeometry(page, bounds);
  }
  // An element screenshot captures the real page composition in this rectangle,
  // including body portals over it; it never isolates, hides or moves that DOM.
  const image = target ? await target.screenshot(options) : await page.screenshot({ ...options, fullPage: false });
  const after = target ? await measureComponent(page, target) : null;
  const pixels = pngSize(image);
  const dpr = await page.evaluate(() => devicePixelRatio);
  const enclosed = before?.enclosingCSSRect;
  const expectedPixels = {
    width: (enclosed?.width ?? result.viewport.width) * 2,
    height: (enclosed?.height ?? result.viewport.height) * 2,
  };
  const enclosureStable = !target || canonical(before.enclosingCSSRect) === canonical(after.enclosingCSSRect);
  const scopeIssues = overlays.filter(item => !item.fullyInsideWorkspace);
  result.capture = {
    file: destination, kind: workspaceContent ? 'workspace_content' : target ? 'component' : 'viewport',
    selector, logicalBounds: bounds, appViewport: result.viewport, viewport: result.viewport, deviceScaleFactor: dpr,
    referenceLogicalFrame: { width: capture.width, height: capture.height },
    referenceComponent: capture.component, referenceScope: capture.scope ?? null,
    pixelWidth: pixels.width, pixelHeight: pixels.height, sha256: sha(image), capturedAt: now(),
    referenceComparisonFile: capture.scope?.componentImage?.file || capture.referenceFile,
    referenceOriginalPixels: { width: capture.pixelWidth, height: capture.pixelHeight },
    referenceExpectedPixels: { width: capture.scope?.componentImage?.pixelWidth ?? capture.pixelWidth,
      height: capture.scope?.componentImage?.pixelHeight ?? capture.pixelHeight },
    referenceDimensionsMatch: pixels.width === (capture.scope?.componentImage?.pixelWidth ?? capture.pixelWidth) &&
      pixels.height === (capture.scope?.componentImage?.pixelHeight ?? capture.pixelHeight),
    componentRasterization: target ? {
      before, after, enclosureStable, expectedPixels, actualPixels: pixels,
      exactDimensionMatch: pixels.width === expectedPixels.width && pixels.height === expectedPixels.height,
      roundingContract: setupEvidence.screenshotRounding,
      rawFractionalBoundsPixelDifference: { width: pixels.width - bounds.width * 2,
        height: pixels.height - bounds.height * 2 },
    } : null,
    fullFrame, overlays, scopeIssues,
    comparisonScope: scopeIssues.length ? 'OVERLAY_EXTENDS_OUTSIDE_REFERENCE_CONTENT_BOUNDS' : 'DECLARED_REAL_CONTENT_BOUNDS',
    nativeToolbarReferenceCoverage: workspaceContent ? 'NOT_CAPTURED' : 'SOURCE_COMPONENT_ONLY',
    resized: false, padded: false, masked: false, visualParity: 'NOT_EVALUATED', diagnostic,
  };
  ensure(dpr === 2, 'Browser deviceScaleFactor is not exactly 2');
  ensure(enclosureStable, 'Component enclosing CSS rectangle changed during the real screenshot');
  ensure(pixels.width === expectedPixels.width && pixels.height === expectedPixels.height,
    target ? 'Component PNG differs from the exact Playwright enclosing CSS rectangle multiplied by DPR 2' :
      'Full viewport screenshot dimensions are not exactly 2x the actual application viewport');
  ensure(scopeIssues.length === 0,
    'A real overlay extends beyond the reference workspace scope; full-frame evidence retains it, no repositioning was performed');
}

async function runCase(browser, engineName, capture, engineDir) {
  const result = { engine: engineName, file: capture.file, referenceFile: capture.referenceFile,
    referenceComponent: capture.component,
    referenceLogicalFrame: { width: capture.width, height: capture.height },
    status: 'BLOCKED', assertionsScope: 'real_UI_smoke_only',
    actions: [], console: [], pageErrors: [], requestFailures: [], rpcResponses: [], assertions: [],
    startedAt: now(), viewport: captureViewport(capture), deviceScaleFactor: 2 };
  result.initialViewport = { ...result.viewport };
  let context;
  let page;
  let closing = false;
  const pending = new Set();
  const restoreTasks = [];
  try {
    await verifySourceFreeze();
    if (managedRuntime) {
      safetyVerified = false; originalSettings = undefined; preferencesWritten = false;
      originalViewConfigs.clear();
      for (const key of Object.keys(catalogs)) delete catalogs[key];
      expectedDB = undefined;
      activeReferenceState = null;
      activeCase = { key: engineName + '/' + capture.file, directory: null };
      const runtime = await managedRuntime.startCase(capture, engineName);
      expectedDB = runtime.database;
      activeCase.directory = runtime.fixtureEvidence.caseDirectory;
      activeReferenceState = runtime.uiState;
      result.fixtureSnapshot = runtime.fixtureEvidence;
      result.referenceUIState = { file: runtime.fixtureEvidence.sourceUIState,
        sha256: runtime.fixtureEvidence.sourceUIStateSha256, id: runtime.uiState.id,
        state: runtime.uiState };
      result.bridgeProcess = runtime.processEvidence;
      await preflight();
      result.backendPreflight = activeCase.backendPreflight;
    }
    if (classify(capture) === 'unimplemented_in_this_smoke_driver') {
      throw new Blocked('This screen has no implemented genuine interaction handler yet; it is not skipped or passed');
    }
    await verifyStatus();
    const referencePreferences = activeReferenceState?.settings || {};
    const patch = { ...referencePreferences,
      appearance: capture.appearance, language: referencePreferences.language || manifest.language,
      zoomScale: referencePreferences.zoomScale ?? manifest.zoom,
      defaultFontSize: referencePreferences.defaultFontSize ?? manifest.fontSize,
      sidebarWidth: referencePreferences.sidebarWidth ?? 286 };
    if (args.manageBridge) patch['aexus.onboarding.completed.v2'] = true; // Swift reference was captured with onboarding skipped.
    result.referencePreferenceKeysApplied = Object.keys(patch);
    if (!safetyVerified) throw new Blocked('Isolated DB not verified');
    const persistedPreferences = await rpc('settings.update', patch);
    preferencesWritten = true;
    ensure(persistedPreferences && typeof persistedPreferences === 'object' && !Array.isArray(persistedPreferences),
      'Actual settings.update did not return persisted preferences');
    ensure(Object.entries(patch).every(([key, value]) => canonical(persistedPreferences[key]) === canonical(value)),
      'Actual persisted preferences differ from the per-capture reference settings');
    result.referencePreferencesPersisted = { source: activeReferenceState ? 'per_capture_ui_state.settings' : 'manifest_visual_preferences',
      appliedKeys: Object.keys(patch), values: Object.fromEntries(Object.keys(patch).map(key => [key, persistedPreferences[key]])) };
    result.actions.push({ kind: 'real_RPC_preferences', operation: 'settings.update', payload: patch,
      evidence: 'audit-manifest + Discussion/spec/reference-images.md sidebar286' });
    context = await browser.newContext({
      viewport: result.viewport, deviceScaleFactor: 2, colorScheme: capture.appearance,
      locale: patch.language === 'zhHans' ? 'zh-CN' : 'en-US',
      timezoneId: 'Asia/Shanghai', acceptDownloads: false, permissions: [],
    });
    page = await context.newPage();
    page.setDefaultTimeout(args.timeout);
    page.on('console', message => { if (!closing) result.console.push({
      type: message.type(), text: message.text(), location: message.location(), at: now() }); });
    page.on('pageerror', error => { if (!closing) result.pageErrors.push({ message: error.message, stack: error.stack }); });
    page.on('requestfailed', request => { if (!closing) result.requestFailures.push({
      url: request.url(), method: request.method(), failure: request.failure() }); });
    page.on('response', response => {
      if (closing || !response.url().endsWith('/__aexus_rpc')) return;
      const task = (async () => {
        let operation = null;
        try { operation = response.request().postDataJSON()?.operation; } catch {}
        try {
          const envelope = await response.json();
          result.rpcResponses.push({ operation, httpStatus: response.status(), ok: envelope.ok, error: envelope.error });
        } catch (error) { result.rpcResponses.push({ operation, httpStatus: response.status(), ok: false, error: String(error) }); }
      })();
      pending.add(task); task.finally(() => pending.delete(task));
    });
    const navigation = await page.goto(args.baseUrl, { waitUntil: 'domcontentloaded' });
    ensure(navigation && navigation.ok(), 'Real Vite root did not load');
    await assertVisible(page.locator('.ax-app'), 'Actual React app');
    await page.waitForFunction(theme => document.documentElement.dataset.resolvedTheme === theme,
      capture.appearance);
    await fitReferenceWorkspace(page, capture, result);
    await performScreen(page, capture, result, restoreTasks);
    await settle(page);
    await Promise.allSettled([...pending]);
    const visibleAlerts = await page.locator('[role="alert"]:visible,.ax-inspector-error:visible').allTextContents();
    ensure(!visibleAlerts.some(value => value.trim()), 'UI error state: ' + visibleAlerts.join(' | '));
    ensure(!result.pageErrors.length, 'Browser pageerror was emitted');
    ensure(!result.console.some(entry => entry.type === 'error'), 'Browser console.error was emitted');
    ensure(!result.rpcResponses.some(entry => entry.ok !== true), 'Real browser RPC returned an error');
    ensure(!result.requestFailures.length, 'A real browser request failed');
    await captureScreen(page, capture, result, engineDir);
    await verifyReferencePadZoom(page, result);
    result.runtime = await page.evaluate(() => ({
      section: document.querySelector('.ax-app')?.getAttribute('data-section'),
      theme: document.documentElement.dataset.resolvedTheme,
      platform: document.documentElement.dataset.platform, lang: document.documentElement.lang,
      userAgent: navigator.userAgent, title: document.title,
    }));
    await Promise.allSettled([...pending]);
    ensure(!result.pageErrors.length && !result.console.some(entry => entry.type === 'error'),
      'A browser error occurred while capturing the screen');
    ensure(!result.rpcResponses.some(entry => entry.ok !== true) && !result.requestFailures.length,
      'A real request/RPC failed while capturing the screen');
    result.status = 'PASSED';
    result.assertions = ['actual entity/view rendered', 'real RPC had no observed failure',
      'no observed console/page errors', 'real unmodified DPR2 capture'];
  } catch (error) {
    result.status = error instanceof Blocked || error.name === 'Blocked' ? 'BLOCKED' : 'FAILED';
    result.reason = String(error.message || error);
    if (page) {
      try { await captureScreen(page, capture, result, engineDir, true); }
      catch (captureError) { result.diagnosticCaptureError = String(captureError.message || captureError); }
    }
  } finally {
    if ((restoreTasks.length || managedRuntime) && page && !page.isClosed()) {
      try {
        await flushRealDraft(page, result, 'settle actual autosaves before closing and restoring fixture');
        await Promise.allSettled([...pending]);
        ensure(!result.pageErrors.length && !result.console.some(entry => entry.type === 'error') &&
          !result.rpcResponses.some(entry => entry.ok !== true), 'Browser or RPC error occurred during fixture flush');
      } catch (error) {
        result.fixtureFlushError = String(error.message || error); result.status = 'FAILED';
      }
    }
    closing = true;
    if (context) await context.close().catch(error => {
      result.closeError = String(error); result.status = 'FAILED';
    });
    for (const restore of restoreTasks.reverse()) {
      try { await restore(); }
      catch (error) {
        result.fixtureRestoreError = String(error.message || error); result.status = 'FAILED';
        if (result.fixtureRestoration) result.fixtureRestoration.status = 'FAILED';
        finalIssues.push({ kind: 'slash_fixture_restore_failed', engine: engineName,
          file: capture.file, reason: result.fixtureRestoreError });
      }
    }
    if (managedRuntime) {
      try {
        result.fixtureCleanup = {
          bridge: await managedRuntime.stopCase(), settingsAndViewConfigsRestored: false,
          semantics: 'Independent working copy retained with actual writes; immutable reference was never opened by Rust. Slash blocks are restored separately.',
          directory: activeCase?.directory ?? null,
        };
      } catch (error) {
        result.fixtureCleanupError = String(error.message || error);
        result.status = 'FAILED';
        finalIssues.push({ kind: 'owned_bridge_cleanup_failed', engine: engineName,
          file: capture.file, reason: result.fixtureCleanupError });
      }
      activeCase = undefined; activeReferenceState = null; safetyVerified = false;
      originalSettings = undefined; preferencesWritten = false; originalViewConfigs.clear();
    }
    result.finishedAt = now();
    results.push(result);
    await writeReport();
  }
}

function overallStatus() {
  if (results.some(item => item.status === 'FAILED')) return 'FAILED';
  if (finalIssues.length || results.some(item => item.status === 'BLOCKED') ||
      results.length !== plans.length * engines.length) return 'BLOCKED';
  return 'PASSED';
}

async function writeReport() {
  if (!output) return;
  const report = {
    schemaVersion: 1, suite: 'genuine_headless_browser_smoke_and_capture',
    status: overallStatus(), enginesRequired: engines, fullAcceptanceEngines: ['chromium', 'webkit'],
    runScope: setupEvidence.selection,
    fullAvailableSuiteSelected: setupEvidence.selection?.fullAvailableSuiteSelected ?? false,
    baseUrl: args?.baseUrl, bridgeUrl: args?.bridgeUrl,
    isolatedDatabase: managedRuntime ? null : expectedDB,
    storageMode: managedRuntime ? 'per_capture_independent_database' : 'external_explicit_database',
    setupEvidence, sourceEvidence: [...SOURCES.map(file => SOURCE_ROOT + '/' + file), REFERENCE_AUDIT],
    counts: Object.fromEntries(['PASSED', 'FAILED', 'BLOCKED'].map(status =>
      [status, results.filter(item => item.status === status).length])),
    expectedCases: plans.length * engines.length, recordedCases: results.length,
    testControlPolicy: 'Only actual production store/API imports and real UI interactions; every use is recorded',
    pixelParityClaim: false, functionalCompletenessClaim: false, captures: results,
    finalIssues, rpcLog,
    remainingWork: [
      'Attachment import/delete/preview and Trash restore/purge actions remain outside this read-only utility capture smoke.',
      'Slash capture exercises real add/type/navigation/persistence and restores the original blocks; individual command conversions remain outside this smoke.',
      'Full editing, encryption, history diff, drag/drop, audio/sketch and import/export E2E.',
      'Managed mode uses each immutable reference snapshot and UI state; external mode may still need --entities for exact reference selection.',
      'Reference UI state is recorded in full; only explicitly driven/asserted fields are covered. Untouched controller details are not claimed as matched.',
      'Managed case DBs/attachments/logs remain under --case-root for Manager cleanup; temporary slash blocks are restored, ordinary preference/view writes remain in disposable copies.',
      'MainWorkspaceView compares measured real workspace content and retains a separate complete app frame; native toolbar is not captured by the reference.',
      'Component captures preserve actual DOM bounds and differences; they are never resized to fit the Swift reference.',
      'Native Tauri titlebar/window menus and Windows-native execution are outside browser coverage.',
      'Run compare_visuals.py and manually inspect originals; smoke PASSED is not pixel parity or measured FPS.',
    ],
    updatedAt: now(),
  };
  await fs.writeFile(path.join(output, 'capture_manifest.json'), json(report));
}

async function restoreFixturePreferences() {
  if (!safetyVerified) return;
  try {
    await verifyStatus();
    for (const [databaseId, config] of originalViewConfigs) {
      const current = await rpc('workspace.database.get', { id: databaseId });
      ensure(Number.isFinite(current.updatedAt), 'Database view restore has no finite CAS token');
      await rpc('workspace.view.update', { databaseId, config, expectedUpdatedAt: current.updatedAt });
    }
    if (preferencesWritten && originalSettings) {
      const keys = ['appearance', 'language', 'zoomScale', 'defaultFontSize', 'sidebarWidth'];
      const patch = Object.fromEntries(keys.filter(key => Object.hasOwn(originalSettings, key))
        .map(key => [key, originalSettings[key]]));
      if (Object.keys(patch).length) await rpc('settings.update', patch);
      const absent = keys.filter(key => !Object.hasOwn(originalSettings, key));
      if (absent.length) finalIssues.push({ kind: 'isolated_fixture_preferences_not_fully_restored',
        keysWithoutOriginalValue: absent, reason: 'No source-backed settings-delete API was assumed' });
    }
  } catch (error) { finalIssues.push({ kind: 'fixture_restore_failed', reason: String(error.message || error) }); }
}

async function main() {
  try {
    await prepare();
    if (!managedRuntime) await preflight();
    const playwright = await import('playwright');
    await recordScreenshotContract();
    for (const engineName of engines) {
      let browser;
      const engineDir = path.join(output, engineName);
      await fs.mkdir(engineDir);
      try {
        browser = await playwright[engineName].launch({
          headless: true, ...(engineName === 'chromium' ? { args: ['--mute-audio'] } : {}),
        });
        setupEvidence[engineName] = { version: browser.version(), headless: true, deviceScaleFactor: 2 };
        for (const capture of plans) await runCase(browser, engineName, capture, engineDir);
      } catch (error) {
        finalIssues.push({ kind: 'engine_unavailable', engine: engineName, reason: String(error.message || error) });
        const recorded = new Set(results.filter(item => item.engine === engineName).map(item => item.file));
        for (const capture of plans) if (!recorded.has(capture.file)) results.push({
          engine: engineName, file: capture.file, referenceFile: capture.referenceFile,
          status: 'BLOCKED', reason: 'Real headless engine unavailable: ' + String(error.message || error),
        });
      } finally { if (browser) await browser.close().catch(error => finalIssues.push({ kind: 'browser_close', reason: String(error) })); }
    }
  } catch (error) {
    finalIssues.push({ kind: 'setup_or_backend_blocked', reason: String(error.message || error), stack: error.stack });
    for (const engine of engines) for (const capture of plans) {
      if (!results.some(item => item.engine === engine && item.file === capture.file)) results.push({
        engine, file: capture.file, referenceFile: capture.referenceFile,
        status: 'BLOCKED', reason: 'Preflight/dependency unavailable; no mock fallback: ' + String(error.message || error),
      });
    }
  } finally {
    if (managedRuntime) {
      await managedRuntime.close().catch(error => finalIssues.push({ kind: 'owned_bridge_final_cleanup_failed', reason: error.message }));
    } else await restoreFixturePreferences();
    await verifySourceFreeze().catch(error => finalIssues.push({ kind: 'source_freeze_changed', reason: error.message }));
    await writeReport().catch(error => finalIssues.push({
      kind: 'capture_manifest_write_failed', reason: String(error.message || error),
    }));
    const status = overallStatus();
    process.stdout.write(json({ status, output, manifest: output ? path.join(output, 'capture_manifest.json') : null,
      expectedCases: plans.length * engines.length, recordedCases: results.length,
      enginesRequired: engines, fullAvailableSuiteSelected: setupEvidence.selection?.fullAvailableSuiteSelected ?? false,
      counts: Object.fromEntries(['PASSED', 'FAILED', 'BLOCKED'].map(value =>
        [value, results.filter(item => item.status === value).length])),
      finalIssues, pixelParityClaim: false, executedByManagerOnly: true }));
    process.exitCode = status === 'FAILED' ? 1 : status === 'BLOCKED' ? 2 : 0;
  }
}
await main();
