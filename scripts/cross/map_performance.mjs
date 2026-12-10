#!/usr/bin/env node
/**
 * Manager only. Start the loopback RPC session and matching Vite/preview proxy,
 * check /__aexus_health and initialize an empty disposable DB via status first.
 * node scripts/cross/map_performance.mjs --engines both \
 *   --db /tmp/aexus-cross-manager-ID/browser-functional-map/qa.sqlite \
 *   --output /tmp/aexus-cross-manager-ID/map-samples --nodes 96 --events 120 --idle-intervals 60
 * The preview must expose /__aexus_rpc on its own origin. No dev store imports.
 */
import { randomUUID } from 'node:crypto';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import path from 'node:path';
import { Harness, parseArgs, assert, sha, now } from './functional/runtime.mjs';
import { topology, observedTransform } from './functional/map-helpers.mjs';

function options(argv) {
  const common = [], config = { nodes: 96, events: 120, idleIntervals: 0 };
  for (let i = 0; i < argv.length; ++i) {
    const flag = argv[i];
    if (flag === '--idle-intervals') {
      const n = Number(argv[++i]);
      assert(Number.isInteger(n) && n >= 30 && n <= 240, '--idle-intervals requires an integer in 30..240');
      config.idleIntervals = n;
    } else if (flag === '--nodes' || flag === '--events') {
      const n = Number(argv[++i]), [lo, hi] = flag === '--nodes' ? [16, 400] : [60, 600];
      assert(Number.isInteger(n) && n >= lo && n <= hi, flag + ' requires an integer in ' + lo + '..' + hi);
      config[flag.slice(2)] = n;
    } else if (flag === '--help') {
      process.stdout.write('Required --db <fresh functional DB> --output <empty directory>\n' +
        'Optional --base-url <loopback origin> --bridge-url <health origin> --engines both|webkit|chromium ' +
        '--timeout-ms 15000 --nodes 96 --events 120 [--idle-intervals 60]\n');
      return null;
    } else common.push(flag);
  }
  return { ...parseArgs(common), ...config };
}

const limitations = [
  'Headless browser, one measured gesture of each kind per graph. Target input spacing at least 6 ms. Protocol dispatch, coalescing and observation affect timing.',
  'rAF is callback cadence. Sampling projected card and SVG rectangles can force layout. Neither cadence nor geometry updates measure monitor presentation.',
  'Optional idle controls use the same graph and observer before pan and zoom. Their cadence is reported separately and never used to adjust or pass the gesture checks.',
  'Pixel differences compare before/after interior screenshots outside timed windows. They do not count individual painted frames.',
  'One Auto Layout click uses the real UI graph.layout mode. It may make a single discrete update. No separate algorithm or continuous layout FPS claim.',
  'Renderer details describe a WebGL probe on the same engine. The graph itself uses DOM and SVG. No native GPU acceleration or 60–120 Hz guarantee.',
  'No Tauri compositor, physical trackpad, multi-monitor, native Windows or macOS timing claim. Passing means evidence checks succeeded.',
];

class MapHarness extends Harness {
  async writeReport(extra = {}) {
    if (!this.output || !this.setup) return;
    const complete = !extra.setupError && this.results.length === this.args.engineNames.length;
    const passed = complete && this.results.every(r => r.status === 'PASSED');
    const report = { suite: 'map_browser_observations', schemaVersion: 1, startedAt: this.startedAt, updatedAt: now(),
      complete, status: complete ? passed ? 'PASSED' : 'FAILED' : 'INCOMPLETE', nativePerformanceClaim: false,
      args: this.args, setup: this.setup && { ...this.setup, scriptSha256: sha(await readFile(new URL(import.meta.url))) },
      limitations, results: this.results, createdEntities: this.created, rpcLog: this.rpcLog, ...extra };
    await writeFile(path.join(this.output, 'map-performance.json'), JSON.stringify(this.redact(report), null, 2) + '\n');
  }
}

const id = () => randomUUID().toUpperCase();
const positions = graph => graph.nodes.map(n => [n.id, n.x, n.y]).sort();
const connections = graph => graph.edges.map(e => [e.id, e.sourceNodeId, e.targetNodeId]).sort();
const equal = (a, b) => JSON.stringify(a) === JSON.stringify(b);
async function graphFixture(t) {
  const count = t.h.args.nodes, cols = Math.ceil(Math.sqrt(count * 1.15)), rows = Math.ceil(count / cols);
  // Card width is 176 world units. Each horizontal connector loses 3 CSS px
  // at both ends. 201 spacing left just 5.25 px at a 45% fit, so the UI
  // intentionally omitted those short edges. 220 leaves 9.4 px even at 35%.
  const spacing = { x: 220, y: 114 };
  const nodes = Array.from({ length: count }, (_, i) => ({
    id: id(), code: 'point' + i, title: 'Node ' + (i + 1),
    x: (i % cols - (cols - 1) / 2) * spacing.x, y: (Math.floor(i / cols) - (rows - 1) / 2) * spacing.y,
    colorHex: ['#007AFF', '#34C759', '#FF9500', '#AF52DE'][i % 4], noteBinding: { kind: 'none' },
  }));
  const edges = [];
  function add(i, j) {
    edges.push({ id: id(), sourceNodeId: nodes[i].id, targetNodeId: nodes[j].id, label: '',
      style: 'solid', arrowStyle: 'directed', colorHex: null });
  }
  for (let i = 1; i < count; i++) {
    if (i % cols) add(i - 1, i);
    if (i >= cols) add(i - cols, i);
  }
  const created = await t.rpc('topology.create', { title: t.prefix, nodes, edges }, 'isolated_real_persisted_grid_graph');
  t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'topology', id: created.id });
  const graph = await topology(t, created.id);
  assert(equal(positions(graph), positions({ nodes })) && equal(connections(graph), connections({ edges })),
    'Rust did not persist the exact node positions and directed edges');
  t.result.graph = { id: graph.id, title: graph.title, nodeCount: nodes.length, edgeCount: edges.length, cols, rows,
    shape: 'directed right/down grid', spacing, updatedAt: graph.updatedAt };
  return graph;
}

async function openGraph(t, page, graph) {
  const canvas = page.locator('.map-canvas');
  await t.action('Select Map in the real rail, open the saved library item and fit the graph', async () => {
    const rail = page.locator('.ax-activity-rail').getByRole('button', { name: /^Map ·/ });
    await rail.waitFor();
    if (await rail.getAttribute('aria-current') !== 'page') await rail.click();
    const row = page.locator('.map-library').getByRole('treeitem').filter({ hasText: graph.title });
    await row.click();
    await canvas.waitFor();
    await t.until(() => canvas.locator('.map-node').evaluateAll(els => els.map(el => el.dataset.nodeId).sort()),
      ids => equal(ids, graph.nodes.map(n => n.id).sort()), 'The selected Map did not mount all saved node IDs');
    await page.evaluate(() => document.fonts.ready.then(() => true));
    await page.getByRole('button', { name: '适应画布', exact: true }).click();
    const edges = canvas.locator('.map-edges > g > path[fill="none"]');
    const rendered = await t.until(() => edges.count(), n => n === graph.edges.length,
      'The fitted Map did not render all ' + graph.edges.length + ' saved edges');
    const geometry = await edges.evaluateAll(paths => {
      const bounds = paths[0].closest('.map-canvas').getBoundingClientRect();
      const spans = paths.map(path => {
        const matrix = path.getScreenCTM();
        if (!matrix) throw new Error('Missing SVG screen transformation');
        const project = point => ({ x: matrix.a * point.x + matrix.c * point.y + matrix.e,
          y: matrix.b * point.x + matrix.d * point.y + matrix.f });
        const a = project(path.getPointAtLength(0)), b = project(path.getPointAtLength(path.getTotalLength()));
        return { dx: Math.abs(b.x - a.x), dy: Math.abs(b.y - a.y),
          inFrame: [a, b].every(p => p.x >= bounds.left && p.y >= bounds.top && p.x <= bounds.right && p.y <= bounds.bottom) };
      });
      return { horizontal: spans.filter(s => s.dx > s.dy).length, vertical: spans.filter(s => s.dy > s.dx).length,
        minSpanCSSPixels: Math.min(...spans.map(s => Math.hypot(s.dx, s.dy))),
        inFrame: spans.filter(s => s.inFrame).length, arrows: paths.filter(p => p.parentNode.childElementCount === 2).length };
    });
    const { zoom } = await observedTransform(page, graph.nodes[0]);
    t.result.graph.fitted = { rendered, zoom, ...geometry };
    assert(geometry.horizontal === graph.nodes.length - t.result.graph.rows &&
      geometry.vertical === graph.nodes.length - t.result.graph.cols && geometry.arrows === rendered &&
      geometry.minSpanCSSPixels > 6, 'Fitted SVG paths differ from the persisted directed grid');
  });
  return canvas;
}

async function engineInfo(page, t) {
  const environment = await page.evaluate(() => {
    const gl = document.createElement('canvas').getContext('webgl');
    const info = gl?.getExtension('WEBGL_debug_renderer_info');
    return { userAgent: navigator.userAgent, platform: navigator.platform, logicalProcessors: navigator.hardwareConcurrency,
      dpr: window.devicePixelRatio, width: innerWidth, height: innerHeight, graphSurface: 'HTML cards + SVG paths',
      webglProbe: gl ? { unmasked: !!info, vendor: gl.getParameter(info?.UNMASKED_VENDOR_WEBGL ?? gl.VENDOR),
        renderer: gl.getParameter(info?.UNMASKED_RENDERER_WEBGL ?? gl.RENDERER) } : null };
  });
  t.result.environment = { ...environment, browser: t.engine, version: t.browser.version(), headless: true };
}

// Decode the actual browser PNGs on a separate blank page after input. The
// measured page never receives any generated content or mutated application state.
async function pixelDifference(reader, before, after) {
  return reader.evaluate(async images => {
    const pixels = await Promise.all(images.map(async data => {
      const image = new Image(); image.src = 'data:image/png;base64,' + data; await image.decode();
      const c = document.createElement('canvas'); c.width = image.width; c.height = image.height;
      const ctx = c.getContext('2d'); ctx.drawImage(image, 0, 0); return ctx.getImageData(0, 0, c.width, c.height).data;
    }));
    if (pixels[0].length !== pixels[1].length) throw new Error('Interior screenshot size changed');
    let changed = 0;
    for (let i = 0; i < pixels[0].length; i += 4) {
      if (Math.max(...[0, 1, 2].map(k => Math.abs(pixels[0][i + k] - pixels[1][i + k]))) > 8) changed++;
    }
    return { thresholdPerChannel: 8, changedPixels: changed, pixels: pixels[0].length / 4 };
  }, [before, after].map(buf => buf.toString('base64')));
}

// This observer only records delivered trusted inputs and actual React/SVG output.
// Parent transforms can move an entire layer while its children retain identical
// attributes. Sample the two independently rendered layers in canvas CSS pixels.
function observe(canvas, { kind, probeId, timeout }) {
  const events = [], frames = [];
  let raf = null, stopped = false, previousPath, previousNode, previousEdge, lastChanged = 0;
  // Track one central SVG curve throughout the gesture, even when the camera pans.
  // A discrete auto-layout can discard clipped curves and mount different ones.
  function centralCurve() {
    const rect = canvas.getBoundingClientRect();
    let best = null, distance = Infinity;
    for (const curve of canvas.querySelectorAll('.map-edges > g > path[fill="none"]')) {
      const b = curve.getBoundingClientRect();
      const d = Math.hypot(b.left + b.width / 2 - rect.left - rect.width / 2,
        b.top + b.height / 2 - rect.top - rect.height / 2);
      if (d < distance) { best = curve; distance = d; }
    }
    return best;
  }
  let edge = centralCurve();
  const initialHidden = document.hidden;
  const target = kind === 'layout' ? document : canvas;
  const types = kind === 'layout' ? ['click'] : kind === 'zoom' ? ['wheel'] : ['pointerdown', 'pointermove', 'pointerup', 'pointercancel'];
  const input = e => {
    if (kind === 'pan' && e.type === 'pointermove' && !(e.buttons & 1)) return;
    events.push({ t: performance.now(), type: e.type, trusted: e.isTrusted, x: e.clientX, y: e.clientY,
      buttons: e.buttons, ctrl: e.ctrlKey, dy: e.deltaY, deltaMode: e.deltaMode, pointerId: e.pointerId,
      target: e.target.closest('button')?.getAttribute('aria-label') ?? e.target.tagName });
  };
  for (const type of types) target.addEventListener(type, input, { capture: true, passive: true });
  const sample = stamp => {
    const node = canvas.querySelector('.map-node[data-node-id="' + probeId + '"]');
    if (kind === 'layout' && !edge?.isConnected) edge = centralCurve();
    const t = performance.now(), d = edge?.getAttribute('d');
    const bounds = canvas.getBoundingClientRect(), card = node?.getBoundingClientRect(), curve = edge?.getBoundingClientRect();
    const x = card?.left + card?.width / 2 - bounds.left, y = card?.top + card?.height / 2 - bounds.top;
    const scale = card?.width / node?.offsetWidth;
    const edgeX = curve?.left + curve?.width / 2 - bounds.left, edgeY = curve?.top + curve?.height / 2 - bounds.top;
    const nodeKey = [x, y, scale].join('/'), edgeKey = [edgeX, edgeY, curve?.width, curve?.height].join('/');
    const moved = !!previousNode && nodeKey !== previousNode, edgeChanged = !!previousEdge && edgeKey !== previousEdge;
    const pathDataChanged = !!previousPath && d !== previousPath;
    if (moved || edgeChanged) lastChanged = t;
    frames.push({ t, stamp, x, y, scale, edgeX, edgeY, moved, edgeChanged, pathDataChanged, received: events.length,
      invalid: !d || !edge?.isConnected || !Number.isFinite(x + y + scale + edgeX + edgeY) || scale <= 0 ||
        !(curve?.width + curve?.height > 0) || document.hidden || !canvas.isConnected });
    previousNode = nodeKey; previousPath = d; previousEdge = edgeKey;
    if (!stopped) raf = requestAnimationFrame(sample);
  };
  raf = requestAnimationFrame(sample);
  function end() {
    stopped = true;
    cancelAnimationFrame(raf);
    for (const type of types) target.removeEventListener(type, input, true);
  }
  function wait(test, why, stopOnTimeout = true) {
    return new Promise((resolve, reject) => {
      let expired = false;
      const timer = setTimeout(() => {
        expired = true;
        if (stopOnTimeout) end();
        reject(new Error(why));
      }, timeout);
      const tick = () => {
        if (expired || stopped) return;
        if (test()) { clearTimeout(timer); resolve(); }
        else requestAnimationFrame(tick);
      };
      tick();
    });
  }
  return {
    ready: () => wait(() => frames.length >= 4, 'No baseline rAF callbacks from visible graph'),
    idle: async intervals => {
      const from = frames.length, interruptions = [];
      const watch = ['pointerdown', 'pointermove', 'pointerup', 'wheel', 'click', 'keydown', 'keyup',
        'touchstart', 'touchmove', 'scroll', 'resize', 'visibilitychange'];
      const record = event => interruptions.push({ type: event.type, t: performance.now() });
      const viewport = () => {
        const r = canvas.getBoundingClientRect();
        return { width: innerWidth, height: innerHeight, dpr: devicePixelRatio,
          canvas: [r.left, r.top, r.width, r.height], nodeCount: canvas.querySelectorAll('.map-node').length };
      };
      const before = viewport();
      for (const type of watch) window.addEventListener(type, record, { capture: true, passive: true });
      let timeoutReason;
      try {
        await wait(() => frames.length >= from + intervals + 1, 'Idle sampling timed out', false);
      } catch (error) { timeoutReason = error.message; }
      finally { for (const type of watch) window.removeEventListener(type, record, true); }
      const trace = { before, after: viewport(), frames: frames.slice(from), interruptions, timeoutReason };
      // Keep the observer live but start an independent warm-up and trace for the gesture.
      frames.length = events.length = 0;
      previousPath = previousEdge = previousNode = undefined;
      lastChanged = 0;
      return trace;
    },
    finish: async () => {
      const start = frames.length;
      await wait(() => frames.length >= start + 5 && performance.now() - Math.max(lastChanged, events.at(-1)?.t ?? 0) > 65,
        'Actual graph did not settle');
      end();
      return { initialHidden, frames, events };
    },
    end,
  };
}

function stats(values) {
  if (!values.length) return { samples: 0, p50Ms: null, p95Ms: null, maxMs: null };
  const sorted = [...values].sort((a, b) => a - b);
  const q = p => sorted[Math.ceil(p * sorted.length) - 1];
  return { samples: values.length, p50Ms: q(0.5), p95Ms: q(0.95), maxMs: sorted.at(-1) };
}
const differences = values => values.slice(1).map((v, i) => v - values[i]);
function idleSummary(trace, requested) {
  const { frames, interruptions, before, after, timeoutReason } = trace;
  const deltas = differences(frames.map(f => f.stamp));
  const elapsed = deltas.reduce((total, d) => total + d, 0);
  const changed = frames.filter(f => f.moved || f.edgeChanged).length;
  const invalid = frames.filter(f => f.invalid || f.received).length;
  const valid = !timeoutReason && equal(before, after) && before.nodeCount > 0 && before.dpr === 2 &&
    !interruptions.length && !changed && !invalid && deltas.length === requested && deltas.every(d => d > 0);
  return { valid, requestedIntervals: requested, timeoutReason, interruptionCount: interruptions.length,
    changedSamples: changed, invalidSamples: invalid, elapsedMs: elapsed, rafIntervals: stats(deltas),
    rafCallbacksPerSecond: valid ? 1000 * deltas.length / elapsed : null,
    timingScope: 'Consecutive idle rAF intervals with the same card and curve sampler. No input or presentation-rate inference.' };
}

function summarize(trace, kind) {
  const { events, frames } = trace;
  assert(events.length, 'No real browser input reached ' + kind);
  const first = events[0].t, last = events.at(-1).t;
  const changes = frames.filter(f => f.t >= first && (f.moved || f.edgeChanged));
  const stop = Math.max(last, changes.at(-1)?.t ?? first);
  // Bound the measured interval by the last sample before input and the first
  // after the final event or visual change. Exclude idle setup and tail frames.
  const left = frames.findLastIndex(f => f.t < first);
  const right = frames.findIndex(f => f.t >= stop);
  assert(left >= 0 && right > left, 'Missing rAF boundaries for ' + kind);
  const active = frames.slice(left, right + 1);
  const deltas = differences(active.map(f => f.stamp)), elapsed = active.at(-1).stamp - active[0].stamp;
  const changedIntervals = differences(changes.map(f => f.stamp));
  const sustained = elapsed >= 500 && deltas.length >= 20 && kind !== 'layout';
  return { inputCount: events.length, inputDurationMs: last - first, activeRafSpanMs: elapsed,
    activeFrameRange: [left, right], rafIntervals: stats(deltas), over25ms: deltas.filter(ms => ms > 25).length,
    over50ms: deltas.filter(ms => ms > 50).length, changedIntervals: stats(changedIntervals),
    changedSamples: changes.length, svgUpdates: changes.filter(f => f.edgeChanged).length,
    svgPathDataUpdates: active.filter(f => f.pathDataChanged).length,
    nodeUpdates: changes.filter(f => f.moved).length, firstObservedUpdateMs: changes.length ? changes[0].t - first : null,
    lastObservedUpdateMs: changes.length ? changes.at(-1).t - first : null,
    inputToObservedChange: stats(changes.filter(f => f.received > 0).map(f => f.t - events[f.received - 1].t)),
    latencyMeaning: 'Most recent delivered input to changed rAF sample; coalesced, not event-to-photon latency.',
    rateEligible: sustained, rafCallbacksPerSecond: sustained ? 1000 * deltas.length / elapsed : null,
    changedSamplesPerSecond: sustained ? 1000 * changes.length / elapsed : null,
    ratePolicy: 'No sustained rate calculated for one-shot layout or <500 ms or <20 frame intervals.' };
}

async function blankPoint(canvas) {
  return canvas.evaluate(el => {
    const r = el.getBoundingClientRect();
    for (let y = Math.round(r.y + 25); y < r.y + r.height * 0.8; y += 9) {
      for (let x = Math.round(r.x + 24); x < r.x + r.width * 0.72; x += 10) {
        const hit = document.elementFromPoint(x, y);
        if (hit && el.contains(hit) && !hit.closest('button,input,.map-node,.map-edge-label,.map-actions,.map-canvas-bottom')) return { x, y };
      }
    }
    throw new Error('No genuine empty background point in the Map canvas');
  });
}

async function interact(t, page, graph, kind, point, result) {
  const n = t.h.args.events;
  const pace = async start => {
    const rest = 6 - (performance.now() - start);
    if (rest > 0) await new Promise(resolve => setTimeout(resolve, Math.ceil(rest)));
  };
  if (kind === 'pan') {
    await page.mouse.down();
    try {
      for (let i = 1; i <= n; ++i) {
        const start = performance.now(), u = i / n;
        await page.mouse.move(Math.round(point.x + 97 * u + 36 * Math.sin(4 * Math.PI * u)),
          Math.round(point.y + 62 * u + 27 * Math.sin(6 * Math.PI * u)));
        await pace(start);
      }
    } finally { await page.mouse.up(); }
  } else if (kind === 'zoom') {
    await page.keyboard.down('Control');
    try {
      for (let i = 0; i < n; ++i) {
        const start = performance.now(), phase = Math.floor(i / (n / 6));
        await page.mouse.wheel(0, phase % 2 ? 7 * 120 / n : -8 * 120 / n);
        await pace(start);
      }
    } finally { await page.keyboard.up('Control'); }
  } else {
    const start = t.result.rpc.length;
    const response = operation => page.waitForResponse(res => {
      if (!res.url().endsWith('/__aexus_rpc')) return false;
      const req = res.request().postDataJSON();
      return req.operation === operation && (operation !== 'topology.update' || req.payload.id === graph.id);
    });
    const [layout, save] = await Promise.all([response('graph.layout'), response('topology.update'),
      page.getByRole('button', { name: '自动整理布局', exact: true }).click()]);
    await Promise.all([layout.finished(), save.finished()]);
    result.layout = { mode: layout.request().postDataJSON().payload.mode, rpcTraceFrom: start,
      layoutNetworkMs: layout.request().timing().responseEnd, updateNetworkMs: save.request().timing().responseEnd,
      timingScope: 'Browser request start to response end including loopback and bridge, not isolated Rust compute time.' };
  }
}

function verifyMotion(result, kind, count) {
  const { events, frames, initialHidden } = result.trace;
  const { before, after, summary, difference } = result;
  assert(!initialHidden && frames.every(f => !f.invalid), 'Hidden canvas or missing node/edge sample during ' + kind);
  assert(events.every(e => e.trusted), 'Untrusted input received during ' + kind);
  assert(summary.nodeUpdates > 0 && summary.svgUpdates > 0 && difference.changedPixels > 0,
    'Graph movement was not evidenced by node, SVG and rendered pixels during ' + kind);
  if (kind === 'layout') {
    assert(events.length === 1 && events[0].target === '自动整理布局', 'Expected one real Auto Layout button click');
    return;
  }
  assert(summary.changedSamples >= 3 && summary.nodeUpdates >= 3 && summary.svgUpdates >= 3,
    'Insufficient projected node and edge changes for continuous ' + kind);
  const start = events[0], end = events.at(-1);
  result.requestedSteps = count;
  if (kind === 'pan') {
    const moves = events.filter(e => e.type === 'pointermove');
    assert(start.type === 'pointerdown' && end.type === 'pointerup' && moves.length >= 10 &&
      events.every(e => e.pointerId === start.pointerId && e.type !== 'pointercancel'), 'No continuous pointer capture');
    const dx = end.x - start.x, dy = end.y - start.y;
    const baseline = frames[summary.activeFrameRange[0]];
    const lag = frames.filter(f => f.received).map(f => Math.hypot(
      (f.edgeX - baseline.edgeX) - (f.x - baseline.x), (f.edgeY - baseline.edgeY) - (f.y - baseline.y)));
    result.pan = { receivedMoves: moves.length, dx, dy, observedX: after.offsetX - before.offsetX,
      observedY: after.offsetY - before.offsetY, maxEdgeDriftCSSPixels: Math.max(...lag) };
    assert(lag.length && result.pan.maxEdgeDriftCSSPixels < 0.02, 'Rendered SVG edge and card drifted apart during pan');
    assert(Math.hypot(dx, dy) > 40 && Math.abs(result.pan.observedX - dx) < 0.02 &&
      Math.abs(result.pan.observedY - dy) < 0.02 && Math.abs(after.zoom - before.zoom) < 1e-6,
      'Pan did not track delivered pointer displacement');
  } else {
    assert(events.length >= 10 && events.every(e => e.ctrl && e.x === start.x && e.y === start.y) &&
      events.some(e => e.dy < 0) && events.some(e => e.dy > 0), 'Missing bidirectional Ctrl+wheel at fixed cursor');
    const x = start.x - before.canvas.x, y = start.y - before.canvas.y;
    const errors = frames.filter(f => f.received && f.moved).map(f => {
      const factor = f.scale / before.zoom;
      return Math.hypot(f.x + (x - before.left) * factor - x, f.y + (y - before.top) * factor - y);
    });
    const scales = frames.map(f => f.scale);
    result.anchor = { x, y, minScale: Math.min(...scales), maxScale: Math.max(...scales),
      observedChanges: errors.length, maxDriftCSSPixels: Math.max(...errors), allowanceCSSPixels: 0.02 };
    assert(result.anchor.maxScale - result.anchor.minScale > 0.05 && errors.length >= 3 &&
      result.anchor.maxDriftCSSPixels <= result.anchor.allowanceCSSPixels, 'Fixed-cursor zoom drift or insufficient real zoom');
  }
}

async function measure(t, page, canvas, graph, kind) {
  const probe = [...graph.nodes].sort((a, b) => Math.hypot(a.x, a.y) - Math.hypot(b.x, b.y))[0];
  const before = await observedTransform(page, probe), box = before.canvas;
  const point = kind === 'pan' ? await blankPoint(canvas) : { x: Math.round(box.x + box.width * .69), y: Math.round(box.y + box.height * .34) };
  await page.mouse.move(point.x, point.y);
  const clip = { x: Math.ceil(box.x + box.width * .2), y: Math.ceil(box.y + box.height * .2),
    width: Math.floor(box.width * .6), height: Math.floor(box.height * .6) };
  const folder = path.join(t.h.output, t.engine);
  await mkdir(folder, { recursive: true });
  const shot = suffix => page.screenshot({ clip, type: 'png', scale: 'device', path: path.join(folder, kind + '-' + suffix + '.png') });
  const first = await shot('before');
  const result = { before, point, probeId: probe.id };
  t.result.measurements[kind] = result;
  const observer = await canvas.evaluateHandle(observe, { kind, probeId: probe.id, timeout: t.h.args.timeout });
  try {
    await observer.evaluate(o => o.ready());
    const intervals = t.h.args.idleIntervals;
    if (intervals && kind !== 'layout') {
      const trace = await observer.evaluate((o, n) => o.idle(n), intervals);
      t.result.idleControls[kind] = { graphId: graph.id, probeId: probe.id, summary: idleSummary(trace, intervals), trace };
      await observer.evaluate(o => o.ready());
    }
    await t.action('Actual Map UI ' + kind, () => interact(t, page, graph, kind, point, result));
    result.trace = await observer.evaluate(o => o.finish());
  } finally {
    await observer.evaluate(o => o.end());
    await observer.dispose();
  }
  result.summary = summarize(result.trace, kind);
  result.after = await observedTransform(page, probe);
  const last = await shot('after');
  for (const png of [first, last]) assert(png.readUInt32BE(16) === 2 * clip.width && png.readUInt32BE(20) === 2 * clip.height,
    'Expected native DPR2 screenshots for the same canvas interior');
  const reader = await page.context().newPage();
  try {
    const pixels = await pixelDifference(reader, first, last);
    result.difference = { ...pixels, clip, beforeSha256: sha(first), afterSha256: sha(last) };
  } finally { await reader.close(); }
  verifyMotion(result, kind, t.h.args.events);
}

const definition = { id: 'MAP', title: 'Real graph viewport interaction and UI auto-layout observations', async run(t) {
  const graph = await graphFixture(t);
  const page = await t.newPage();
  const reader = await page.context().newPage();
  try { await engineInfo(reader, t); } finally { await reader.close(); }
  const canvas = await openGraph(t, page, graph);
  t.result.measurements = {};
  if (t.h.args.idleIntervals) t.result.idleControls = {};
  const errors = [];
  for (const kind of ['pan', 'zoom', 'layout']) {
    try {
      await measure(t, page, canvas, graph, kind);
      const saved = await topology(t, graph.id);
      const changedPositions = !equal(positions(graph), positions(saved));
      const sameIds = equal(graph.nodes.map(n => n.id).sort(), saved.nodes.map(n => n.id).sort());
      const sameLinks = equal(connections(graph), connections(saved));
      t.result.measurements[kind].persistence = { changedPositions, sameIds, sameLinks, updatedAt: saved.updatedAt };
      assert(sameIds && sameLinks, 'Saved graph identity or edges changed during ' + kind);
      if (kind === 'layout') {
        assert(changedPositions && saved.updatedAt !== graph.updatedAt, 'Auto Layout did not persist new world positions');
        assert(saved.nodes.every(n => Number.isFinite(n.x) && Number.isFinite(n.y)), 'Layout yielded invalid coordinates');
      } else {
        assert(!changedPositions && saved.updatedAt === graph.updatedAt, 'Viewport navigation modified the stored graph');
      }
    } catch (error) {
      errors.push(kind + ': ' + error.message);
    }
  }
  assert(!errors.length, errors.join(' | '));
} };

let run;
try {
  const args = options(process.argv.slice(2));
  if (args) {
    run = new MapHarness(args, [definition]);
    await run.prepare();
    await run.run();
    await run.writeReport();
    process.stdout.write(JSON.stringify({ report: path.join(run.output, 'map-performance.json'),
      results: run.results.map(r => ({ engine: r.engine, status: r.status, graph: r.graph, reason: r.reason,
        idleControls: r.idleControls && Object.fromEntries(Object.entries(r.idleControls).map(([kind, m]) => [kind, m.summary])),
        measurements: Object.fromEntries(Object.entries(r.measurements ?? {}).map(([kind, m]) => [kind, m.summary ?? null])) })),
      nativePerformanceClaim: false }) + '\n');
    if (run.results.some(r => r.status !== 'PASSED')) process.exitCode = 1;
  }
} catch (error) {
  if (run) await run.writeReport({ setupError: run.redact(String(error.stack || error)) });
  process.stderr.write('Map benchmark incomplete: ' + (run ? run.redact(error.message) : String(error)) + '\n');
  process.exitCode = 2;
}
