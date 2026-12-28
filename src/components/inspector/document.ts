import { documentMetrics, readingMinutes } from '../common/documentMetrics';
import { formatForDisplay } from '../common/formulaDisplay';
import { array, number, object, string } from './models';
import type { DiffLine, DiffResult, Heading, NoteMetrics } from './models';

/** Keep nested headings in document order so each level is navigable. */
export function inspectDocument(document: unknown) {
  const { text: currentText, wordCount, characterCount } = documentMetrics(document);
  const metrics: NoteMetrics = { wordCount, characterCount, readingMinutes: readingMinutes(wordCount),
    checklistTotal: 0, checklistCompleted: 0 };
  const headings: Heading[] = [];
  const levels: Record<string, number> = { title: 0, heading: 1, subheading: 2 };
  for (const segment of array(object(document).segments)) {
    const rich = object(object(segment).richText);
    for (const entry of array(rich.paragraphs ?? rich._1)) {
      const paragraph = object(entry), style = string(paragraph.style);
      const level = levels[style];
      if (style !== 'checklist' && level === undefined) continue;
      const text = array(paragraph.runs).map(run => string(object(run).text)).join('').trim();
      if (style === 'checklist') {
        if (text || paragraph.isChecked) metrics.checklistTotal++;
        if (paragraph.isChecked) metrics.checklistCompleted++;
      } else if (text && paragraph.id) {
        headings.push({ id: string(paragraph.id), text: formatForDisplay(text), level });
      }
    }
  }
  return { currentText, metrics, headings };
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
