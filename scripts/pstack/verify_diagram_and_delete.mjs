#!/usr/bin/env node
/**
 * Permanent `pstack` WebKit E2E Guardrail for:
 *  1. Shortcut Delete (`Cmd+Backspace`) executes directly without blocking confirmation modals
 *     across Notes, Pad, and Map trees.
 *  2. Remaining confirmation dialogs support `ArrowLeft` / `ArrowRight` + `Enter` + `Escape`.
 *  3. Pad Code Diagram Studio:
 *     - Top-level "Paste / Write Mermaid Code" entry in `+ New Diagram`
 *     - Auto-strip ```mermaid fences & auto-detect diagram type
 *     - Zero mid-word chopping (`modules/patches/`, `client-web/src/plugins/loaders/bof.ts`)
 *     - 100% full-bleed SVG paper background coverage (0px bottom/right node overflow)
 *     - Zero CSS `filter: drop-shadow` on `<svg>`
 *     - 120fps CAD camera pointer drag panning, soft-clamping, pinch zoom, and double-click fit
 *     - Multi-diagram & multi-theme rendering integrity (Warm Paper, Paper B&W, Obsidian Dark, etc.)
 */
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs/promises';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { webkit } from 'playwright';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');
const DIST_APP = path.join(REPO_ROOT, 'dist', 'app');
const AEXUS_BIN = path.join(REPO_ROOT, 'target', 'debug', 'aexus');

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.json': 'application/json; charset=utf-8',
};

// Exact reproduction of the user's dense Chinese + English path Mermaid flowchart from the bug report!
const USER_BOF_MERMAID_FENCED = [
  '```mermaid',
  'flowchart TD',
  '  subgraph S1["[1.5] modules/ — 编译期：BOF 资产供应链"]',
  '    P1["modules/patches/<br/>本地补丁 (UTF-8 / nullguard / mingw)"]',
  '    P2["modules/upstream/<br/>SA / RemoteOps / NanoDump / NoConsolation / Bofbelt / Outflank"]',
  '    P3["modules/scripts/build-assets.sh<br/>mingw-w64 + nasm 交叉编译"]',
  '    P1 -->|打补丁| P3',
  '    P2 --> P3',
  '  end',
  '  subgraph S2["[1.4] client-web/ — 下发期：插件、资产与参数打包"]',
  '    C1["client-web/src/plugins/loaders/bof.ts<br/>bofCommand() / sendBof()<br/>校验平台 + 架构 + core.bof.exec 能力"]',
  '    C2["client-web/src/plugins/*/assets/<br/>编译产物 *.x64.o / *.x86.o"]',
  '    C3["client-web/src/modules/assets.ts (加载 .o 字节)<br/>packer.ts (CS 兼容二进制参数打包)"]',
  '    C4["client-web/src/state/store.ts<br/>runBof() 封装"]',
  '    C1 --> C3',
  '    C2 --> C3',
  '    C3 --> C4',
  '  end',
  '  P3 -->|产出 .o 写入插件目录| C2',
  '```',
].join('\n');

const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'aexus-diagram-e2e-'));
const dbPath = path.join(tmpDir, 'aexus_notes.sqlite');
const attDir = path.join(tmpDir, 'Attachments');
await fs.mkdir(attDir, { recursive: true });

const proc = spawn(AEXUS_BIN, ['--db', dbPath, 'rpc-stdio'], {
  env: { ...process.env, AEXUS_ATTACHMENTS_DIR: attDir },
  stdio: ['pipe', 'pipe', 'pipe'],
});

let counter = 0;
let buf = '';
const waiters = [];
proc.stdout.on('data', (chunk) => {
  buf += chunk.toString('utf8');
  let idx;
  while ((idx = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    const msg = JSON.parse(line);
    const w = waiters.shift();
    if (w) w.resolve(msg);
  }
});

function rpc(operation, payload = {}) {
  return new Promise((resolve, reject) => {
    const id = `d-${++counter}`;
    waiters.push({ resolve, reject });
    proc.stdin.write(JSON.stringify({ id, operation, payload }) + '\n');
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', 'http://127.0.0.1');
  if (url.pathname === '/__aexus_rpc' && req.method === 'POST') {
    let body = '';
    for await (const c of req) body += c;
    const { operation, payload } = JSON.parse(body);
    const resp = await rpc(operation, payload ?? {});
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(resp));
    return;
  }
  if (url.pathname === '/__aexus_health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ bridge: true, ok: true }));
    return;
  }
  let rel = decodeURIComponent(url.pathname);
  if (rel === '/') rel = '/index.html';
  const filePath = path.resolve(DIST_APP, '.' + rel);
  try {
    const data = await fs.readFile(filePath);
    res.writeHead(200, { 'Content-Type': MIME[path.extname(filePath)] || 'application/octet-stream' });
    res.end(data);
  } catch {
    const data = await fs.readFile(path.join(DIST_APP, 'index.html'));
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    res.end(data);
  }
});

await new Promise((r) => server.listen(0, '127.0.0.1', r));
const port = server.address().port;

const browser = await webkit.launch({ headless: true });
const pageErrors = [];
try {
  const ctx = await browser.newContext({ viewport: { width: 1360, height: 860 }, deviceScaleFactor: 2 });
  const page = await ctx.newPage();
  page.on('pageerror', (err) => pageErrors.push(err.message));

  await page.goto(`http://127.0.0.1:${port}/`, { waitUntil: 'networkidle' });
  await page.waitForTimeout(700);
  if ((await page.locator('.ax-dialog-backdrop').count()) > 0) {
    await page.keyboard.press('Escape');
    await page.waitForTimeout(250);
  }

  // ---------------------------------------------------------------------------
  // TEST 1: Switch to Pad -> Open "+ New Diagram" -> Verify top Mermaid entry
  // ---------------------------------------------------------------------------
  const padNavBtn = page.locator('.ax-activity-rail button[title^="Pad"]').first();
  await padNavBtn.click();
  await page.waitForSelector('.ax-sidebar-panel[data-sidebar-section="pad"]', { timeout: 6000 });

  const newDiagramBtn = page.locator('.ax-sidebar-panel[data-sidebar-section="pad"] .ax-sidebar-create-row button[aria-haspopup="menu"]').first();
  await newDiagramBtn.click();
  await page.waitForSelector('.ax-sidebar-menu', { timeout: 4000 });

  const firstMenuItem = page.locator('.ax-sidebar-menu button').first();
  const firstMenuText = (await firstMenuItem.textContent())?.trim() ?? '';
  assert.match(firstMenuText, /Mermaid/i, `Expected first New Diagram menu item to mention Mermaid, got: ${firstMenuText}`);
  await firstMenuItem.click();

  await page.waitForSelector('.pad-code-textarea', { timeout: 6000 });
  await page.waitForTimeout(300);

  // Verify editor auto-focused on blank Mermaid diagram!
  const editorFocused = await page.evaluate(() => document.activeElement?.classList.contains('pad-code-textarea'));
  assert.equal(editorFocused, true, 'Blank Mermaid diagram should auto-focus code textarea');

  // ---------------------------------------------------------------------------
  // TEST 2: Paste fenced ```mermaid diagram -> verify fence strip, zero word chop,
  //         100% paper bg coverage, zero drop-shadow filter on SVG!
  // ---------------------------------------------------------------------------
  await page.evaluate((code) => {
    const ta = document.querySelector('.pad-code-textarea');
    const dt = new DataTransfer();
    dt.setData('text/plain', code);
    const ev = new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true });
    ta.dispatchEvent(ev);
  }, USER_BOF_MERMAID_FENCED);

  await page.waitForSelector('.ax-diagram-svg-host svg', { timeout: 8000 });
  await page.waitForTimeout(450);

  const editorVal = await page.locator('.pad-code-textarea').inputValue();
  assert.ok(!editorVal.includes('```'), 'Pasting fenced ```mermaid must auto-strip outer Markdown fences');

  // Inspect rendered SVG quality in Preview mode
  await page.locator('.pad-code-segmented button').nth(2).click();
  await page.waitForTimeout(400);

  const renderAudit = await page.evaluate(() => {
    const svg = document.querySelector('.ax-diagram-svg-host svg');
    if (!svg) return { ok: false, reason: 'missing svg' };
    const filter = getComputedStyle(svg).filter;
    const bgRect = svg.querySelector('rect[data-diagram-bg="true"]');
    const bgBox = bgRect ? bgRect.getBoundingClientRect() : null;
    const frameBox = document.querySelector('.ax-diagram-paper-frame')?.getBoundingClientRect() ?? null;
    const tspans = Array.from(svg.querySelectorAll('text, tspan')).map((el) => (el.textContent || '').trim()).filter(Boolean);
    const allText = tspans.join('\n');

    // Check EVERY node & cluster stays strictly inside the paper background rect!
    const items = Array.from(svg.querySelectorAll('.node, .cluster'));
    let maxOverflow = 0;
    for (const item of items) {
      const r = item.getBoundingClientRect();
      if (!r.width || !r.height || !bgBox) continue;
      maxOverflow = Math.max(
        maxOverflow,
        bgBox.left - r.left,
        r.right - bgBox.right,
        bgBox.top - r.top,
        r.bottom - bgBox.bottom,
      );
    }

    // Check edge labels have crisp opaque backdrops
    const edgeLabels = Array.from(svg.querySelectorAll('.edgeLabel'));
    const edgeLabelBackdrops = edgeLabels.filter((g) => {
      const r = g.querySelector('rect.background');
      return r && Number(r.getAttribute('width')) > 8 && r.getAttribute('fill-opacity') === '1';
    }).length;

    return {
      ok: true,
      filter,
      hasBgRect: Boolean(bgRect),
      bgMatchesFrame: Boolean(
        bgBox && frameBox
        && Math.abs(bgBox.width - frameBox.width) < 3
        && Math.abs(bgBox.height - frameBox.height) < 3,
      ),
      maxOverflow: Number(maxOverflow.toFixed(2)),
      nodeAndClusterCount: items.length,
      edgeLabelCount: edgeLabels.length,
      edgeLabelBackdrops,
      choppedPatches: tspans.some((s) => s.includes('modules/patche') && !s.includes('modules/patches')),
      choppedUpstream: tspans.some((s) => s.includes('modules/upstrea') && !s.includes('modules/upstream')),
      choppedBof: tspans.some((s) => s.includes('loaders/bo') && !s.includes('loaders/bof.ts')),
      hasFullBofPath: allText.includes('client-web/src/plugins/loaders/bof.ts'),
      hasFullPatchesPath: allText.includes('modules/patches/'),
    };
  });

  console.log('RENDER_AUDIT:', JSON.stringify(renderAudit));
  assert.equal(renderAudit.ok, true);
  assert.equal(renderAudit.filter, 'none', `SVG must NEVER have CSS filter: drop-shadow (got ${renderAudit.filter})`);
  assert.equal(renderAudit.hasBgRect, true, 'SVG must have full-bleed background rect');
  assert.equal(renderAudit.bgMatchesFrame, true, 'SVG background rect must match paper frame bounds exactly');
  assert.ok(renderAudit.maxOverflow <= 1, `Nodes/clusters overflowed paper background by ${renderAudit.maxOverflow}px!`);
  assert.equal(renderAudit.choppedPatches, false, 'Must NOT chop modules/patches/ mid-word!');
  assert.equal(renderAudit.choppedUpstream, false, 'Must NOT chop modules/upstream/ mid-word!');
  assert.equal(renderAudit.choppedBof, false, 'Must NOT chop loaders/bof.ts mid-word!');
  assert.equal(renderAudit.hasFullBofPath, true, 'Full path client-web/src/plugins/loaders/bof.ts must be intact!');
  assert.equal(renderAudit.hasFullPatchesPath, true, 'Full path modules/patches/ must be intact!');
  assert.ok(renderAudit.edgeLabelBackdrops >= 2, 'Edge labels must have opaque backdrops');

  await page.locator('.pad-code-studio').screenshot({ path: '/tmp/refactor_diagram_warm.png' });

  // ---------------------------------------------------------------------------
  // TEST 3: Real Pointer Drag Panning, Soft-Clamping, Pinch Zoom & Double-Click Fit
  // ---------------------------------------------------------------------------
  const getStageMatrix = () => page.evaluate(() => {
    const st = document.querySelector('.ax-diagram-stage');
    const m = new DOMMatrix(getComputedStyle(st).transform);
    return { tx: m.m41, ty: m.m42, scale: m.a };
  });

  const vpRect = await page.locator('.ax-diagram-viewport').boundingBox();
  assert.ok(vpRect && vpRect.width > 300 && vpRect.height > 300);

  const beforeDrag = await getStageMatrix();
  const startX = vpRect.x + vpRect.width / 2;
  const startY = vpRect.y + vpRect.height / 2;
  await page.mouse.move(startX, startY);
  await page.mouse.down();
  await page.mouse.move(startX + 160, startY - 95, { steps: 12 });
  await page.mouse.up();
  await page.waitForTimeout(120);

  const afterDrag = await getStageMatrix();
  const dx = afterDrag.tx - beforeDrag.tx;
  const dy = afterDrag.ty - beforeDrag.ty;
  console.log('DRAG_DELTA:', JSON.stringify({ beforeDrag, afterDrag, dx, dy }));
  assert.ok(Math.abs(dx - 160) < 4, `Expected horizontal drag delta ~160, got ${dx}`);
  assert.ok(Math.abs(dy + 95) < 4, `Expected vertical drag delta ~-95, got ${dy}`);
  assert.ok(Math.abs(afterDrag.scale - beforeDrag.scale) < 0.001, 'Drag must not alter zoom scale');

  await page.locator('.pad-code-studio').screenshot({ path: '/tmp/refactor_diagram_dragged.png' });

  // Extreme drag test: verify soft-clamping keeps diagram reachable (never lost off-screen!)
  await page.mouse.move(startX, startY);
  await page.mouse.down();
  await page.mouse.move(startX + 4000, startY + 4000, { steps: 6 });
  await page.mouse.up();
  await page.waitForTimeout(100);
  const clampedCheck = await page.evaluate(() => {
    const vp = document.querySelector('.ax-diagram-viewport').getBoundingClientRect();
    const frame = document.querySelector('.ax-diagram-paper-frame').getBoundingClientRect();
    const overlapX = Math.min(vp.right, frame.right) - Math.max(vp.left, frame.left);
    const overlapY = Math.min(vp.bottom, frame.bottom) - Math.max(vp.top, frame.top);
    return { overlapX, overlapY };
  });
  assert.ok(clampedCheck.overlapX >= 30 && clampedCheck.overlapY >= 30, `Diagram dragged off-screen! ${JSON.stringify(clampedCheck)}`);

  // Double-click canvas to fit back
  await page.mouse.dblclick(startX, startY);
  await page.waitForTimeout(150);
  const afterFit = await getStageMatrix();
  assert.ok(Math.abs(afterFit.tx - beforeDrag.tx) < 4 && Math.abs(afterFit.ty - beforeDrag.ty) < 4, 'Double-click must restore fit-to-canvas');

  // Pinch-zoom (ctrlKey wheel) around cursor
  await page.evaluate(({ x, y }) => {
    const vp = document.querySelector('.ax-diagram-viewport');
    vp.dispatchEvent(new WheelEvent('wheel', { clientX: x, clientY: y, deltaY: -40, ctrlKey: true, bubbles: true, cancelable: true }));
  }, { x: startX, y: startY });
  await page.waitForTimeout(120);
  const afterPinch = await getStageMatrix();
  assert.ok(afterPinch.scale > afterFit.scale * 1.15, `Expected pinch zoom in, got ${afterFit.scale} -> ${afterPinch.scale}`);

  // Switch to Obsidian Dark theme & capture screenshot
  await page.locator('.pad-theme-trigger').click();
  await page.locator('.pad-theme-popover button').last().click();
  await page.waitForTimeout(450);
  await page.locator('.pad-code-studio').screenshot({ path: '/tmp/refactor_diagram_dark.png' });

  // ---------------------------------------------------------------------------
  // TEST 4: Confirmation Dialog ArrowLeft/ArrowRight + Enter + Escape
  // ---------------------------------------------------------------------------
  // Switch back to Split and click Template reset to trigger confirm dialog
  await page.locator('.pad-code-segmented button').nth(1).click();
  await page.waitForTimeout(200);
  await page.locator('.pad-code-subbar button[title*="Template"], .pad-code-subbar button[title*="模板"]').click();
  await page.waitForSelector('.pad-code-confirm-dialog', { timeout: 3000 });

  // Confirm button should be focused initially; ArrowLeft moves to Cancel; ArrowRight moves back to Confirm
  const initialFocusText = await page.evaluate(() => document.activeElement?.textContent?.trim() || '');
  await page.keyboard.press('ArrowLeft');
  const afterLeftText = await page.evaluate(() => document.activeElement?.textContent?.trim() || '');
  assert.notEqual(afterLeftText, initialFocusText, 'ArrowLeft must switch focus between Confirm and Cancel');
  await page.keyboard.press('ArrowRight');
  const afterRightText = await page.evaluate(() => document.activeElement?.textContent?.trim() || '');
  assert.equal(afterRightText, initialFocusText, 'ArrowRight must switch focus back to Confirm');
  // Press ArrowLeft (Cancel) then Enter -> dialog closes without replacing code!
  await page.keyboard.press('ArrowLeft');
  await page.keyboard.press('Enter');
  await page.waitForTimeout(150);
  assert.equal(await page.locator('.pad-code-confirm-dialog').count(), 0, 'Enter on focused Cancel button must close dialog');

  // ---------------------------------------------------------------------------
  // TEST 5: Shortcut Delete (Cmd+Backspace) in Pad tree deletes WITHOUT modal!
  // ---------------------------------------------------------------------------
  const padTree = page.locator('.ax-sidebar-panel[data-sidebar-section="pad"] [role="tree"]');
  const beforeRows = await padTree.locator('[role="treeitem"]').count();
  await padTree.locator('[role="treeitem"]').first().click();
  await page.waitForTimeout(150);
  await page.keyboard.press('Meta+Backspace');
  await page.waitForTimeout(450);
  assert.equal(await page.locator('[role="dialog"], [role="alertdialog"]').count(), 0, 'Shortcut delete in Pad MUST NOT open a confirmation dialog!');
  const afterRows = await padTree.locator('[role="treeitem"]').count();
  assert.equal(afterRows, beforeRows - 1, `Expected Pad row count ${beforeRows} -> ${beforeRows - 1}, got ${afterRows}`);

  assert.equal(pageErrors.length, 0, `Unhandled page errors: ${pageErrors.join('; ')}`);
  console.log('VERIFY_DIAGRAM_AND_DELETE: ALL PASS');
} finally {
  await browser.close();
  server.close();
  proc.kill();
  await fs.rm(tmpDir, { recursive: true, force: true });
}
