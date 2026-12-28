import { parseCellMarkdown } from "./markdown";
import { array, inlineLinkHref, isRecord, makeRun, newId, record, text } from "./model";
import type { JsonRecord, NoteReference } from "./types";

export type TableCellRuns = JsonRecord[];

export interface NormalizedTable {
  rows: string[][];
  richRows: TableCellRuns[][];
  hasRichRows: boolean;
  columns: number;
}

export function normalizeCellRuns(runs: readonly unknown[]): TableCellRuns {
  const result: TableCellRuns = [];
  for (const item of runs) {
    if (!isRecord(item)) continue;
    const runText = text(item.text);
    const expr = text(item.latexExpression);
    if (!runText && !expr) continue;
    result.push({
      ...makeRun(runText || (expr ? "$" + expr + "$" : "")),
      ...item,
      id: text(item.id) || newId(),
      text: runText || (expr ? "$" + expr + "$" : ""),
    });
  }
  return result.length ? result : [makeRun("")];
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
