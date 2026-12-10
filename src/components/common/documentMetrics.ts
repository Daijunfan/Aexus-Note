/** Pure schema-v1 projections matching AexusCore LinkAndTagParser.
 * Unknown blocks and fields are left untouched; this module never serializes a
 * replacement document. Display-only formula substitutions do not affect counts.
 */
export interface DocumentCounts { wordCount: number; characterCount: number; }

type JsonRecord = Record<string, unknown>;
const record = (value: unknown): JsonRecord => value !== null && typeof value === 'object' && !Array.isArray(value)
  ? value as JsonRecord : {};
const list = (value: unknown): unknown[] => Array.isArray(value) ? value : [];
const string = (value: unknown): string => typeof value === 'string' ? value : '';
const nativeTrim = (value: string): string => value.replace(/^\p{White_Space}+|\p{White_Space}+$/gu, '');

function documentObject(value: unknown): JsonRecord {
  if (typeof value !== 'string') return record(value);
  try { return record(JSON.parse(value) as unknown); } catch { return {}; }
}

/** Match renderPlainText/analyze rather than concatenating every block payload. */
export function documentText(value: unknown): string {
  const blocks: string[] = [];
  for (const entry of list(documentObject(value).segments)) {
    const segment = record(entry);
    if ('richText' in segment) {
      const rich = record(segment.richText);
      for (const paragraph of list(rich.paragraphs ?? rich._1)) {
        blocks.push(list(record(paragraph).runs).map((run) => string(record(run).text)).join(''));
      }
    } else if ('table' in segment) {
      const table = record(segment.table);
      const text = nativeTrim(list(record(table.data ?? table._1).rows)
        .map((row) => list(row).map((cell) => string(cell)).join('\t')).join('\n'));
      if (text) blocks.push(text);
    } else if ('audio' in segment) {
      const transcript = string(record(segment.audio).transcript);
      if (transcript) blocks.push(transcript);
    } else if ('bookmark' in segment) {
      const bookmark = record(segment.bookmark);
      const text = [bookmark.title, bookmark.descriptionText, bookmark.url]
        .map((part) => nativeTrim(string(part))).filter(Boolean).join(' — ');
      if (text) blocks.push(text);
    } else if ('latex' in segment) {
      const expression = nativeTrim(string(record(segment.latex).expression));
      if (expression) blocks.push(expression);
    } else if ('drawioDiagram' in segment) {
      const caption = nativeTrim(string(record(segment.drawioDiagram).caption));
      if (caption) blocks.push(caption);
    }
  }
  return blocks.join('\n');
}

// The supported macOS 12+ WKWebView and Windows WebView2 provide Segmenter.
// Swift String.count counts extended grapheme clusters, including CRLF as one.
let characterSegmenter: Intl.Segmenter | undefined;
function characters(text: string): Intl.Segments {
  characterSegmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
  return characterSegmenter.segment(text);
}

export function graphemeCount(text: string): number {
  let count = 0;
  const iterator = characters(text)[Symbol.iterator]();
  while (!iterator.next().done) count += 1;
  return count;
}

/** Swift splits at whitespace Characters; it does not perform language segmentation. */
export function textCounts(text: string): DocumentCounts {
  let wordCount = 0, characterCount = 0, inWord = false;
  for (const { segment } of characters(text)) {
    characterCount += 1;
    if (/^\p{White_Space}/u.test(segment)) inWord = false;
    else if (!inWord) { wordCount += 1; inWord = true; }
  }
  return { wordCount, characterCount };
}

export function documentCounts(document: unknown): DocumentCounts {
  return textCounts(documentText(document));
}
