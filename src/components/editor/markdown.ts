import { formatForDisplay } from "../common/formulaDisplay";
import { makeParagraph, makeRun, makeSegment, safeURL, text } from "./model";
import type { JsonRecord, NoteReference } from "./types";

const HTML_BR_RE = /^<br\s*\/?>/i;
const ESCAPABLE_ASCII = new Set(["\\", "`", "*", "_", "~", "=", "$", "[", "]", "(", ")", "|"]);

function isAsciiAlnum(ch: string | undefined): boolean {
  if (!ch) return false;
  const code = ch.charCodeAt(0);
  return (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
}

function isWhitespace(ch: string | undefined): boolean {
  return ch !== undefined && /\s/.test(ch);
}

/**
 * Decodes case-insensitive `<br>`, `<br/>`, `<br />` tags into `\n` strictly outside
 * inline backtick code spans. All other HTML tags remain untouched literal text.
 */
export function decodeHtmlBreaksOutsideCode(value: string): string {
  if (!value.includes("<")) return value;
  let out = "";
  let i = 0;
  while (i < value.length) {
    if (value[i] === "`") {
      let ticks = 0;
      while (i + ticks < value.length && value[i + ticks] === "`") ticks += 1;
      const close = findClosingBackticks(value, i + ticks, ticks);
      if (close >= 0) {
        out += value.slice(i, close + ticks);
        i = close + ticks;
        continue;
      }
      out += value.slice(i, i + ticks);
      i += ticks;
      continue;
    }
    if (value[i] === "<") {
      const match = HTML_BR_RE.exec(value.slice(i));
      if (match) {
        out += "\n";
        i += match[0].length;
        continue;
      }
    }
    out += value[i];
    i += 1;
  }
  return out;
}

function findClosingBackticks(value: string, start: number, count: number, depth = 0): number {
  let i = start;
  while (i < value.length) {
    if (value[i] === "`") {
      let run = 0;
      while (i + run < value.length && value[i + run] === "`") run += 1;
      if (run === count) return i;
      if (run > count && depth < 2) {
        const innerClose = findClosingBackticks(value, i + run, run, depth + 1);
        if (innerClose >= 0) {
          i = innerClose + run;
          continue;
        }
      }
      i += run;
      continue;
    }
    i += 1;
  }
  return -1;
}

function isEscapedAt(value: string, index: number): boolean {
  let backslashes = 0;
  for (let i = index - 1; i >= 0 && value[i] === "\\"; i -= 1) backslashes += 1;
  return backslashes % 2 === 1;
}

function findClosingDelimiter(
  value: string,
  start: number,
  delim: string,
  requireBoundaryAfter = false,
): number {
  const len = delim.length;
  let i = start;
  while (i + len <= value.length) {
    if (value[i] === "`") {
      let ticks = 0;
      while (i + ticks < value.length && value[i + ticks] === "`") ticks += 1;
      const close = findClosingBackticks(value, i + ticks, ticks);
      if (close >= 0) {
        i = close + ticks;
        continue;
      }
      i += ticks;
      continue;
    }
    if (value.startsWith(delim, i) && !isEscapedAt(value, i)) {
      const prev = i > start ? value[i - 1] : undefined;
      const after = value[i + len];
      const sameCharBefore = len === 1 && prev === delim;
      const sameCharAfter = len === 1 && after === delim;
      if (
        i > start
        && !isWhitespace(prev)
        && !sameCharBefore
        && !sameCharAfter
        && (!requireBoundaryAfter || !isAsciiAlnum(after))
      ) {
        return i;
      }
    }
    i += 1;
  }
  return -1;
}

function findInlineMathEnd(value: string, start: number): number {
  let i = start;
  while (i < value.length) {
    if (value[i] === "$" && !isEscapedAt(value, i)) {
      if (value[i + 1] === "$") return -1;
      if (i > start && !isWhitespace(value[i - 1])) return i;
      return -1;
    }
    i += 1;
  }
  return -1;
}

function findParenMathEnd(value: string, start: number): number {
  let i = start;
  while (i + 1 < value.length) {
    if (value[i] === "\\" && value[i + 1] === ")" && !isEscapedAt(value, i)) {
      return i;
    }
    i += 1;
  }
  return -1;
}

function findBracketMathEnd(value: string, start: number): number {
  let i = start;
  while (i + 1 < value.length) {
    if (value[i] === "\\" && value[i + 1] === "]" && !isEscapedAt(value, i)) {
      return i;
    }
    i += 1;
  }
  return -1;
}

function findBalancedLink(value: string, start: number): { label: string; url: string; end: number } | null {
  if (value[start] !== "[") return null;
  let i = start + 1;
  let depth = 1;
  while (i < value.length && depth > 0) {
    if (value[i] === "\\" && i + 1 < value.length) { i += 2; continue; }
    if (value[i] === "`") {
      let ticks = 0;
      while (i + ticks < value.length && value[i + ticks] === "`") ticks += 1;
      const close = findClosingBackticks(value, i + ticks, ticks);
      i = close >= 0 ? close + ticks : i + ticks;
      continue;
    }
    if (value[i] === "[") depth += 1;
    else if (value[i] === "]") depth -= 1;
    i += 1;
  }
  if (depth !== 0 || value[i] !== "(") return null;
  const label = value.slice(start + 1, i - 1);
  if (!label) return null;
  let j = i + 1;
  let parenDepth = 1;
  while (j < value.length && parenDepth > 0) {
    const ch = value[j];
    if (isWhitespace(ch)) return null;
    if (ch === "\\" && j + 1 < value.length) { j += 2; continue; }
    if (ch === "(") parenDepth += 1;
    else if (ch === ")") parenDepth -= 1;
    j += 1;
  }
  if (parenDepth !== 0) return null;
  const url = value.slice(i + 1, j - 1);
  if (!url) return null;
  return { label, url, end: j };
}

function parseInlineLine(
  line: string,
  notes: readonly NoteReference[],
  attributes: JsonRecord,
  depth: number,
): JsonRecord[] {
  if (!line) return [];
  if (depth > 4) return [makeRun(line, attributes)];

  const runs: JsonRecord[] = [];
  let buffer = "";
  const flushBuffer = () => {
    if (buffer) {
      runs.push(makeRun(buffer, attributes));
      buffer = "";
    }
  };

  let i = 0;
  while (i < line.length) {
    const ch = line[i];

    // ChatGPT inline math \( ... \) or \[ ... \], or backslash-escaped punctuation
    if (ch === "\\" && i + 1 < line.length) {
      if (line[i + 1] === "(" && !isEscapedAt(line, i)) {
        const end = findParenMathEnd(line, i + 2);
        if (end > i + 2) {
          const expr = line.slice(i + 2, end).trim();
          if (expr) {
            flushBuffer();
            runs.push(makeRun("$" + expr + "$", { ...attributes, latexExpression: expr }));
            i = end + 2;
            continue;
          }
        }
      }
      if (line[i + 1] === "[" && !isEscapedAt(line, i)) {
        const end = findBracketMathEnd(line, i + 2);
        if (end > i + 2) {
          const expr = line.slice(i + 2, end).trim();
          if (expr) {
            flushBuffer();
            runs.push(makeRun("$" + expr + "$", { ...attributes, latexExpression: expr }));
            i = end + 2;
            continue;
          }
        }
      }
      if (ESCAPABLE_ASCII.has(line[i + 1])) {
        buffer += line[i + 1];
        i += 2;
        continue;
      }
    }

    // Inline code span `...` (atomic)
    if (ch === "`") {
      let ticks = 0;
      while (i + ticks < line.length && line[i + ticks] === "`") ticks += 1;
      const close = findClosingBackticks(line, i + ticks, ticks);
      if (close > i + ticks) {
        let code = line.slice(i + ticks, close);
        if (code.length >= 2 && code.startsWith(" ") && code.endsWith(" ") && code.trim().length > 0) {
          code = code.slice(1, -1);
        }
        flushBuffer();
        runs.push(makeRun(code, { ...attributes, isInlineCode: true }));
        i = close + ticks;
        continue;
      }
      buffer += line.slice(i, i + ticks);
      i += ticks;
      continue;
    }

    // Inline math $...$
    if (ch === "$" && line[i + 1] !== "$" && !isWhitespace(line[i + 1])) {
      const end = findInlineMathEnd(line, i + 1);
      if (end > i + 1) {
        const expr = line.slice(i + 1, end);
        flushBuffer();
        runs.push(makeRun("$" + expr + "$", { ...attributes, latexExpression: expr }));
        i = end + 1;
        continue;
      }
    }

    // Wiki link [[title]]
    if (ch === "[" && line[i + 1] === "[") {
      const close = line.indexOf("]]", i + 2);
      if (close > i + 2) {
        const target = line.slice(i + 2, close);
        const lower = target.trim().toLowerCase();
        const note = notes.find(
          item => item.title.trim().toLowerCase() === lower || formatForDisplay(item.title).trim().toLowerCase() === lower,
        );
        flushBuffer();
        if (note) {
          runs.push(makeRun(note.title, { ...attributes, link: { note: { noteId: note.id, title: note.title } } }));
        } else {
          runs.push(makeRun(line.slice(i, close + 2), attributes));
        }
        i = close + 2;
        continue;
      }
    }

    // Markdown link [label](url) — supports nested formatting inside label
    if (ch === "[") {
      const link = findBalancedLink(line, i);
      if (link) {
        const href = safeURL(link.url);
        flushBuffer();
        if (href) {
          runs.push(...parseInlineLine(link.label, notes, { ...attributes, link: { url: { _0: href } } }, depth + 1));
        } else {
          runs.push(makeRun(line.slice(i, link.end), attributes));
        }
        i = link.end;
        continue;
      }
    }

    // ***bold+italic***
    if (line.startsWith("***", i) && !isWhitespace(line[i + 3])) {
      const close = findClosingDelimiter(line, i + 3, "***");
      if (close > i + 3) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 3, close), notes, { ...attributes, isBold: true, isItalic: true }, depth + 1));
        i = close + 3;
        continue;
      }
    }

    // ___bold+italic___ (word-boundary safe)
    if (line.startsWith("___", i) && !isAsciiAlnum(line[i - 1]) && !isWhitespace(line[i + 3])) {
      const close = findClosingDelimiter(line, i + 3, "___", true);
      if (close > i + 3) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 3, close), notes, { ...attributes, isBold: true, isItalic: true }, depth + 1));
        i = close + 3;
        continue;
      }
    }

    // **bold**
    if (line.startsWith("**", i) && !isWhitespace(line[i + 2])) {
      const close = findClosingDelimiter(line, i + 2, "**");
      if (close > i + 2) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 2, close), notes, { ...attributes, isBold: true }, depth + 1));
        i = close + 2;
        continue;
      }
    }

    // __bold__ (word-boundary safe)
    if (line.startsWith("__", i) && !isAsciiAlnum(line[i - 1]) && !isWhitespace(line[i + 2])) {
      const close = findClosingDelimiter(line, i + 2, "__", true);
      if (close > i + 2) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 2, close), notes, { ...attributes, isBold: true }, depth + 1));
        i = close + 2;
        continue;
      }
    }

    // ~~strike~~
    if (line.startsWith("~~", i) && !isWhitespace(line[i + 2])) {
      const close = findClosingDelimiter(line, i + 2, "~~");
      if (close > i + 2) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 2, close), notes, { ...attributes, isStrikethrough: true }, depth + 1));
        i = close + 2;
        continue;
      }
    }

    // ==highlight==
    if (line.startsWith("==", i) && !isWhitespace(line[i + 2])) {
      const close = findClosingDelimiter(line, i + 2, "==");
      if (close > i + 2) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 2, close), notes, { ...attributes, highlight: "orange" }, depth + 1));
        i = close + 2;
        continue;
      }
    }

    // *italic* (space-safe: rejects 2 * 3 * 4)
    if (ch === "*" && line[i + 1] !== "*" && !isWhitespace(line[i + 1])) {
      const close = findClosingDelimiter(line, i + 1, "*");
      if (close > i + 1) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 1, close), notes, { ...attributes, isItalic: true }, depth + 1));
        i = close + 1;
        continue;
      }
    }

    // _italic_ (strict ASCII word-boundary safe: rejects CVE_2026_001 and foo_bar_baz)
    if (ch === "_" && line[i + 1] !== "_" && !isAsciiAlnum(line[i - 1]) && !isWhitespace(line[i + 1])) {
      const close = findClosingDelimiter(line, i + 1, "_", true);
      if (close > i + 1) {
        flushBuffer();
        runs.push(...parseInlineLine(line.slice(i + 1, close), notes, { ...attributes, isItalic: true }, depth + 1));
        i = close + 1;
        continue;
      }
    }

    buffer += ch;
    i += 1;
  }

  flushBuffer();
  return runs;
}

/** Collapses multi-line `\[ ... \]` blocks outside backtick code spans into single-line `\[ ... \]` so inline parsing renders them as KaTeX. */
function collapseMultilineBracketMathOutsideCode(value: string): string {
  if (!value.includes("\\[") || !value.includes("\n")) return value;
  let out = "";
  let i = 0;
  while (i < value.length) {
    if (value[i] === "`") {
      let ticks = 0;
      while (i + ticks < value.length && value[i + ticks] === "`") ticks += 1;
      const close = findClosingBackticks(value, i + ticks, ticks);
      if (close >= 0) {
        out += value.slice(i, close + ticks);
        i = close + ticks;
        continue;
      }
      out += value.slice(i, i + ticks);
      i += ticks;
      continue;
    }
    if (value[i] === "\\" && value[i + 1] === "[" && !isEscapedAt(value, i)) {
      const end = findBracketMathEnd(value, i + 2);
      if (end > i + 2) {
        const inner = value.slice(i + 2, end).replace(/\s*\n\s*/g, " ").trim();
        if (inner) {
          out += "\\[" + inner + "\\]";
          i = end + 2;
          continue;
        }
      }
    }
    out += value[i];
    i += 1;
  }
  return out;
}

export function parseInlineMarkdown(
  value: string,
  notes: readonly NoteReference[] = [],
  attributes: JsonRecord = {},
  depth = 0,
): JsonRecord[] {
  const decoded = collapseMultilineBracketMathOutsideCode(
    decodeHtmlBreaksOutsideCode(value.replace(/\r\n?/g, "\n")),
  );
  if (!decoded.includes("\n")) {
    const runs = parseInlineLine(decoded, notes, attributes, depth);
    return runs.length ? runs : [makeRun("", attributes)];
  }
  const lines = decoded.split("\n");
  const runs: JsonRecord[] = [];
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) runs.push(makeRun("\n", attributes));
    const lineRuns = parseInlineLine(lines[i], notes, attributes, depth);
    runs.push(...lineRuns);
  }
  return runs.length ? runs : [makeRun("", attributes)];
}

/** Parses a single GFM table cell (decoding `<br>` outside code + inline Markdown). */
export function parseCellMarkdown(rawCell: string, notes: readonly NoteReference[] = []): JsonRecord[] {
  return parseInlineMarkdown(rawCell, notes);
}

/** Splits a GFM table row respecting backtick code spans and `\|` escapes without eating other backslashes. */
export function splitTableCells(line: string): string[] {
  let value = line.trim();
  if (value.startsWith("|")) value = value.slice(1);
  if (value.endsWith("|") && !isEscapedAt(value, value.length - 1)) value = value.slice(0, -1);

  const cells: string[] = [];
  let current = "";
  let i = 0;
  let inCodeTicks = 0;
  while (i < value.length) {
    const ch = value[i];
    if (ch === "`") {
      let ticks = 0;
      while (i + ticks < value.length && value[i + ticks] === "`") ticks += 1;
      if (inCodeTicks === 0) {
        const midWordTypo = ticks === 1 && isAsciiAlnum(value[i - 1]) && isAsciiAlnum(value[i + 1]);
        if (!midWordTypo && findClosingBackticks(value, i + ticks, ticks) >= 0) inCodeTicks = ticks;
      } else if (inCodeTicks === ticks) {
        inCodeTicks = 0;
      }
      current += value.slice(i, i + ticks);
      i += ticks;
      continue;
    }
    if (ch === "\\" && value[i + 1] === "|") {
      current += "|";
      i += 2;
      continue;
    }
    if (ch === "|" && inCodeTicks === 0) {
      cells.push(current.trim());
      current = "";
      i += 1;
      continue;
    }
    current += ch;
    i += 1;
  }
  cells.push(current.trim());
  return cells;
}

export function isTableSeparatorLine(line: string): boolean {
  const trimmed = line.trim();
  if (!trimmed.includes("|") || !trimmed.includes("-")) return false;
  const cells = splitTableCells(trimmed);
  return cells.length > 0 && cells.every(cell => /^:?-{2,}:?$/.test(cell));
}

function plainTextFromRuns(runs: readonly JsonRecord[]): string {
  return runs.map(run => {
    const t = text(run.text);
    if (t) return t;
    const expr = text(run.latexExpression);
    return expr ? "$" + expr + "$" : "";
  }).join("");
}

/** Produces the same external Swift tags as the persisted document, with no HTML as storage. */
export function parseMarkdownDocument(value: string, notes: readonly NoteReference[] = []): unknown[] {
  const lines = value.replace(/\r\n?/g, "\n").replace(/\uFFFC/g, "").split("\n");
  const segments: unknown[] = [];
  let paragraphs: JsonRecord[] = [];
  const flush = () => {
    if (paragraphs.length) { segments.push(makeSegment("richText", { paragraphs })); paragraphs = []; }
  };
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index], trimmed = line.trim();
    const fence = trimmed.match(/^(`{3,}|~{3,})(.*)$/);
    if (fence) {
      const markerChar = fence[1][0];
      const markerLen = fence[1].length;
      const language = fence[2].trim() || null;
      let end = index + 1;
      const closeRe = new RegExp(`^\\s*${markerChar === "~" ? "~" : "`"}{${markerLen},}\\s*$`);
      while (end < lines.length && !closeRe.test(lines[end])) end += 1;
      for (let code = index + 1; code < end; code += 1) paragraphs.push(makeParagraph("monostyled", lines[code], { codeLanguage: language }));
      if (end === index + 1) paragraphs.push(makeParagraph("monostyled", "", { codeLanguage: language }));
      index = Math.min(end, lines.length - 1);
      continue;
    }
    const mathOpen = trimmed.startsWith("$$") ? ["$$", "$$"] as const
      : trimmed.startsWith("\\[") ? ["\\[", "\\]"] as const
      : null;
    if (mathOpen) {
      const [open, close] = mathOpen;
      let expression = trimmed.slice(open.length), end = index;
      if (expression.endsWith(close) && expression.length >= close.length) {
        expression = expression.slice(0, -close.length);
      } else {
        const parts = expression ? [expression] : [];
        end += 1;
        while (end < lines.length && !lines[end].trim().endsWith(close)) { parts.push(lines[end]); end += 1; }
        if (end < lines.length) {
          const closingLine = lines[end].trim();
          const prefix = closingLine.slice(0, closingLine.length - close.length);
          if (prefix) parts.push(prefix);
        }
        expression = parts.join("\n");
      }
      if (end < lines.length && expression.trim()) {
        flush();
        segments.push(makeSegment("latex", { expression: expression.trim() }));
        index = end;
        continue;
      }
    }
    const next = lines[index + 1];
    if (line.includes("|") && next !== undefined && isTableSeparatorLine(next)) {
      flush();
      const rawRows = [splitTableCells(line)];
      let end = index + 2;
      while (end < lines.length && lines[end].includes("|") && lines[end].trim()) {
        rawRows.push(splitTableCells(lines[end]));
        end += 1;
      }
      const width = Math.max(1, ...rawRows.map(row => row.length));
      for (const row of rawRows) while (row.length < width) row.push("");
      const richRows = rawRows.map(row => row.map(cell => parseCellMarkdown(cell, notes)));
      const rows = richRows.map(row => row.map(cellRuns => plainTextFromRuns(cellRuns)));
      segments.push(makeSegment("table", { data: { rows, richRows, hasHeaderRow: true } }));
      index = end - 1;
      continue;
    }
    if (/^(?:---+|\*{3,}|_{3,})$/.test(trimmed)) { flush(); segments.push(makeSegment("divider")); continue; }
    const indentation = Math.min(6, Math.floor((line.match(/^\s*/)?.[0].replace(/\t/g, "    ").length ?? 0) / 2));
    let style = "body", body = indentation > 0 ? trimmed : line, checked = false;
    const heading = trimmed.match(/^(#{1,6})\s+(.*)$/);
    const checklist = trimmed.match(/^(?:[-*+]\s+)?\[([ xX])?\]\s+(.*)$/);
    if (heading) { style = heading[1].length === 1 ? "title" : heading[1].length === 2 ? "heading" : "subheading"; body = heading[2]; }
    else if (checklist) { style = "checklist"; body = checklist[2]; checked = /x/i.test(checklist[1] ?? ""); }
    else if (trimmed === ">" || /^>\s+/.test(trimmed)) { style = "blockQuote"; body = trimmed.replace(/^>\s?/, ""); }
    else if (/^--\s+/.test(trimmed)) { style = "dashedList"; body = trimmed.replace(/^--\s+/, ""); }
    else if (/^[-*+]\s+/.test(trimmed)) { style = "bulletList"; body = trimmed.replace(/^[-*+]\s+/, ""); }
    else if (/^\d+[.)]\s+/.test(trimmed)) { style = "numberedList"; body = trimmed.replace(/^\d+[.)]\s+/, ""); }
    paragraphs.push(makeParagraph(style, "", {
      runs: parseInlineMarkdown(body, notes),
      indentLevel: ["title", "heading", "subheading"].includes(style) ? 0 : indentation,
      isChecked: checked,
    }));
  }
  flush();
  return segments;
}

export function looksLikeMarkdownOrLaTeX(plain: string, replacingEntireLine: boolean): boolean {
  const lines = plain.replace(/\r\n?/g, "\n").split("\n");
  const multi = lines.length >= 2;
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (!trimmed) continue;
    if (/^(?:`{3,}|~{3,})/.test(trimmed) || trimmed.startsWith("$$") || trimmed.startsWith("\\[")) return true;
    if ((multi || replacingEntireLine) && /^(?:---+|\*{3,}|_{3,})$/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^#{1,6}\s+\S/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^(?:[-*+]\s+)?\[([ xX])?\]\s+\S/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^>\s+\S/.test(trimmed)) return true;
    if (multi && /^(?:[-*+]|--|\d+[.)])\s+\S/.test(trimmed)) return true;
    if (i + 1 < lines.length && lines[i].includes("|") && isTableSeparatorLine(lines[i + 1])) return true;
  }
  return /\*\*\*[^*\n]+\*\*\*|\*\*[^*\n]+\*\*|(?<![A-Za-z0-9])__[^_\n]+__(?![A-Za-z0-9])|~~[^~\n]+~~|==[^=\n]+==|`[^`\n]+`|\[\[[^\]]+\]\]|\[[^\]]+\]\([^)]+\)|(?<![\\$])\$[^\s$\n](?:[^$\n]*[^\s$\n])?\$(?!\$)|\\\([^)\n]+\\\)|\\\[[\s\S]+?\\\]|<br\s*\/?>/i.test(plain);
}
