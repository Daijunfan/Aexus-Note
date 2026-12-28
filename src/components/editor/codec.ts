import type { JSONContent } from "@tiptap/core";
import { formatForDisplay } from "../common/formulaDisplay";
import { array, isRecord, jsonKey, makeParagraph, makeRun, newId, number, record, text } from "./model";
import type { JsonRecord } from "./types";

const STYLE_FIELDS = ["highlight", "highlightHex", "textColorHex", "fontSizeDelta", "tagName", "mathResult"] as const;
const BOOLEAN_MARKS = [
  ["isBold", "bold"], ["isItalic", "italic"], ["isUnderline", "underline"],
  ["isStrikethrough", "strike"], ["isInlineCode", "code"],
] as const;

function runMarks(run: JsonRecord): NonNullable<JSONContent["marks"]> {
  const marks: NonNullable<JSONContent["marks"]> = [{ type: "aexusRun", attrs: { raw: run, subpageKind: run.subpageKind } }];
  for (const [field, type] of BOOLEAN_MARKS) if (run[field] === true) marks.push({ type });
  const style: JsonRecord = {};
  for (const field of STYLE_FIELDS) if (run[field] !== undefined) style[field] = run[field];
  if (Object.keys(style).length > 0) marks.push({ type: "aexusStyle", attrs: style });
  if (isRecord(run.link)) marks.push({ type: "aexusLink", attrs: { target: run.link, subpageKind: run.subpageKind } });
  return marks;
}

const KNOWN_RUN_KEYS = new Set([
  "id", "text", "isBold", "isItalic", "isUnderline", "isStrikethrough", "isInlineCode",
  "fontSizeDelta", "highlight", "highlightHex", "textColorHex", "tagName", "mathResult",
  "link", "subpageKind", "latexExpression",
]);

function isPlainEmptyRun(value: JsonRecord): boolean {
  if (value.text !== "") return false;
  for (const key of Object.keys(value)) if (!KNOWN_RUN_KEYS.has(key)) return false;
  for (const [field] of BOOLEAN_MARKS) if (value[field] === true) return false;
  if (number(value.fontSizeDelta) !== 0) return false;
  for (const field of ["highlight", "highlightHex", "textColorHex", "tagName", "mathResult", "latexExpression"] as const) {
    if (value[field] !== undefined && value[field] !== null && value[field] !== "") return false;
  }
  return value.link === undefined || value.link === null;
}

export function displayRunText(run: JsonRecord): string {
  const rawText = text(run.text);
  return isRecord(run.link) && run.subpageKind ? formatForDisplay(rawText) || rawText : rawText;
}

function runContent(value: unknown): JSONContent[] {
  if (!isRecord(value)) return [{ type: "aexusOpaqueInline", attrs: { raw: value } }];
  if (isRecord(value.visualLink)) return [{ type: "aexusVisualLink", attrs: { raw: value } }];
  if (isPlainEmptyRun(value)) return [];
  const marks = runMarks(value);
  if (typeof value.latexExpression === "string" && value.latexExpression.length > 0) {
    return [{ type: "aexusMath", attrs: { raw: value, expression: value.latexExpression }, marks }];
  }
  if (typeof value.text !== "string" || value.text.length === 0) {
    return [{ type: "aexusOpaqueInline", attrs: { raw: value, empty: value.text === "" }, marks }];
  }
  const rendered = displayRunText(value);
  if (!rendered.includes("\n")) return [{ type: "text", text: rendered, marks }];
  const parts = rendered.split("\n");
  const out: JSONContent[] = [];
  for (let i = 0; i < parts.length; i += 1) {
    if (i > 0) out.push({ type: "hardBreak" });
    if (parts[i]) out.push({ type: "text", text: parts[i], marks });
  }
  return out;
}

/** The original record travels through the editor; unknown fields never get reconstructed away. */
export function paragraphsToTipTap(value: unknown): JSONContent {
  const paragraphs = Array.isArray(value) && value.length > 0 ? value : [makeParagraph()];
  return {
    type: "doc",
    content: paragraphs.map(original => {
      const paragraph = record(original);
      return {
        type: "aexusParagraph",
        attrs: {
          raw: original, id: text(paragraph.id) || newId(), style: text(paragraph.style, "body"),
          indentLevel: number(paragraph.indentLevel), isChecked: paragraph.isChecked === true,
          isCollapsed: paragraph.isCollapsed === true, alignment: text(paragraph.alignment, "leading"),
          codeLanguage: paragraph.codeLanguage ?? null, taskMeta: paragraph.taskMeta ?? null,
        },
        content: array(paragraph.runs).flatMap(runContent),
      };
    }),
  };
}

/** Encodes a single-cell `TextRun[]` into a single-paragraph TipTap document sharing Aexus marks + `hardBreak`. */
export function runsToTipTapDoc(runs: readonly unknown[]): JSONContent {
  return {
    type: "doc",
    content: [{
      type: "paragraph",
      content: runs.flatMap(runContent),
    }],
  };
}

/** Decodes a single-cell TipTap document back into canonical `TextRun[]`, joining multiple paragraphs via `\n`. */
export function tipTapDocToRuns(document: JSONContent): JsonRecord[] {
  const seenRunIds = new Set<string>();
  const runs: JsonRecord[] = [];
  const blocks = document.content ?? [];
  blocks.forEach((block, blockIdx) => {
    if (blockIdx > 0) runs.push(makeRun("\n"));
    for (const child of block.content ?? []) {
      const run = encodedRun(child);
      if (!isRecord(run)) continue;
      const previous = runs[runs.length - 1];
      if (
        previous
        && child.type !== "aexusMath"
        && child.type !== "hardBreak"
        && !run.visualLink
        && !previous.visualLink
        && !run.latexExpression
        && !previous.latexExpression
        && run.id === previous.id
        && previous.text !== "\n"
        && run.text !== "\n"
        && comparableRun(run) === comparableRun(previous)
      ) {
        previous.text = text(previous.text) + text(run.text);
      } else {
        runs.push({ ...run });
      }
    }
  });
  if (runs.length === 0) return [makeRun("")];
  for (const run of runs) {
    const id = text(run.id);
    if (!id || seenRunIds.has(id)) run.id = newId();
    seenRunIds.add(text(run.id));
  }
  return runs;
}

function encodedRun(node: JSONContent): unknown {
  if (node.type === "aexusOpaqueInline" || node.type === "aexusVisualLink") return node.attrs?.raw;
  const marks = node.marks ?? [];
  const rawMark = marks.find(mark => mark.type === "aexusRun");
  const raw = record(node.type === "aexusMath" ? node.attrs?.raw : rawMark?.attrs?.raw);
  const result: JsonRecord = { ...raw, id: text(raw.id) || newId() };
  result.text = node.type === "aexusMath" ? text(raw.text) : node.type === "hardBreak" ? "\n" : (node.text ?? "");
  for (const [field, mark] of BOOLEAN_MARKS) result[field] = marks.some(item => item.type === mark);
  const style = record(marks.find(mark => mark.type === "aexusStyle")?.attrs);
  for (const field of STYLE_FIELDS) {
    if (style[field] !== undefined && style[field] !== null) result[field] = style[field];
    else if (field === "fontSizeDelta") result[field] = 0;
    else delete result[field];
  }
  const link = marks.find(mark => mark.type === "aexusLink")?.attrs;
  if (isRecord(link?.target)) result.link = link.target;
  else delete result.link;
  if (link?.subpageKind) result.subpageKind = link.subpageKind;
  else delete result.subpageKind;
  // Keep an untouched legacy label lossless when saving edits elsewhere.
  if (node.type === "text" && result.subpageKind && node.text === displayRunText(raw)) result.text = raw.text;
  if (node.type === "aexusMath") {
    const expression = text(node.attrs?.expression);
    result.latexExpression = expression;
    if (text(raw.latexExpression) !== expression || !text(raw.text)) result.text = "$" + expression + "$";
  } else {
    delete result.latexExpression;
  }
  return result;
}

function comparableRun(value: JsonRecord): string {
  const copy = { ...value };
  delete copy.text;
  delete copy.id;
  return jsonKey(copy);
}

export function tipTapToParagraphs(document: JSONContent): unknown[] {
  const seenRunIds = new Set<string>();
  return (document.content ?? []).map(node => {
    const attrs = record(node.attrs);
    const raw = record(attrs.raw);
    const runs: unknown[] = [];
    for (const child of node.content ?? []) {
      const run = encodedRun(child);
      const previous = runs[runs.length - 1];
      if (isRecord(run) && isRecord(previous) && child.type !== "aexusMath"
        && !run.visualLink && !previous.visualLink && !run.latexExpression && !previous.latexExpression && run.id === previous.id
        && comparableRun(run) === comparableRun(previous)) {
        previous.text = text(previous.text) + text(run.text);
      } else {
        runs.push(isRecord(run) ? { ...run } : run);
      }
    }
    if (runs.length === 0) {
      const existingEmpty = array(raw.runs).filter(run => isRecord(run) && run.text === "");
      runs.push(...(existingEmpty.length ? existingEmpty : [makeRun()]));
    }
    for (const run of runs) {
      if (!isRecord(run)) continue;
      const id = text(run.id);
      if (!id || seenRunIds.has(id)) run.id = newId();
      seenRunIds.add(text(run.id));
    }
    const result: JsonRecord = {
      ...raw, id: text(attrs.id) || text(raw.id) || newId(), style: text(attrs.style, "body"), runs,
      isChecked: attrs.isChecked === true, indentLevel: number(attrs.indentLevel),
      isCollapsed: attrs.isCollapsed === true, alignment: text(attrs.alignment, "leading"),
    };
    if (attrs.codeLanguage !== null && attrs.codeLanguage !== undefined) result.codeLanguage = attrs.codeLanguage;
    else delete result.codeLanguage;
    if (attrs.taskMeta !== null && attrs.taskMeta !== undefined) result.taskMeta = attrs.taskMeta;
    else delete result.taskMeta;
    return result;
  });
}
