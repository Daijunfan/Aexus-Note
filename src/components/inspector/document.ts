import { documentCounts, textCounts } from '../common/documentMetrics';
import { array, number, object, string } from './models';
import type { DiffLine, DiffResult, Heading, JsonObject, NoteMetrics } from './models';
export { documentCounts, documentText, graphemeCount, textCounts } from '../common/documentMetrics';

interface Paragraph { id: string; style: string; text: string; checked: boolean; }

function documentObject(value: unknown): JsonObject {
  if (typeof value !== 'string') return object(value);
  try { return object(JSON.parse(value)); } catch { return {}; }
}

function segmentPayload(segment: unknown, name: string): JsonObject {
  return object(object(segment)[name]);
}

function paragraphsFor(value: unknown): Paragraph[] {
  return array(documentObject(value).segments).flatMap((segment) => {
    const rich = segmentPayload(segment, 'richText');
    return array(rich.paragraphs ?? rich._1).map((entry) => {
      const paragraph = object(entry);
      return {
        id: string(paragraph.id), style: string(paragraph.style, 'body'),
        text: array(paragraph.runs).map((run) => string(object(run).text)).join(''),
        checked: paragraph.isChecked === true,
      };
    });
  });
}

/** The native inspector renders the root items returned by extractHierarchy. */
export function outlineFor(value: unknown): Heading[] {
  const roots: Heading[] = [];
  const stack: Heading[] = [];
  const levels: Record<string, number> = { title: 0, heading: 1, subheading: 2 };
  for (const paragraph of paragraphsFor(value)) {
    const level = levels[paragraph.style];
    if (level === undefined || !paragraph.id || !paragraph.text.trim()) continue;
    const heading: Heading = { id: paragraph.id, text: paragraph.text.trim(), level, children: [] };
    while (stack.length && stack[stack.length - 1].level >= level) stack.pop();
    if (stack.length) stack[stack.length - 1].children.push(heading); else roots.push(heading);
    stack.push(heading);
  }
  return roots;
}

export function metricsFor(noteValue: unknown, document: unknown, useLiveDocument: boolean): NoteMetrics {
  const note = object(noteValue);
  const plainText = string(note.plainText);
  const derived = !useLiveDocument && plainText ? textCounts(plainText) : documentCounts(document);
  const wordCount = useLiveDocument ? derived.wordCount : number(note.wordCount) || derived.wordCount;
  const characterCount = useLiveDocument ? derived.characterCount : number(note.characterCount) || derived.characterCount;
  const checklist = paragraphsFor(document).filter((item) => item.style === 'checklist' && (item.text.trim() || item.checked));
  return {
    wordCount, characterCount, readingMinutes: Math.max(0, Math.floor(wordCount / 200)),
    checklistTotal: checklist.length, checklistCompleted: checklist.filter((item) => item.checked).length,
  };
}

/** Match VersionDiffEngine's bounded LCS and removal-first tie breaking. */
export function textDiff(snapshotText: string, currentText: string): DiffResult {
  const split = (text: string): string[] => text ? text.replaceAll('\r\n', '\n').split('\n').slice(0, 240) : [];
  const oldLines = split(snapshotText);
  const newLines = split(currentText);
  const rows = oldLines.length;
  const columns = newLines.length;
  const table = Array.from({ length: rows + 1 }, () => new Uint16Array(columns + 1));
  for (let i = rows - 1; i >= 0; i -= 1) {
    for (let j = columns - 1; j >= 0; j -= 1) {
      table[i][j] = oldLines[i] === newLines[j] ? table[i + 1][j + 1] + 1 : Math.max(table[i + 1][j], table[i][j + 1]);
    }
  }
  const lines: DiffLine[] = [];
  let i = 0;
  let j = 0;
  let addedCount = 0;
  let removedCount = 0;
  const push = (kind: DiffLine['kind'], text: string) => {
    lines.push({ id: lines.length, kind, text });
    if (kind === 'added') addedCount += 1;
    if (kind === 'removed') removedCount += 1;
  };
  while (i < rows && j < columns) {
    if (oldLines[i] === newLines[j]) { push('unchanged', oldLines[i]); i += 1; j += 1; }
    else if (table[i + 1][j] >= table[i][j + 1]) { push('removed', oldLines[i]); i += 1; }
    else { push('added', newLines[j]); j += 1; }
  }
  while (i < rows) { push('removed', oldLines[i]); i += 1; }
  while (j < columns) { push('added', newLines[j]); j += 1; }
  return { lines, addedCount, removedCount };
}

export function diffFromResponse(value: unknown, snapshotText: string, currentText: string): DiffResult {
  const result = object(value);
  // The native inspector uses its 240-line bounded, removal-first LCS even when
  // the repository also returns a full diff with a different tie-breaking rule.
  if (typeof result.beforeText === 'string' || typeof result.snapshotText === 'string') {
    return textDiff(string(result.beforeText ?? result.snapshotText, snapshotText), currentText);
  }
  if (Array.isArray(result.lines)) {
    const lines = result.lines.map((entry, index): DiffLine => {
      const line = object(entry);
      const kind = line.kind === 'added' || line.kind === 'insert' ? 'added'
        : line.kind === 'removed' || line.kind === 'delete' ? 'removed' : 'unchanged';
      return { id: number(line.id, index), kind, text: string(line.text) };
    });
    return { lines, addedCount: lines.filter((line) => line.kind === 'added').length, removedCount: lines.filter((line) => line.kind === 'removed').length };
  }
  return textDiff(string(result.beforeText ?? result.snapshotText, snapshotText), string(result.afterText ?? result.currentText, currentText));
}
