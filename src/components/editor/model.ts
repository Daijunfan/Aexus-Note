import type { JsonRecord, SegmentKind } from "./types";
import { canonicalEditorTextColor, EDITOR_HIGHLIGHTS, EDITOR_TEXT_COLORS } from "../../styles/colors";
import { editorText } from "./localization";

export const SEGMENT_KINDS: readonly SegmentKind[] = [
  "richText", "noteBlocks", "table", "attachment", "sketch", "audio", "bookmark", "divider", "database", "drawioDiagram", "latex",
];
export const HIGHLIGHTS: Readonly<Record<string, string>> = EDITOR_HIGHLIGHTS;
export const HIGHLIGHT_RGB: Readonly<Record<string, readonly [number, number, number]>> = {
  purple: [.686, .322, .871], pink: [1, .176, .333], orange: [1, .584, 0], mint: [0, .780, .745], blue: [0, .478, 1],
};
export const TEXT_COLORS: ReadonlyArray<readonly [string, string, string, string, string]> = EDITOR_TEXT_COLORS
  .filter((preset): preset is typeof preset & { lightHex: string; darkHex: string } => preset.lightHex !== null && preset.darkHex !== null)
  .map(preset => [preset.id, preset.nameZh, preset.lightHex, preset.darkHex, preset.name] as const);

export function record(value: unknown): JsonRecord {
  return value !== null && typeof value === "object" && !Array.isArray(value) ? value as JsonRecord : {};
}
export function isRecord(value: unknown): value is JsonRecord {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
export function text(value: unknown, fallback = ""): string { return typeof value === "string" ? value : fallback; }
export function number(value: unknown, fallback = 0): number {
  return typeof value === "number" && Number.isFinite(value) ? value : fallback;
}
export function array(value: unknown): unknown[] { return Array.isArray(value) ? value : []; }
export function newId(): string { return crypto.randomUUID().toUpperCase(); }
function canonicalJson(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(canonicalJson);
  if (value !== null && typeof value === "object") {
    const src = value as Record<string, unknown>;
    const out: Record<string, unknown> = {};
    for (const key of Object.keys(src).sort()) {
      const entry = src[key];
      if (entry !== undefined) out[key] = canonicalJson(entry);
    }
    return out;
  }
  return value;
}
export function jsonKey(value: unknown): string {
  try { return JSON.stringify(canonicalJson(value)) ?? ""; } catch { return ""; }
}
export interface DecodedDocument { root: JsonRecord; segments: unknown[]; valid: boolean; error?: string }
export function readDocument(value: unknown): DecodedDocument {
  if (value === null || value === undefined) return { root: { schemaVersion: 1 }, segments: [], valid: true };
  let candidate: unknown = value;
  if (typeof candidate === "string") {
    try { candidate = JSON.parse(candidate) as unknown; }
    catch { return { root: {}, segments: [], valid: false, get error() { return editorText("笔记正文不是有效的 JSON，原始内容已保留。", "The note document is not valid JSON. Its original content is preserved."); } }; }
  }
  if (!isRecord(candidate) || !Array.isArray(candidate.segments)) {
    return { root: record(candidate), segments: [], valid: false, get error() { return editorText("无法识别笔记正文结构，原始内容已保留。", "The note document format is not recognized. Its original content is preserved."); } };
  }
  return { root: candidate, segments: candidate.segments, valid: true };
}
export interface DecodedSegment { kind: string; data: JsonRecord; wrapper: JsonRecord; id: string }
export function readSegment(value: unknown, fallbackId = ""): DecodedSegment {
  const wrapper = record(value);
  if (typeof wrapper.type === "string" && ["visualLink", "toggle", "columns", "toc", "callout", "bookmark", "database"].includes(wrapper.type)) {
    return { kind: wrapper.type, data: wrapper, wrapper, id: text(wrapper.id, fallbackId) };
  }
  const kind = SEGMENT_KINDS.find(key => isRecord(wrapper[key]))
    ?? Object.keys(wrapper).find(key => isRecord(wrapper[key])) ?? "unknown";
  const data = record(wrapper[kind]);
  return { kind, data, wrapper, id: text(data.id, fallbackId) };
}
export function changeSegment(value: unknown, patch: JsonRecord): unknown {
  const segment = readSegment(value);
  if (segment.data === segment.wrapper) return { ...segment.data, ...patch };
  return { ...segment.wrapper, [segment.kind]: { ...segment.data, ...patch } };
}
export function makeSegment(kind: SegmentKind, data: JsonRecord = {}): unknown {
  return { [kind]: { id: newId(), ...data } };
}
export function makeRun(value = "", extra: JsonRecord = {}): JsonRecord {
  return { id: newId(), text: value, isBold: false, isItalic: false, isUnderline: false,
    isStrikethrough: false, isInlineCode: false, fontSizeDelta: 0, ...extra };
}
export function makeParagraph(style: string = "body", value = "", extra: JsonRecord = {}): JsonRecord {
  return { id: newId(), style, runs: [makeRun(value)], isChecked: false, indentLevel: 0,
    isCollapsed: false, alignment: "leading", ...extra };
}
export function makeRichText(value = "", style = "body"): unknown {
  return makeSegment("richText", { paragraphs: [makeParagraph(style, value)] });
}
export function paragraphText(paragraph: unknown): string {
  return array(record(paragraph).runs).map(run => text(record(run).text)).join("");
}
export function headingLevel(style: unknown): number {
  return style === "title" ? 1 : style === "heading" ? 2 : style === "subheading" ? 3 : 0;
}
export function isList(style: unknown): boolean {
  return style === "checklist" || style === "bulletList" || style === "dashedList" || style === "numberedList";
}
export function safeColor(value: unknown): string | undefined {
  const color = text(value);
  return /^#(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(color) ? color : undefined;
}
export function adaptiveTextColor(value: unknown): string | undefined {
  const supplied = safeColor(value);
  if (!supplied) return undefined;
  const color = canonicalEditorTextColor(supplied) ?? supplied;
  const preset = TEXT_COLORS.find(item => item[2].toLowerCase() === color.toLowerCase() || item[3].toLowerCase() === color.toLowerCase());
  return preset ? "var(--ax-editor-color-" + preset[0] + ", " + preset[2] + ")" : color;
}
const UUID = /^[\da-f]{8}-[\da-f]{4}-[\da-f]{4}-[\da-f]{4}-[\da-f]{12}$/i;
const NOTE_ANCHORS = new Set(["sub", "block", "node", "excerpt", "paragraph", "cell"]);

/** Public deep links, AppKit's attributed-text URL and AexusEntityURI all open in the note host. */
export function entityLinkDestination(href: unknown): { id: string; kind: "notes" | "notion" | "drawio" | "map"; subId?: string } | undefined {
  const raw = text(href).trim();
  if (!/^aexus(?:-notes?|-cross)?:\/\//i.test(raw) || /\s/.test(raw)) return undefined;
  try {
    const url = new URL(raw);
    if (url.username || url.password || url.port) return undefined;
    const host = url.hostname.toLowerCase();
    const kind = host === "page" ? "notion" : host === "pad" ? "drawio" : host === "map" ? "map" : "notes";
    const entity = (url.protocol === "aexus:" || url.protocol === "aexus-cross:") && (kind !== "notes" || host === "note" || host === "notes");
    const appKit = url.protocol === "aexus-note:";
    if (!entity && !appKit && !(url.protocol === "aexus-notes:" && host === "note")) return undefined;
    const path = url.pathname.replace(/\/$/, "");
    if (appKit && path) return undefined;
    const id = appKit ? host : path.slice(1);
    if (!UUID.test(id)) return undefined;
    let subId: string | undefined;
    if (entity) {
      url.searchParams.forEach((value, key) => {
        if (subId === undefined && NOTE_ANCHORS.has(key.toLowerCase())) subId = value;
      });
      subId = (subId ?? decodeURIComponent(url.hash.slice(1))).trim() || undefined;
    }
    if (kind === "drawio") {
      const page = url.searchParams.get("page"), cell = url.searchParams.get("cell");
      if (page && cell) subId = page + ":" + cell;
    }
    return { id: id.toUpperCase(), kind, subId };
  } catch { return undefined; }
}
export function noteDestination(href: unknown): { id: string; subId?: string } | undefined {
  const target = entityLinkDestination(href);
  return target?.kind === "notes" ? { id: target.id, subId: target.subId } : undefined;
}
export function safeURL(value: unknown): string | undefined {
  const raw = text(value).trim();
  if (!raw) return undefined;
  try {
    const url = new URL(raw);
    if (url.protocol === "aexus-notes:" || url.protocol === "aexus-note:" || url.protocol === "aexus-cross:"
      || (url.protocol === "aexus:" && /^(notes?|page|pad|map)$/i.test(url.hostname))) return entityLinkDestination(raw) ? raw : undefined;
    return ["https:", "http:", "mailto:", "tel:", "aexus:"].includes(url.protocol) ? raw : undefined;
  } catch { return undefined; }
}
export function inlineLinkHref(value: unknown): string | undefined {
  if (typeof value === "string") return safeURL(value);
  const link = record(value);
  const noteId = text(record(link.note).noteId);
  if (noteId) return UUID.test(noteId) ? "aexus://note/" + noteId.toUpperCase() : undefined;
  return safeURL(record(link.url)._0);
}
export function linkAttributes(el: Element) {
  const href = safeURL(el.getAttribute("href"));
  if (!href) return null;
  const kind = el.getAttribute("data-subpage-kind");
  const note = noteDestination(href);
  const target = note && !note.subId && kind === "notes" ? { note: { noteId: note.id } } : { url: { _0: href } };
  return { target, subpageKind: kind === "notes" || kind === "notion" ? kind : null };
}
export { modifierLabel } from "../common/models";
export function localDateValue(seconds: unknown): string {
  const value = number(seconds, NaN);
  if (!Number.isFinite(value)) return "";
  const date = new Date(value * 1000);
  if (!Number.isFinite(date.getTime())) return "";
  const adjusted = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return adjusted.toISOString().slice(0, 10);
}
