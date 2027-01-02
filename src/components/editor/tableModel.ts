import { parseCellMarkdown } from "./markdown";
import { array, inlineLinkHref, isRecord, makeRun, newId, record, text } from "./model";
import type { JsonRecord, NoteReference } from "./types";

export type TableCellRuns = JsonRecord[];
export type TableCellColors = Record<string, string>;
export interface TableCellSpan {
  rowSpan?: number;
  colSpan?: number;
}
export type TableCellSpans = Record<string, TableCellSpan>;

export interface NormalizedTable {
  rows: string[][];
  richRows: TableCellRuns[][];
  hasRichRows: boolean;
  columns: number;
}

export interface TableSpanLayout {
  anchors: Map<string, { rowSpan: number; colSpan: number }>;
  coveredBy: Map<string, { row: number; col: number }>;
}

export interface TableCellRect {
  top: number;
  left: number;
  bottom: number;
  right: number;
}

export const TABLE_BG_PRESETS: ReadonlyArray<{
  id: string;
  label: string;
  labelEn: string;
  hex: string;
}> = [
  { id: "amber", label: "暖黄", labelEn: "Warm Amber", hex: "#e5a900" },
  { id: "gray", label: "浅灰", labelEn: "Neutral Gray", hex: "#8e95a3" },
  { id: "blue", label: "天蓝", labelEn: "Sky Blue", hex: "#2f80ed" },
  { id: "green", label: "薄荷绿", labelEn: "Mint Green", hex: "#27ae60" },
  { id: "red", label: "柔红", labelEn: "Soft Rose", hex: "#eb5757" },
  { id: "purple", label: "薰衣草", labelEn: "Lavender", hex: "#9b51e0" },
];

export function cellCoordKey(row: number, col: number): string {
  return `${row}:${col}`;
}

export function sanitizeCellColors(raw: unknown): TableCellColors {
  if (!isRecord(raw)) return {};
  const out: TableCellColors = {};
  for (const [key, val] of Object.entries(raw)) {
    if (!/^\d+:\d+$/.test(key) || typeof val !== "string") continue;
    const trimmed = val.trim();
    if (/^#[0-9a-f]{3,8}$/i.test(trimmed) || TABLE_BG_PRESETS.some(p => p.id === trimmed)) {
      out[key] = trimmed;
    }
  }
  return out;
}

export function resolveTableCellBgHex(value: string | undefined): string | null {
  if (!value) return null;
  const preset = TABLE_BG_PRESETS.find(p => p.id === value);
  if (preset) return preset.hex;
  return /^#[0-9a-f]{3,8}$/i.test(value) ? value : null;
}

export function sanitizeCellSpans(raw: unknown): TableCellSpans {
  if (!isRecord(raw)) return {};
  const out: TableCellSpans = {};
  for (const [key, val] of Object.entries(raw)) {
    if (!/^\d+:\d+$/.test(key) || !isRecord(val)) continue;
    const rs = typeof val.rowSpan === "number" && Number.isFinite(val.rowSpan) ? Math.max(1, Math.floor(val.rowSpan)) : 1;
    const cs = typeof val.colSpan === "number" && Number.isFinite(val.colSpan) ? Math.max(1, Math.floor(val.colSpan)) : 1;
    if (rs > 1 || cs > 1) out[key] = { ...(rs > 1 ? { rowSpan: rs } : {}), ...(cs > 1 ? { colSpan: cs } : {}) };
  }
  return out;
}

/**
 * Computes a guaranteed-valid HTML table span layout (`anchors` + `coveredBy`)
 * clamping out-of-bounds or overlapping spans defensively so `<table>` DOM is always valid.
 */
export function buildSpanLayout(rowCount: number, colCount: number, spans: TableCellSpans): TableSpanLayout {
  const anchors = new Map<string, { rowSpan: number; colSpan: number }>();
  const coveredBy = new Map<string, { row: number; col: number }>();
  for (let r = 0; r < rowCount; r += 1) {
    for (let c = 0; c < colCount; c += 1) {
      const k = cellCoordKey(r, c);
      if (coveredBy.has(k)) continue;
      const spec = spans[k];
      let rs = Math.max(1, Math.min(rowCount - r, Math.floor(spec?.rowSpan ?? 1)));
      let cs = Math.max(1, Math.min(colCount - c, Math.floor(spec?.colSpan ?? 1)));
      // Shrink colSpan first if colliding with an already-covered cell
      while (cs > 1) {
        let collision = false;
        for (let cc = c; cc < c + cs; cc += 1) {
          if (coveredBy.has(cellCoordKey(r, cc))) { collision = true; break; }
        }
        if (!collision) break;
        cs -= 1;
      }
      while (rs > 1) {
        let collision = false;
        for (let rr = r; rr < r + rs; rr += 1) {
          for (let cc = c; cc < c + cs; cc += 1) {
            if (coveredBy.has(cellCoordKey(rr, cc))) { collision = true; break; }
          }
          if (collision) break;
        }
        if (!collision) break;
        rs -= 1;
      }
      anchors.set(k, { rowSpan: rs, colSpan: cs });
      for (let rr = r; rr < r + rs; rr += 1) {
        for (let cc = c; cc < c + cs; cc += 1) {
          if (rr === r && cc === c) continue;
          coveredBy.set(cellCoordKey(rr, cc), { row: r, col: c });
        }
      }
    }
  }
  return { anchors, coveredBy };
}

export function layoutToSpans(layout: TableSpanLayout): TableCellSpans {
  const out: TableCellSpans = {};
  for (const [k, span] of layout.anchors.entries()) {
    if (span.rowSpan > 1 || span.colSpan > 1) {
      out[k] = {
        ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}),
        ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}),
      };
    }
  }
  return out;
}

/** Expands a cell rectangle until no spanning cell is partially cut across its boundary. */
export function normalizeCellRect(
  a: { row: number; col: number },
  b: { row: number; col: number },
  layout: TableSpanLayout,
): TableCellRect {
  let top = Math.min(a.row, b.row);
  let bottom = Math.max(a.row, b.row);
  let left = Math.min(a.col, b.col);
  let right = Math.max(a.col, b.col);
  let changed = true;
  while (changed) {
    changed = false;
    for (let r = top; r <= bottom; r += 1) {
      for (let c = left; c <= right; c += 1) {
        const k = cellCoordKey(r, c);
        const origin = layout.coveredBy.get(k) ?? { row: r, col: c };
        const span = layout.anchors.get(cellCoordKey(origin.row, origin.col)) ?? { rowSpan: 1, colSpan: 1 };
        const nTop = Math.min(top, origin.row);
        const nLeft = Math.min(left, origin.col);
        const nBottom = Math.max(bottom, origin.row + span.rowSpan - 1);
        const nRight = Math.max(right, origin.col + span.colSpan - 1);
        if (nTop !== top || nLeft !== left || nBottom !== bottom || nRight !== right) {
          top = nTop; left = nLeft; bottom = nBottom; right = nRight;
          changed = true;
        }
      }
    }
  }
  return { top, left, bottom, right };
}

export interface CompactTableState {
  rows: string[][];
  richRows: TableCellRuns[][];
  columns: number;
  cellColors: TableCellColors;
  cellSpans: TableCellSpans;
  columnWidths?: number[];
  rowHeights?: number[];
}

/**
 * Canonical table state-machine compactor & self-healer:
 * Guarantees after ANY sequence of splits, merges, inserts, deletes, resizes, or Undo/Redo:
 *   1. Rectangular grid (`R >= 1, C >= 1`, every row has length `C`).
 *   2. Exact disjoint partition of `[0..R-1] x [0..C-1]` (zero overlapping/out-of-bounds spans).
 *   3. Zero ghost rows (every logical row has >= 1 visible anchor cell).
 *   4. Zero ghost columns (every logical column has >= 1 visible anchor cell).
 *   5. `cellColors` only exist on live anchor cells; `columnWidths`/`rowHeights` match `C`/`R`.
 */
export function compactTableGrid(input: {
  rows: string[][];
  richRows: TableCellRuns[][];
  cellColors?: TableCellColors;
  cellSpans?: TableCellSpans;
  columnWidths?: readonly number[];
  rowHeights?: readonly number[];
}): CompactTableState {
  let rowCount = Math.max(1, input.rows.length, input.richRows.length);
  let colCount = Math.max(
    1,
    ...input.rows.map(r => r.length),
    ...input.richRows.map(r => r.length),
  );
  let rows: string[][] = Array.from({ length: rowCount }, (_, r) =>
    Array.from({ length: colCount }, (_, c) => input.rows[r]?.[c] ?? ""),
  );
  let richRows: TableCellRuns[][] = Array.from({ length: rowCount }, (_, r) =>
    Array.from({ length: colCount }, (_, c) => {
      const cell = input.richRows[r]?.[c];
      return Array.isArray(cell) ? normalizeCellRuns(cell) : [makeRun(rows[r][c])];
    }),
  );
  for (let r = 0; r < rowCount; r += 1) {
    for (let c = 0; c < colCount; c += 1) {
      rows[r][c] = runsToPlainText(richRows[r][c]);
    }
  }
  let colors: TableCellColors = sanitizeCellColors(input.cellColors);
  let spans: TableCellSpans = sanitizeCellSpans(input.cellSpans);
  let colWidths: number[] | undefined = Array.isArray(input.columnWidths) && input.columnWidths.some(w => w >= 64)
    ? Array.from({ length: colCount }, (_, c) => {
        const w = Math.round(input.columnWidths![c] ?? 0);
        return w >= 64 ? Math.min(960, w) : 160;
      })
    : undefined;
  let rowHeights: number[] | undefined = Array.isArray(input.rowHeights) && input.rowHeights.some(h => h >= 36)
    ? Array.from({ length: rowCount }, (_, r) => {
        const h = Math.round(input.rowHeights![r] ?? 0);
        return h >= 36 ? Math.min(720, h) : 0;
      })
    : undefined;

  // Iterate until fixed point: remove any ghost row or ghost column
  for (let guard = 0; guard < 128; guard += 1) {
    const layout = buildSpanLayout(rowCount, colCount, spans);
    // Clean stale colors/spans on covered cells
    const cleanColors: TableCellColors = {};
    for (const k of layout.anchors.keys()) {
      if (colors[k]) cleanColors[k] = colors[k];
    }
    colors = cleanColors;
    spans = layoutToSpans(layout);

    // Find first ghost row (a row with 0 anchor cells starting on it)
    let ghostRow = -1;
    if (rowCount > 1) {
      for (let r = 0; r < rowCount; r += 1) {
        let hasAnchor = false;
        for (let c = 0; c < colCount; c += 1) {
          if (layout.anchors.has(cellCoordKey(r, c))) { hasAnchor = true; break; }
        }
        if (!hasAnchor) { ghostRow = r; break; }
      }
    }
    if (ghostRow >= 0) {
      const nextSpans: TableCellSpans = {};
      const nextColors: TableCellColors = {};
      for (const [k, s] of layout.anchors.entries()) {
        const [r, c] = k.split(":").map(Number);
        const nr = r > ghostRow ? r - 1 : r;
        const nrs = r < ghostRow && r + s.rowSpan > ghostRow ? s.rowSpan - 1 : s.rowSpan;
        const nk = cellCoordKey(nr, c);
        if (nrs > 1 || s.colSpan > 1) {
          nextSpans[nk] = { ...(nrs > 1 ? { rowSpan: nrs } : {}), ...(s.colSpan > 1 ? { colSpan: s.colSpan } : {}) };
        }
        if (colors[k]) nextColors[nk] = colors[k];
      }
      rows.splice(ghostRow, 1);
      richRows.splice(ghostRow, 1);
      if (rowHeights) {
        const removed = rowHeights.splice(ghostRow, 1)[0] ?? 0;
        if (ghostRow > 0 && removed >= 36 && rowHeights[ghostRow - 1] >= 36) {
          rowHeights[ghostRow - 1] = Math.min(720, rowHeights[ghostRow - 1] + removed);
        }
      }
      rowCount -= 1;
      spans = nextSpans;
      colors = nextColors;
      continue;
    }

    // Find first ghost column (a column with 0 anchor cells starting on it)
    let ghostCol = -1;
    if (colCount > 1) {
      for (let c = 0; c < colCount; c += 1) {
        let hasAnchor = false;
        for (let r = 0; r < rowCount; r += 1) {
          if (layout.anchors.has(cellCoordKey(r, c))) { hasAnchor = true; break; }
        }
        if (!hasAnchor) { ghostCol = c; break; }
      }
    }
    if (ghostCol >= 0) {
      const nextSpans: TableCellSpans = {};
      const nextColors: TableCellColors = {};
      for (const [k, s] of layout.anchors.entries()) {
        const [r, c] = k.split(":").map(Number);
        const nc = c > ghostCol ? c - 1 : c;
        const ncs = c < ghostCol && c + s.colSpan > ghostCol ? s.colSpan - 1 : s.colSpan;
        const nk = cellCoordKey(r, nc);
        if (s.rowSpan > 1 || ncs > 1) {
          nextSpans[nk] = { ...(s.rowSpan > 1 ? { rowSpan: s.rowSpan } : {}), ...(ncs > 1 ? { colSpan: ncs } : {}) };
        }
        if (colors[k]) nextColors[nk] = colors[k];
      }
      for (let r = 0; r < rowCount; r += 1) {
        rows[r].splice(ghostCol, 1);
        richRows[r].splice(ghostCol, 1);
      }
      if (colWidths) {
        const removed = colWidths.splice(ghostCol, 1)[0] ?? 0;
        if (ghostCol > 0 && removed > 0) {
          colWidths[ghostCol - 1] = Math.min(960, (colWidths[ghostCol - 1] ?? 160) + removed);
        }
      }
      colCount -= 1;
      spans = nextSpans;
      colors = nextColors;
      continue;
    }

    break;
  }

  // Clear content of covered cells so plain rows/FTS5/Markdown never carry orphaned hidden text
  const finalLayout = buildSpanLayout(rowCount, colCount, spans);
  for (const covKey of finalLayout.coveredBy.keys()) {
    const [r, c] = covKey.split(":").map(Number);
    rows[r][c] = "";
    richRows[r][c] = [makeRun("")];
  }

  return {
    rows,
    richRows,
    columns: colCount,
    cellColors: colors,
    cellSpans: spans,
    ...(colWidths ? { columnWidths: colWidths } : {}),
    ...(rowHeights && rowHeights.some(h => h >= 36) ? { rowHeights } : {}),
  };
}

export function remapColorsAndSpansOnInsertRow(
  rowCount: number,
  colCount: number,
  insertIdx: number,
  colors: TableCellColors,
  spans: TableCellSpans,
): { cellColors: TableCellColors; cellSpans: TableCellSpans } {
  const layout = buildSpanLayout(rowCount, colCount, spans);
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, span] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    const nr = r >= insertIdx ? r + 1 : r;
    const nrs = r < insertIdx && r + span.rowSpan > insertIdx ? span.rowSpan + 1 : span.rowSpan;
    const nk = cellCoordKey(nr, c);
    if (nrs > 1 || span.colSpan > 1) {
      nextSpans[nk] = { ...(nrs > 1 ? { rowSpan: nrs } : {}), ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  return { cellColors: nextColors, cellSpans: nextSpans };
}

export function remapColorsAndSpansOnInsertCol(
  rowCount: number,
  colCount: number,
  insertIdx: number,
  colors: TableCellColors,
  spans: TableCellSpans,
): { cellColors: TableCellColors; cellSpans: TableCellSpans } {
  const layout = buildSpanLayout(rowCount, colCount, spans);
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, span] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    const nc = c >= insertIdx ? c + 1 : c;
    const ncs = c < insertIdx && c + span.colSpan > insertIdx ? span.colSpan + 1 : span.colSpan;
    const nk = cellCoordKey(r, nc);
    if (span.rowSpan > 1 || ncs > 1) {
      nextSpans[nk] = { ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}), ...(ncs > 1 ? { colSpan: ncs } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  return { cellColors: nextColors, cellSpans: nextSpans };
}

export function removeTableRowWithMeta(
  table: NormalizedTable,
  rowIndex: number,
  colors: TableCellColors,
  spans: TableCellSpans,
  colWidths?: readonly number[],
  rowHeights?: readonly number[],
): CompactTableState | null {
  if (table.rows.length <= 1 || rowIndex < 0 || rowIndex >= table.rows.length) return null;
  const layout = buildSpanLayout(table.rows.length, table.columns, spans);
  const nextRows = table.rows.map(r => r.slice());
  const nextRich = table.richRows.map(r => r.slice());
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, span] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    if (r === rowIndex) {
      if (span.rowSpan > 1 && rowIndex + 1 < table.rows.length) {
        // Carry anchored content down to the next row before removing rowIndex
        nextRows[rowIndex + 1][c] = table.rows[r][c];
        nextRich[rowIndex + 1][c] = table.richRows[r][c];
        const nk = cellCoordKey(rowIndex, c);
        const nrs = span.rowSpan - 1;
        if (nrs > 1 || span.colSpan > 1) {
          nextSpans[nk] = { ...(nrs > 1 ? { rowSpan: nrs } : {}), ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}) };
        }
        if (colors[k]) nextColors[nk] = colors[k];
      }
      continue;
    }
    const nr = r > rowIndex ? r - 1 : r;
    const nrs = r < rowIndex && r + span.rowSpan > rowIndex ? span.rowSpan - 1 : span.rowSpan;
    const nk = cellCoordKey(nr, c);
    if (nrs > 1 || span.colSpan > 1) {
      nextSpans[nk] = { ...(nrs > 1 ? { rowSpan: nrs } : {}), ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  nextRows.splice(rowIndex, 1);
  nextRich.splice(rowIndex, 1);
  const nextHeights = Array.isArray(rowHeights) && rowHeights.length === table.rows.length
    ? rowHeights.filter((_, idx) => idx !== rowIndex)
    : undefined;
  return compactTableGrid({
    rows: nextRows,
    richRows: nextRich,
    cellColors: nextColors,
    cellSpans: nextSpans,
    columnWidths: colWidths,
    rowHeights: nextHeights,
  });
}

export function removeTableColWithMeta(
  table: NormalizedTable,
  colIndex: number,
  colors: TableCellColors,
  spans: TableCellSpans,
  colWidths?: readonly number[],
  rowHeights?: readonly number[],
): CompactTableState | null {
  if (table.columns <= 1 || colIndex < 0 || colIndex >= table.columns) return null;
  const layout = buildSpanLayout(table.rows.length, table.columns, spans);
  const nextRows = table.rows.map(r => r.slice());
  const nextRich = table.richRows.map(r => r.slice());
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, span] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    if (c === colIndex) {
      if (span.colSpan > 1 && colIndex + 1 < table.columns) {
        nextRows[r][colIndex + 1] = table.rows[r][c];
        nextRich[r][colIndex + 1] = table.richRows[r][c];
        const nk = cellCoordKey(r, colIndex);
        const ncs = span.colSpan - 1;
        if (span.rowSpan > 1 || ncs > 1) {
          nextSpans[nk] = { ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}), ...(ncs > 1 ? { colSpan: ncs } : {}) };
        }
        if (colors[k]) nextColors[nk] = colors[k];
      }
      continue;
    }
    const nc = c > colIndex ? c - 1 : c;
    const ncs = c < colIndex && c + span.colSpan > colIndex ? span.colSpan - 1 : span.colSpan;
    const nk = cellCoordKey(r, nc);
    if (span.rowSpan > 1 || ncs > 1) {
      nextSpans[nk] = { ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}), ...(ncs > 1 ? { colSpan: ncs } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  for (let r = 0; r < nextRows.length; r += 1) {
    nextRows[r].splice(colIndex, 1);
    nextRich[r].splice(colIndex, 1);
  }
  const nextWidths = Array.isArray(colWidths) && colWidths.length === table.columns
    ? colWidths.filter((_, idx) => idx !== colIndex)
    : undefined;
  return compactTableGrid({
    rows: nextRows,
    richRows: nextRich,
    cellColors: nextColors,
    cellSpans: nextSpans,
    columnWidths: nextWidths,
    rowHeights,
  });
}

/** Merge a normalized rectangle of cells into one spanned cell, concatenating non-empty runs cleanly. */
export function mergeTableCells(
  table: NormalizedTable,
  rect: TableCellRect,
  colors: TableCellColors,
  spans: TableCellSpans,
  colWidths?: readonly number[],
  rowHeights?: readonly number[],
): CompactTableState {
  const layout = buildSpanLayout(table.rows.length, table.columns, spans);
  const norm = normalizeCellRect({ row: rect.top, col: rect.left }, { row: rect.bottom, col: rect.right }, layout);
  const rowSpan = norm.bottom - norm.top + 1;
  const colSpan = norm.right - norm.left + 1;
  const nextRows = table.rows.map(r => r.slice());
  const nextRich = table.richRows.map(r => r.slice());
  const nextColors: TableCellColors = { ...colors };
  const nextSpans: TableCellSpans = layoutToSpans(layout);

  const mergedRuns: TableCellRuns = [];
  let anchorColor = colors[cellCoordKey(norm.top, norm.left)];
  for (let r = norm.top; r <= norm.bottom; r += 1) {
    for (let c = norm.left; c <= norm.right; c += 1) {
      const k = cellCoordKey(r, c);
      if (!anchorColor && colors[k]) anchorColor = colors[k];
      if (r !== norm.top || c !== norm.left) {
        delete nextColors[k];
      }
      delete nextSpans[k];
      if (!layout.coveredBy.has(k)) {
        const cellRuns = table.richRows[r]?.[c] ?? [];
        const plain = runsToPlainText(cellRuns);
        if (plain || cellRuns.some(item => text(item.latexExpression))) {
          if (mergedRuns.length > 0) mergedRuns.push(makeRun("\n"));
          for (const run of cellRuns) mergedRuns.push({ ...run, id: newId() });
        }
      }
      nextRows[r][c] = "";
      nextRich[r][c] = [makeRun("")];
    }
  }
  const finalRuns = normalizeCellRuns(mergedRuns);
  nextRich[norm.top][norm.left] = finalRuns;
  nextRows[norm.top][norm.left] = runsToPlainText(finalRuns);
  const anchorKey = cellCoordKey(norm.top, norm.left);
  if (rowSpan > 1 || colSpan > 1) {
    nextSpans[anchorKey] = { ...(rowSpan > 1 ? { rowSpan } : {}), ...(colSpan > 1 ? { colSpan } : {}) };
  }
  if (anchorColor) nextColors[anchorKey] = anchorColor;
  return compactTableGrid({
    rows: nextRows,
    richRows: nextRich,
    cellColors: nextColors,
    cellSpans: nextSpans,
    columnWidths: colWidths,
    rowHeights,
  });
}

/**
 * Split cell `(row, col)` horizontally into two side-by-side columns:
 * - If `colSpan > 1`: divides its span without altering any other row.
 * - If `colSpan === 1`: inserts a sub-column at `col + 1` and increments `colSpan`
 *   on every other row's covering cell so ONLY `(row, col)` splits visually!
 */
export function splitTableCellHorizontal(
  table: NormalizedTable,
  row: number,
  col: number,
  colors: TableCellColors,
  spans: TableCellSpans,
  colWidths: readonly number[],
): {
  rows: string[][];
  richRows: TableCellRuns[][];
  cellColors: TableCellColors;
  cellSpans: TableCellSpans;
  columnWidths?: number[];
  newCell: { row: number; col: number };
} {
  const layout = buildSpanLayout(table.rows.length, table.columns, spans);
  const anchor = layout.coveredBy.get(cellCoordKey(row, col)) ?? { row, col };
  const anchorKey = cellCoordKey(anchor.row, anchor.col);
  const span = layout.anchors.get(anchorKey) ?? { rowSpan: 1, colSpan: 1 };

  if (span.colSpan > 1) {
    const leftSpan = Math.floor(span.colSpan / 2);
    const rightSpan = span.colSpan - leftSpan;
    const nextSpans = layoutToSpans(layout);
    const nextColors = { ...colors };
    if (span.rowSpan > 1 || leftSpan > 1) {
      nextSpans[anchorKey] = { ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}), ...(leftSpan > 1 ? { colSpan: leftSpan } : {}) };
    } else {
      delete nextSpans[anchorKey];
    }
    const rightCol = anchor.col + leftSpan;
    const rightKey = cellCoordKey(anchor.row, rightCol);
    if (span.rowSpan > 1 || rightSpan > 1) {
      nextSpans[rightKey] = { ...(span.rowSpan > 1 ? { rowSpan: span.rowSpan } : {}), ...(rightSpan > 1 ? { colSpan: rightSpan } : {}) };
    }
    if (colors[anchorKey]) nextColors[rightKey] = colors[anchorKey];
    const nextRows = table.rows.map(r => r.slice());
    const nextRich = table.richRows.map(r => r.slice());
    nextRows[anchor.row][rightCol] = "";
    nextRich[anchor.row][rightCol] = [makeRun("")];
    return {
      rows: nextRows,
      richRows: nextRich,
      cellColors: nextColors,
      cellSpans: nextSpans,
      newCell: { row: anchor.row, col: rightCol },
    };
  }

  // Splitting a 1-column-wide cell: insert a sub-column at `anchor.col + 1`,
  // and expand `colSpan` on every row NOT covered by `anchor` so only `anchor` splits!
  const insertIdx = anchor.col + 1;
  const inserted = insertTableColumnAt(table, insertIdx);
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, s] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    const nc = c >= insertIdx ? c + 1 : c;
    const isTarget = r === anchor.row && c === anchor.col;
    const coversSplitCol = c <= anchor.col && c + s.colSpan > anchor.col;
    const ncs = !isTarget && coversSplitCol ? s.colSpan + 1 : s.colSpan;
    const nk = cellCoordKey(r, nc);
    if (s.rowSpan > 1 || ncs > 1) {
      nextSpans[nk] = { ...(s.rowSpan > 1 ? { rowSpan: s.rowSpan } : {}), ...(ncs > 1 ? { colSpan: ncs } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  const rightKey = cellCoordKey(anchor.row, insertIdx);
  if (span.rowSpan > 1) nextSpans[rightKey] = { rowSpan: span.rowSpan };
  if (colors[anchorKey]) nextColors[rightKey] = colors[anchorKey];

  let nextWidths: number[] | undefined;
  if (colWidths.length === table.columns && colWidths.some(w => w >= 64)) {
    const orig = Math.max(128, colWidths[anchor.col] ?? 180);
    const half = Math.max(64, Math.floor(orig / 2));
    nextWidths = [...colWidths.slice(0, anchor.col), half, Math.max(64, orig - half), ...colWidths.slice(anchor.col + 1)];
  }
  return {
    rows: inserted.rows,
    richRows: inserted.richRows,
    cellColors: nextColors,
    cellSpans: nextSpans,
    ...(nextWidths ? { columnWidths: nextWidths } : {}),
    newCell: { row: anchor.row, col: insertIdx },
  };
}

/**
 * Split cell `(row, col)` vertically into two stacked rows:
 * - If `rowSpan > 1`: divides its span without altering any other column.
 * - If `rowSpan === 1`: inserts a sub-row at `row + 1` and increments `rowSpan`
 *   on every other column's covering cell so ONLY `(row, col)` splits visually!
 */
export function splitTableCellVertical(
  table: NormalizedTable,
  row: number,
  col: number,
  colors: TableCellColors,
  spans: TableCellSpans,
  rowHeights: readonly number[],
): {
  rows: string[][];
  richRows: TableCellRuns[][];
  cellColors: TableCellColors;
  cellSpans: TableCellSpans;
  rowHeights?: number[];
  newCell: { row: number; col: number };
} {
  const layout = buildSpanLayout(table.rows.length, table.columns, spans);
  const anchor = layout.coveredBy.get(cellCoordKey(row, col)) ?? { row, col };
  const anchorKey = cellCoordKey(anchor.row, anchor.col);
  const span = layout.anchors.get(anchorKey) ?? { rowSpan: 1, colSpan: 1 };

  if (span.rowSpan > 1) {
    const topSpan = Math.floor(span.rowSpan / 2);
    const bottomSpan = span.rowSpan - topSpan;
    const nextSpans = layoutToSpans(layout);
    const nextColors = { ...colors };
    if (topSpan > 1 || span.colSpan > 1) {
      nextSpans[anchorKey] = { ...(topSpan > 1 ? { rowSpan: topSpan } : {}), ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}) };
    } else {
      delete nextSpans[anchorKey];
    }
    const bottomRow = anchor.row + topSpan;
    const bottomKey = cellCoordKey(bottomRow, anchor.col);
    if (bottomSpan > 1 || span.colSpan > 1) {
      nextSpans[bottomKey] = { ...(bottomSpan > 1 ? { rowSpan: bottomSpan } : {}), ...(span.colSpan > 1 ? { colSpan: span.colSpan } : {}) };
    }
    if (colors[anchorKey]) nextColors[bottomKey] = colors[anchorKey];
    const nextRows = table.rows.map(r => r.slice());
    const nextRich = table.richRows.map(r => r.slice());
    nextRows[bottomRow][anchor.col] = "";
    nextRich[bottomRow][anchor.col] = [makeRun("")];
    return {
      rows: nextRows,
      richRows: nextRich,
      cellColors: nextColors,
      cellSpans: nextSpans,
      newCell: { row: bottomRow, col: anchor.col },
    };
  }

  // Splitting a 1-row-tall cell: insert a sub-row at `anchor.row + 1`,
  // and expand `rowSpan` on every other column's covering cell so ONLY `anchor` splits!
  const insertIdx = anchor.row + 1;
  const inserted = insertTableRowAt(table, insertIdx);
  const nextColors: TableCellColors = {};
  const nextSpans: TableCellSpans = {};
  for (const [k, s] of layout.anchors.entries()) {
    const [r, c] = k.split(":").map(Number);
    const nr = r >= insertIdx ? r + 1 : r;
    const isTarget = r === anchor.row && c === anchor.col;
    const coversSplitRow = r <= anchor.row && r + s.rowSpan > anchor.row;
    const nrs = !isTarget && coversSplitRow ? s.rowSpan + 1 : s.rowSpan;
    const nk = cellCoordKey(nr, c);
    if (nrs > 1 || s.colSpan > 1) {
      nextSpans[nk] = { ...(nrs > 1 ? { rowSpan: nrs } : {}), ...(s.colSpan > 1 ? { colSpan: s.colSpan } : {}) };
    }
    if (colors[k]) nextColors[nk] = colors[k];
  }
  const bottomKey = cellCoordKey(insertIdx, anchor.col);
  if (span.colSpan > 1) nextSpans[bottomKey] = { colSpan: span.colSpan };
  if (colors[anchorKey]) nextColors[bottomKey] = colors[anchorKey];

  let nextHeights: number[] | undefined;
  if (rowHeights.length === table.rows.length && rowHeights.some(h => h >= 36)) {
    const orig = rowHeights[anchor.row] ?? 0;
    const half = orig >= 72 ? Math.floor(orig / 2) : 0;
    nextHeights = [...rowHeights.slice(0, anchor.row), half, half, ...rowHeights.slice(anchor.row + 1)];
  }
  return {
    rows: inserted.rows,
    richRows: inserted.richRows,
    cellColors: nextColors,
    cellSpans: nextSpans,
    ...(nextHeights ? { rowHeights: nextHeights } : {}),
    newCell: { row: insertIdx, col: anchor.col },
  };
}

export function normalizeCellRuns(runs: readonly unknown[]): TableCellRuns {
  const result: TableCellRuns = [];
  let preservedEmptyId = "";
  for (const item of runs) {
    if (!isRecord(item)) continue;
    const runText = text(item.text);
    const expr = text(item.latexExpression);
    if (!runText && !expr) {
      if (!preservedEmptyId) preservedEmptyId = text(item.id);
      continue;
    }
    result.push({
      ...makeRun(runText || (expr ? "$" + expr + "$" : "")),
      ...item,
      id: text(item.id) || newId(),
      text: runText || (expr ? "$" + expr + "$" : ""),
    });
  }
  return result.length ? result : [makeRun("", preservedEmptyId ? { id: preservedEmptyId } : {})];
}

export function runsToPlainText(runs: readonly unknown[]): string {
  return runs.map(item => {
    const r = record(item);
    const runText = text(r.text);
    if (runText) return runText;
    const expr = text(r.latexExpression);
    return expr ? "$" + expr + "$" : "";
  }).join("");
}

/**
 * Hydrates a table cell into rich `TextRun[]`:
 * - When `richRuns` is already stored (array), it is authoritative and never re-parsed.
 * - When `richRuns` is absent (legacy saved note/page with raw `**bold**` or `<br>`),
 *   it decodes `<br>` outside code and parses boundary-safe GFM inline Markdown
 *   without mangling identifiers like `CVE_2026_001`, `foo_bar_baz`, or `2 * 3 * 4`.
 */
export function hydrateTableCell(
  rawText: string,
  richRuns?: unknown,
  notes: readonly NoteReference[] = [],
): TableCellRuns {
  if (Array.isArray(richRuns)) {
    return normalizeCellRuns(richRuns);
  }
  if (!rawText) return [makeRun("")];
  return normalizeCellRuns(parseCellMarkdown(rawText, notes));
}

export function normalizeTableData(
  rawRows: unknown,
  rawRichRows?: unknown,
  notes: readonly NoteReference[] = [],
  minRows = 0,
): NormalizedTable {
  const inputRows = array(rawRows).map(row => array(row).map(cell => text(cell)));
  const inputRich = Array.isArray(rawRichRows) ? rawRichRows : null;
  const rowCount = Math.max(minRows, inputRows.length, inputRich ? inputRich.length : 0);
  const columns = Math.max(
    1,
    ...inputRows.map(row => row.length),
    ...(inputRich ? inputRich.map(row => array(row).length) : [0]),
  );

  const richRows: TableCellRuns[][] = [];
  const rows: string[][] = [];

  for (let r = 0; r < rowCount; r += 1) {
    const srcRow = inputRows[r] ?? [];
    const srcRichRow = inputRich && Array.isArray(inputRich[r]) ? inputRich[r] as unknown[] : null;
    const outRichRow: TableCellRuns[] = [];
    const outPlainRow: string[] = [];
    for (let c = 0; c < columns; c += 1) {
      const rawCell = srcRow[c] ?? "";
      const richCell = srcRichRow && c < srcRichRow.length ? srcRichRow[c] : undefined;
      const runs = hydrateTableCell(rawCell, richCell, notes);
      outRichRow.push(runs);
      outPlainRow.push(runsToPlainText(runs));
    }
    richRows.push(outRichRow);
    rows.push(outPlainRow);
  }

  return { rows, richRows, hasRichRows: inputRich !== null, columns };
}

export function setTableCell(
  table: NormalizedTable,
  row: number,
  column: number,
  runs: readonly unknown[],
): { rows: string[][]; richRows: TableCellRuns[][] } {
  if (row < 0 || row >= table.rows.length || column < 0 || column >= table.columns) {
    return { rows: table.rows, richRows: table.richRows };
  }
  const normalizedRuns = normalizeCellRuns(runs);
  const plain = runsToPlainText(normalizedRuns);
  const nextRows = table.rows.map((r, rIdx) => (rIdx === row ? r.slice() : r));
  const nextRich = table.richRows.map((r, rIdx) => (rIdx === row ? r.slice() : r));
  while (nextRows[row].length < table.columns) nextRows[row].push("");
  while (nextRich[row].length < table.columns) nextRich[row].push([makeRun("")]);
  nextRows[row][column] = plain;
  nextRich[row][column] = normalizedRuns;
  return { rows: nextRows, richRows: nextRich };
}

export function addTableRow(
  table: NormalizedTable,
): { rows: string[][]; richRows: TableCellRuns[][] } {
  return insertTableRowAt(table, table.rows.length);
}

export function insertTableRowAt(
  table: NormalizedTable,
  rowIndex: number,
): { rows: string[][]; richRows: TableCellRuns[][] } {
  const cols = Math.max(1, table.columns);
  const idx = Math.max(0, Math.min(table.rows.length, rowIndex));
  const newPlain = Array.from({ length: cols }, () => "");
  const newRich = Array.from({ length: cols }, () => [makeRun("")]);
  return {
    rows: [...table.rows.slice(0, idx), newPlain, ...table.rows.slice(idx)],
    richRows: [...table.richRows.slice(0, idx), newRich, ...table.richRows.slice(idx)],
  };
}

export function removeTableRow(
  table: NormalizedTable,
  rowIndex: number,
): { rows: string[][]; richRows: TableCellRuns[][] } | null {
  if (table.rows.length <= 1) return null;
  return {
    rows: table.rows.filter((_, idx) => idx !== rowIndex),
    richRows: table.richRows.filter((_, idx) => idx !== rowIndex),
  };
}

export function addTableColumn(
  table: NormalizedTable,
): { rows: string[][]; richRows: TableCellRuns[][] } {
  return insertTableColumnAt(table, table.columns);
}

export function insertTableColumnAt(
  table: NormalizedTable,
  columnIndex: number,
): { rows: string[][]; richRows: TableCellRuns[][] } {
  if (!table.rows.length) {
    return { rows: [[""]], richRows: [[[makeRun("")]]] };
  }
  const idx = Math.max(0, Math.min(table.columns, columnIndex));
  return {
    rows: table.rows.map(row => {
      const padded = row.length < table.columns
        ? [...row, ...Array<string>(table.columns - row.length).fill("")]
        : row.slice();
      padded.splice(idx, 0, "");
      return padded;
    }),
    richRows: table.richRows.map(row => {
      const padded = row.length < table.columns
        ? [...row, ...Array.from({ length: table.columns - row.length }, () => [makeRun("")])]
        : row.slice();
      padded.splice(idx, 0, [makeRun("")]);
      return padded;
    }),
  };
}

export function removeTableColumn(
  table: NormalizedTable,
  columnIndex: number,
): { rows: string[][]; richRows: TableCellRuns[][] } | null {
  if (table.columns <= 1) return null;
  return {
    rows: table.rows.map(row => row.filter((_, idx) => idx !== columnIndex)),
    richRows: table.richRows.map(row => row.filter((_, idx) => idx !== columnIndex)),
  };
}

export function cloneRichRowsWithFreshIds(richRows: unknown): TableCellRuns[][] | undefined {
  if (!Array.isArray(richRows)) return undefined;
  return richRows.map(row =>
    array(row).map(cell =>
      normalizeCellRuns(
        array(cell).map(run => {
          if (!isRecord(run)) return run;
          const copy: JsonRecord = { ...run, id: newId() };
          delete copy.mathResult;
          return copy;
        }),
      ),
    ),
  );
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

export function richRunsToHtml(runs: readonly unknown[]): string {
  return runs.map(item => {
    const r = record(item);
    const expr = text(r.latexExpression);
    if (expr) return `<code>${escapeHtml("$" + expr + "$")}</code>`;
    const raw = text(r.text);
    if (!raw) return "";
    let out = escapeHtml(raw).replace(/\n/g, "<br>");
    if (r.isInlineCode) out = `<code>${out}</code>`;
    if (r.isBold) out = `<strong>${out}</strong>`;
    if (r.isItalic) out = `<em>${out}</em>`;
    if (r.isUnderline) out = `<u>${out}</u>`;
    if (r.isStrikethrough) out = `<s>${out}</s>`;
    if (r.highlight || r.highlightHex) out = `<mark>${out}</mark>`;
    const href = inlineLinkHref(r.link);
    return href ? `<a href="${escapeHtml(href)}">${out}</a>` : out;
  }).join("");
}
