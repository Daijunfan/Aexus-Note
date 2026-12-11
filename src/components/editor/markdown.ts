import { makeParagraph, makeRun, makeSegment, safeURL } from "./model";
import type { JsonRecord, NoteReference } from "./types";

export function parseInlineMarkdown(value: string, notes: readonly NoteReference[] = [], attributes: JsonRecord = {}, depth = 0): JsonRecord[] {
  if (depth > 4) return [makeRun(value, attributes)];
  const pattern = /(?<!\\)(\*\*([^*\n]+)\*\*|__([^_\n]+)__|~~([^~\n]+)~~|==([^=\n]+)==|\u0060([^\u0060\n]+)\u0060|\*([^*\n]+)\*|\[([^\]\n]+)\]\(([^)\s]+)\)|\[\[([^\]\n]+)\]\]|\$([^$\n]+)\$)/g;
  const runs: JsonRecord[] = [];
  let position = 0;
  for (let match = pattern.exec(value); match; match = pattern.exec(value)) {
    if (match.index > position) runs.push(makeRun(value.slice(position, match.index), attributes));
    if (match[2] !== undefined || match[3] !== undefined) runs.push(...parseInlineMarkdown(match[2] ?? match[3], notes, { ...attributes, isBold: true }, depth + 1));
    else if (match[4] !== undefined) runs.push(...parseInlineMarkdown(match[4], notes, { ...attributes, isStrikethrough: true }, depth + 1));
    else if (match[5] !== undefined) runs.push(...parseInlineMarkdown(match[5], notes, { ...attributes, highlight: "orange" }, depth + 1));
    else if (match[6] !== undefined) runs.push(makeRun(match[6], { ...attributes, isInlineCode: true }));
    else if (match[7] !== undefined) runs.push(...parseInlineMarkdown(match[7], notes, { ...attributes, isItalic: true }, depth + 1));
    else if (match[8] !== undefined) {
      const href = safeURL(match[9]);
      runs.push(makeRun(href ? match[8] : match[0], href ? { ...attributes, link: { url: { _0: href } } } : attributes));
    } else if (match[10] !== undefined) {
      const note = notes.find(item => item.title.toLowerCase() === match[10].toLowerCase());
      runs.push(makeRun(note ? note.title : match[0], note ? { ...attributes, link: { note: { noteId: note.id, title: note.title } } } : attributes));
    } else if (match[11] !== undefined) runs.push(makeRun(match[0], { ...attributes, latexExpression: match[11] }));
    position = match.index + match[0].length;
  }
  if (position < value.length) runs.push(makeRun(value.slice(position), attributes));
  return runs.length ? runs : [makeRun("", attributes)];
}

function tableCells(line: string): string[] {
  let value = line.trim();
  if (value.startsWith("|")) value = value.slice(1);
  if (value.endsWith("|") && !value.endsWith("\\|")) value = value.slice(0, -1);
  return value.split(/(?<!\\)\|/).map(cell => cell.trim().replace(/\\\|/g, "|"));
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
    const fence = trimmed.match(/^\u0060{3}(.*)$/);
    if (fence) {
      const language = fence[1].trim() || null;
      let end = index + 1;
      while (end < lines.length && !/^\s*\u0060{3}\s*$/.test(lines[end])) end += 1;
      for (let code = index + 1; code < end; code += 1) paragraphs.push(makeParagraph("monostyled", lines[code], { codeLanguage: language }));
      if (end === index + 1) paragraphs.push(makeParagraph("monostyled", "", { codeLanguage: language }));
      index = Math.min(end, lines.length - 1);
      continue;
    }
    if (trimmed.startsWith("$$")) {
      let expression = trimmed.slice(2), end = index;
      if (expression.endsWith("$$")) expression = expression.slice(0, -2);
      else {
        const parts = expression ? [expression] : [];
        end += 1;
        while (end < lines.length && !lines[end].trim().endsWith("$$")) { parts.push(lines[end]); end += 1; }
        if (end < lines.length) parts.push(lines[end].trim().slice(0, -2));
        expression = parts.join("\n");
      }
      if (end < lines.length) { flush(); segments.push(makeSegment("latex", { expression: expression.trim() })); index = end; continue; }
    }
    const next = lines[index + 1];
    if (line.includes("|") && next !== undefined && tableCells(next).every(cell => /^:?-{3,}:?$/.test(cell))) {
      flush();
      const rows = [tableCells(line)];
      let end = index + 2;
      while (end < lines.length && lines[end].includes("|") && lines[end].trim()) { rows.push(tableCells(lines[end])); end += 1; }
      const width = Math.max(...rows.map(row => row.length));
      for (const row of rows) while (row.length < width) row.push("");
      segments.push(makeSegment("table", { data: { rows, hasHeaderRow: true } }));
      index = end - 1;
      continue;
    }
    if (/^(?:---|\*\*\*|___)$/.test(trimmed)) { flush(); segments.push(makeSegment("divider")); continue; }
    const indentation = Math.min(6, Math.floor((line.match(/^\s*/)?.[0].replace(/\t/g, "    ").length ?? 0) / 2));
    let style = "body", body = line, checked = false;
    const heading = trimmed.match(/^(#{1,6})\s+(.*)$/);
    const checklist = trimmed.match(/^(?:-\s+)?\[([ xX])?\]\s+(.*)$/);
    if (heading) { style = heading[1].length === 1 ? "title" : heading[1].length === 2 ? "heading" : "subheading"; body = heading[2]; }
    else if (checklist) { style = "checklist"; body = checklist[2]; checked = /x/i.test(checklist[1] ?? ""); }
    else if (/^>\s+/.test(trimmed)) { style = "blockQuote"; body = trimmed.replace(/^>\s+/, ""); }
    else if (/^--\s+/.test(trimmed)) { style = "dashedList"; body = trimmed.replace(/^--\s+/, ""); }
    else if (/^[-*+]\s+/.test(trimmed)) { style = "bulletList"; body = trimmed.replace(/^[-*+]\s+/, ""); }
    else if (/^\d+\.\s+/.test(trimmed)) { style = "numberedList"; body = trimmed.replace(/^\d+\.\s+/, ""); }
    paragraphs.push(makeParagraph(style, "", { runs: parseInlineMarkdown(body, notes), indentLevel: indentation, isChecked: checked }));
  }
  flush();
  return segments;
}

export function looksLikeMarkdownOrLaTeX(plain: string, replacingEntireLine: boolean): boolean {
  const lines = plain.split("\n");
  const multi = lines.length >= 2;
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (!trimmed) continue;
    if (trimmed.startsWith("```") || trimmed.startsWith("$$") || /^\\\[.+\\\]$/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^(?:---|\*\*\*|___)$/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^#{1,6}\s+\S/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^(?:-\s+)?\[([ xX])?\]\s+\S/.test(trimmed)) return true;
    if ((multi || replacingEntireLine) && /^>\s+\S/.test(trimmed)) return true;
    if (multi && /^(?:[-*+]|--|\d+\.)\s+\S/.test(trimmed)) return true;
    if (i + 1 < lines.length && lines[i].includes("|") && tableCells(lines[i + 1]).every(cell => /^:?-{3,}:?$/.test(cell))) return true;
  }
  return /\*\*[^*\n]+\*\*|__[^_\n]+__|~~[^~\n]+~~|==[^=\n]+==|`[^`\n]+`|\[\[[^\]]+\]\]|\[[^\]]+\]\([^)]+\)|(?<![\\$])\$[^\s$\n](?:[^$\n]*[^\s$\n])?\$(?!\$)|\\\([^)\n]+\\\)/.test(plain);
}
