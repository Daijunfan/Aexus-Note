#!/usr/bin/env node
/**
 * Permanent 1,000-step randomized State-Machine Fuzzer for `tableModel.ts`.
 * Verifies ALL 9 structural invariants across arbitrary sequences of:
 *   InsertRow, RemoveRow, InsertCol, RemoveCol, SplitH, SplitV, Merge,
 *   ResizeCol, ResizeRow, Undo, Redo, and adversarial corrupted-state self-healing.
 */
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.resolve(__dirname, "../..");
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "table-fsm-"));
const outBundle = path.join(tmpDir, "tableModel.mjs");

// Compile tableModel.ts with bundled esbuild (already installed by Vite)
const esbuildBin = path.join(REPO, "node_modules/.bin/esbuild");
execFileSync(esbuildBin, [
  path.join(REPO, "src/components/editor/tableModel.ts"),
  "--bundle",
  "--format=esm",
  "--platform=node",
  `--outfile=${outBundle}`,
]);

const tm = await import(pathToFileURL(outBundle).href);

function assertInvariants(state, label) {
  const R = state.rows.length;
  const C = state.columns;
  assert.ok(R >= 1, `${label}: R < 1`);
  assert.ok(C >= 1, `${label}: C < 1`);
  assert.equal(state.richRows.length, R, `${label}: richRows.length !== R`);
  for (let r = 0; r < R; r += 1) {
    assert.equal(state.rows[r].length, C, `${label}: rows[${r}].length !== C`);
    assert.equal(state.richRows[r].length, C, `${label}: richRows[${r}].length !== C`);
  }
  const layout = tm.buildSpanLayout(R, C, state.cellSpans);
  // Exact disjoint partition check
  const covered = new Set();
  for (const [k, s] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    assert.ok(r >= 0 && r + s.rowSpan <= R, `${label}: anchor ${k} rowSpan=${s.rowSpan} OOB R=${R}`);
    assert.ok(c >= 0 && c + s.colSpan <= C, `${label}: anchor ${k} colSpan=${s.colSpan} OOB C=${C}`);
    for (let rr = r; rr < r + s.rowSpan; rr += 1) {
      for (let cc = c; cc < c + s.colSpan; cc += 1) {
        const ck = `${rr}:${cc}`;
        assert.ok(!covered.has(ck), `${label}: cell ${ck} covered twice`);
        covered.add(ck);
      }
    }
  }
  assert.equal(covered.size, R * C, `${label}: partition hole covered=${covered.size} expected=${R * C}`);
  // Zero ghost rows
  for (let r = 0; r < R; r += 1) {
    let hasAnchor = false;
    for (let c = 0; c < C; c += 1) {
      if (layout.anchors.has(`${r}:${c}`)) { hasAnchor = true; break; }
    }
    assert.ok(hasAnchor, `${label}: GHOST ROW ${r} with 0 anchors!`);
  }
  // Zero ghost columns
  for (let c = 0; c < C; c += 1) {
    let hasAnchor = false;
    for (let r = 0; r < R; r += 1) {
      if (layout.anchors.has(`${r}:${c}`)) { hasAnchor = true; break; }
    }
    assert.ok(hasAnchor, `${label}: GHOST COL ${c} with 0 anchors!`);
  }
  // Spans & colors only on live anchors
  for (const k of Object.keys(state.cellSpans)) {
    assert.ok(layout.anchors.has(k), `${label}: stale span on non-anchor ${k}`);
  }
  for (const k of Object.keys(state.cellColors)) {
    assert.ok(layout.anchors.has(k), `${label}: stale color on non-anchor ${k}`);
  }
  if (state.columnWidths && state.columnWidths.length > 0) {
    assert.equal(state.columnWidths.length, C, `${label}: columnWidths.length=${state.columnWidths.length} !== C=${C}`);
    for (const w of state.columnWidths) assert.ok(w >= 64, `${label}: width ${w} < 64`);
  }
  if (state.rowHeights && state.rowHeights.length > 0) {
    assert.equal(state.rowHeights.length, R, `${label}: rowHeights.length=${state.rowHeights.length} !== R=${R}`);
  }
}

// Deterministic PRNG (Mulberry32)
let seed = 0x20261228;
const rand = () => {
  seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const randInt = (n) => Math.floor(rand() * n);

const cloneState = (s) => JSON.parse(JSON.stringify(s));

let state = tm.compactTableGrid({
  rows: [["后渗透", "1. Mostrike项目"], ["漏洞挖掘", "1. Aexus-Omnisight"]],
  richRows: [[[{ id: "1", text: "后渗透" }], [{ id: "2", text: "1. Mostrike项目" }]], [[{ id: "3", text: "漏洞挖掘" }], [{ id: "4", text: "1. Aexus-Omnisight" }]]],
  cellColors: { "0:0": "amber", "0:1": "amber" },
  cellSpans: {},
  columnWidths: [180, 240],
  rowHeights: [],
});
assertInvariants(state, "init");

const undoStack = [];
const redoStack = [];
const opsCount = {};

for (let step = 0; step < 1000; step += 1) {
  const layout = tm.buildSpanLayout(state.rows.length, state.columns, state.cellSpans);
  const anchors = Array.from(layout.anchors.keys()).map(k => {
    const [row, col] = k.split(":").map(Number);
    return { row, col, ...layout.anchors.get(k) };
  });
  const pick = anchors[randInt(anchors.length)];
  const opIdx = randInt(11);
  let next = null;
  let opName = "";

  if (opIdx === 0 && state.rows.length < 8) {
    opName = "insertRow";
    const idx = randInt(state.rows.length + 1);
    const ins = tm.insertTableRowAt(state, idx);
    const meta = tm.remapColorsAndSpansOnInsertRow(state.rows.length, state.columns, idx, state.cellColors, state.cellSpans);
    const rh = state.rowHeights?.length === state.rows.length ? [...state.rowHeights.slice(0, idx), 0, ...state.rowHeights.slice(idx)] : undefined;
    next = tm.compactTableGrid({ ...ins, ...meta, columnWidths: state.columnWidths, rowHeights: rh });
  } else if (opIdx === 1 && state.rows.length > 1) {
    opName = "removeRow";
    const idx = randInt(state.rows.length);
    next = tm.removeTableRowWithMeta(state, idx, state.cellColors, state.cellSpans, state.columnWidths, state.rowHeights);
  } else if (opIdx === 2 && state.columns < 7) {
    opName = "insertCol";
    const idx = randInt(state.columns + 1);
    const ins = tm.insertTableColumnAt(state, idx);
    const meta = tm.remapColorsAndSpansOnInsertCol(state.rows.length, state.columns, idx, state.cellColors, state.cellSpans);
    const cw = state.columnWidths?.length === state.columns ? [...state.columnWidths.slice(0, idx), 160, ...state.columnWidths.slice(idx)] : undefined;
    next = tm.compactTableGrid({ ...ins, ...meta, columnWidths: cw, rowHeights: state.rowHeights });
  } else if (opIdx === 3 && state.columns > 1) {
    opName = "removeCol";
    const idx = randInt(state.columns);
    next = tm.removeTableColWithMeta(state, idx, state.cellColors, state.cellSpans, state.columnWidths, state.rowHeights);
  } else if (opIdx === 4 && state.columns < 7) {
    opName = "splitH";
    const res = tm.splitTableCellHorizontal(state, pick.row, pick.col, state.cellColors, state.cellSpans, state.columnWidths ?? []);
    next = tm.compactTableGrid({ ...res, columnWidths: res.columnWidths ?? state.columnWidths, rowHeights: state.rowHeights });
  } else if (opIdx === 5 && state.rows.length < 8) {
    opName = "splitV";
    const res = tm.splitTableCellVertical(state, pick.row, pick.col, state.cellColors, state.cellSpans, state.rowHeights ?? []);
    next = tm.compactTableGrid({ ...res, columnWidths: state.columnWidths, rowHeights: res.rowHeights ?? state.rowHeights });
  } else if (opIdx === 6 && anchors.length > 1) {
    opName = "merge";
    const other = anchors[randInt(anchors.length)];
    const rect = tm.normalizeCellRect(pick, other, layout);
    next = tm.mergeTableCells(state, rect, state.cellColors, state.cellSpans, state.columnWidths, state.rowHeights);
  } else if (opIdx === 7) {
    opName = "resizeCol";
    const cw = Array.from({ length: state.columns }, () => 80 + randInt(240));
    next = tm.compactTableGrid({ ...state, columnWidths: cw });
  } else if (opIdx === 8) {
    opName = "resizeRow";
    const rh = Array.from({ length: state.rows.length }, () => 40 + randInt(120));
    next = tm.compactTableGrid({ ...state, rowHeights: rh });
  } else if (opIdx === 9 && undoStack.length > 0) {
    opName = "undo";
    redoStack.push(cloneState(state));
    state = undoStack.pop();
    opsCount[opName] = (opsCount[opName] ?? 0) + 1;
    assertInvariants(state, `step=${step} op=undo`);
    continue;
  } else if (opIdx === 10 && redoStack.length > 0) {
    opName = "redo";
    undoStack.push(cloneState(state));
    state = redoStack.pop();
    opsCount[opName] = (opsCount[opName] ?? 0) + 1;
    assertInvariants(state, `step=${step} op=redo`);
    continue;
  } else {
    continue;
  }

  if (next) {
    undoStack.push(cloneState(state));
    if (undoStack.length > 50) undoStack.shift();
    redoStack.length = 0;
    state = next;
    opsCount[opName] = (opsCount[opName] ?? 0) + 1;
    assertInvariants(state, `step=${step} op=${opName}`);
  }
}

// Adversarial corrupted-state self-healing test (ghost col + ghost row + overlapping spans + stale colors + wrong widths length)
const healed = tm.compactTableGrid({
  rows: [["A", "", ""], ["", "", ""]],
  richRows: [[[{ id: "1", text: "A" }], [{ id: "2", text: "ghost" }], [{ id: "3", text: "ghost2" }]], [[{ id: "4", text: "ghost3" }], [{ id: "5", text: "" }], [{ id: "6", text: "" }]]],
  cellColors: { "0:0": "amber", "0:1": "blue", "1:2": "red" },
  cellSpans: { "0:0": { rowSpan: 2, colSpan: 3 }, "0:1": { colSpan: 99 }, "5:5": { rowSpan: 4 } },
  columnWidths: [180, 120, 90, 999],
  rowHeights: [80, 50, 999],
});
assertInvariants(healed, "adversarial-heal");
assert.equal(healed.rows.length, 1, "Ghost row not compacted");
assert.equal(healed.columns, 1, "Ghost columns not compacted");
assert.deepEqual(healed.columnWidths, [390], "Ghost column widths not merged cleanly");

fs.rmSync(tmpDir, { recursive: true, force: true });
console.log("TABLE_FSM_FUZZER_1000_STEPS: ALL PASS", JSON.stringify(opsCount));
