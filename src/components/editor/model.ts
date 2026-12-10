import type { JsonRecord, ParagraphStyle, SegmentKind } from "./types";
import { canonicalEditorTextColor } from "../../styles/theme";
import { editorText } from "./localization";

export const SEGMENT_KINDS: readonly SegmentKind[] = [
  "richText", "table", "attachment", "sketch", "audio", "bookmark", "divider", "database", "drawioDiagram", "latex",
];
export const PARAGRAPH_STYLES: readonly ParagraphStyle[] = [
  "title", "heading", "subheading", "body", "monostyled", "blockQuote", "checklist", "bulletList", "dashedList", "numberedList",
];
export const HIGHLIGHTS: Readonly<Record<string, string>> = {
  purple: "#AF52DE", pink: "#FF2D55", orange: "#FF9500", mint: "#00C7BE", blue: "#007AFF",
};
export const HIGHLIGHT_RGB: Readonly<Record<string, readonly [number, number, number]>> = {
  purple: [.686, .322, .871], pink: [1, .176, .333], orange: [1, .584, 0], mint: [0, .780, .745], blue: [0, .478, 1],
};
export const TEXT_COLORS = [
  ["graphite", "石墨灰", "#4B5563", "#9CA3AF", "Graphite"], ["crimson", "绯红", "#DC2626", "#F87171", "Crimson Red"],
  ["coral", "珊瑚橙", "#C2410C", "#FB923C", "Coral Orange"], ["amber", "琥珀金", "#B45309", "#FBBF24", "Amber Gold"],
  ["emerald", "翠绿", "#047857", "#34D399", "Emerald Green"], ["teal", "青碧", "#0F766E", "#2DD4BF", "Teal"],
  ["cobalt", "钴蓝", "#2563EB", "#60A5FA", "Cobalt Blue"], ["indigo", "靛蓝", "#4F46E5", "#818CF8", "Indigo"],
  ["purple", "绛紫", "#7C3AED", "#A78BFA", "Royal Purple"], ["rose", "玫瑰粉", "#E11D48", "#FB7185", "Rose Pink"],
] as const;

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
export function jsonKey(value: unknown): string {
  try { return JSON.stringify(value) ?? ""; } catch { return ""; }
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
  const kind = SEGMENT_KINDS.find(key => isRecord(wrapper[key]))
    ?? Object.keys(wrapper).find(key => isRecord(wrapper[key])) ?? "unknown";
  const data = record(wrapper[kind]);
  return { kind, data, wrapper, id: text(data.id, fallbackId) };
}
export function changeSegment(value: unknown, patch: JsonRecord): unknown {
  const segment = readSegment(value);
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
export function noteDestination(href: unknown): { id: string; subId?: string } | undefined {
  const raw = text(href).trim();
  if (!/^aexus(?:-notes?|-cross)?:\/\//i.test(raw) || /\s/.test(raw)) return undefined;
  try {
    const url = new URL(raw);
    if (url.username || url.password || url.port) return undefined;
    const host = url.hostname.toLowerCase();
    const entity = (url.protocol === "aexus:" || url.protocol === "aexus-cross:") && (host === "note" || host === "notes");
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
    return { id: id.toUpperCase(), subId };
  } catch { return undefined; }
}
export function safeURL(value: unknown): string | undefined {
  const raw = text(value).trim();
  if (!raw) return undefined;
  try {
    const url = new URL(raw);
    if (url.protocol === "aexus-notes:" || url.protocol === "aexus-note:" || url.protocol === "aexus-cross:"
      || (url.protocol === "aexus:" && /^notes?$/i.test(url.hostname))) return noteDestination(raw) ? raw : undefined;
    return ["https:", "http:", "mailto:", "tel:", "aexus:"].includes(url.protocol) ? raw : undefined;
  } catch { return undefined; }
}
export function inlineLinkHref(value: unknown): string | undefined {
  const link = record(value);
  const noteId = text(record(link.note).noteId);
  if (noteId) return UUID.test(noteId) ? "aexus-cross://note/" + noteId.toUpperCase() : undefined;
  return safeURL(record(link.url)._0);
}
export function modifierLabel(): string {
  return typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform) ? "⌘" : "Ctrl+";
}
export function localDateValue(seconds: unknown): string {
  const value = number(seconds, NaN);
  if (!Number.isFinite(value)) return "";
  const date = new Date(value * 1000);
  if (!Number.isFinite(date.getTime())) return "";
  const adjusted = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return adjusted.toISOString().slice(0, 10);
}
