import { isPrivateNote, record, stringValue } from './types';
import type { PadNoteSummary } from './types';

export interface PadNoteProjection {
  title: string;
  specSubtitle: string;
  latexFormula: string | null;
}

function documentSegments(document: unknown): Record<string, unknown>[] {
  const segments = record(document).segments;
  return Array.isArray(segments) ? segments.map(record) : [];
}

function segmentParagraphs(segment: Record<string, unknown>): Record<string, unknown>[] {
  const paragraphs = record(segment.richText).paragraphs;
  return Array.isArray(paragraphs) ? paragraphs.map(record) : [];
}

function documentParagraphs(document: unknown): Record<string, unknown>[] {
  return documentSegments(document).flatMap(segmentParagraphs);
}

function paragraphRuns(paragraph: Record<string, unknown>): Record<string, unknown>[] {
  return Array.isArray(paragraph.runs) ? paragraph.runs.map(record) : [];
}

function paragraphText(paragraph: Record<string, unknown>): string {
  return paragraphRuns(paragraph).map((run) => stringValue(run.text)).join('');
}

/** Swift String.prefix counts extended graphemes, preserving emoji and combining marks. */
function prefix(text: string, count: number): string {
  const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
  let result = '';
  let length = 0;
  for (const item of segmenter.segment(text)) {
    if (length >= count) break;
    result += item.segment;
    length += 1;
  }
  return result;
}

export function countPadChecklist(document: unknown): { done: number; total: number } {
  let done = 0;
  let total = 0;
  for (const paragraph of documentParagraphs(document)) {
    if (paragraph.style !== 'checklist') continue;
    total += 1;
    if (paragraph.isChecked === true) done += 1;
  }
  return { done, total };
}

/** DrawioStudioStore.projectNoteSpecToCanvasCell; caller handles user-facing access errors. */
export function projectPadNote(note: PadNoteSummary): PadNoteProjection {
  if (isPrivateNote(note) || note.document === null) return { title: 'Locked Note', specSubtitle: '', latexFormula: null };
  let latexFormula: string | null = null;
  for (const segment of documentSegments(note.document)) {
    const expression = stringValue(record(segment.latex).expression);
    if (expression.trim()) { latexFormula = expression; break; }
    for (const paragraph of segmentParagraphs(segment)) {
      for (const run of paragraphRuns(paragraph)) {
        const inlineExpression = stringValue(run.latexExpression);
        if (inlineExpression.trim()) { latexFormula = inlineExpression; break; }
      }
      if (latexFormula !== null) break;
    }
    if (latexFormula !== null) break;
  }
  const checklist = countPadChecklist(note.document);
  const parts: string[] = [];
  if (checklist.total > 0) parts.push(`Tasks ${checklist.done}/${checklist.total}`);
  let snippet = (note.snippet ?? '').trim();
  if (!snippet) {
    const titleLower = note.title.trim().toLocaleLowerCase();
    let skippedTitle = false;
    for (const paragraph of documentParagraphs(note.document)) {
      const line = paragraphText(paragraph).trim();
      if (!line) continue;
      if (!skippedTitle && (paragraph.style === 'title' || line.toLocaleLowerCase() === titleLower)) {
        skippedTitle = true;
        continue;
      }
      snippet = line;
      break;
    }
  }
  if (snippet) parts.push(prefix(snippet, 64));
  return { title: note.title || 'Untitled Note', specSubtitle: parts.join(' · '), latexFormula };
}

/** Native outline expansion skips one title and creates at most ten children. */
export function padOutlineTitles(note: PadNoteSummary): string[] {
  if (isPrivateNote(note) || note.document === null) return [];
  const eligible = new Set(['heading', 'subheading', 'checklist', 'bulletList', 'numberedList']);
  const title = note.title.trim().toLocaleLowerCase();
  const items: string[] = [];
  let skippedTitle = false;
  for (const paragraph of documentParagraphs(note.document)) {
    const text = paragraphText(paragraph).trim();
    if (!text) continue;
    if (!skippedTitle && (paragraph.style === 'title' || text.toLocaleLowerCase() === title)) {
      skippedTitle = true;
      continue;
    }
    if (typeof paragraph.style === 'string' && eligible.has(paragraph.style)) items.push(prefix(text, 54));
    if (items.length === 10) break;
  }
  return items;
}
