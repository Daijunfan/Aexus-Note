import { isEnglishDocument } from './useLanguage';

export type RecordValue = Record<string, unknown>;

export function record(value: unknown): RecordValue {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as RecordValue : {};
}
export function text(value: unknown, fallback = ''): string { return typeof value === 'string' ? value : fallback; }
export function numeric(value: unknown, fallback = 0): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}
export function items(value: unknown): unknown[] { return Array.isArray(value) ? value : []; }
export function message(error: unknown): string { return error instanceof Error ? error.message : String(error); }
function modelText(zh: string, en: string): string {
  return isEnglishDocument() ? en : zh;
}
export function parseDocument(value: unknown): unknown {
  if (typeof value !== 'string') return value;
  try { return JSON.parse(value) as unknown; } catch { throw new Error(modelText('笔记文档格式损坏，已保留原始内容。', 'Note document is corrupted; original content was preserved.')); }
}

export interface NoteRecord extends RecordValue {
  id: string; title: string; document: unknown; plainText: string; snippet: string;
  isLocked: boolean; isUnlocked: boolean; isDeleted: boolean; isPinned: boolean;
  tags: string[]; createdAt: number | string; updatedAt: number | string;
  wordCount: number; characterCount: number; folderId: string;
}
export type NoteActionTarget = Pick<NoteRecord, 'id' | 'title'>
  & Partial<Pick<NoteRecord, 'isLocked' | 'isUnlocked' | 'isDeleted'>>
  & { isRedacted?: boolean };
export function noteRecord(value: unknown): NoteRecord {
  const note = record(value);
  if (typeof note.id !== 'string' || !note.id) throw new Error(modelText('笔记响应缺少有效 ID。', 'Note response is missing a valid ID.'));
  const document = parseDocument(note.document ?? note.documentJSON ?? null);
  return {
    ...note, id: note.id, title: text(note.title), document,
    plainText: text(note.plainText), snippet: text(note.snippet),
    isLocked: note.isLocked === true, isUnlocked: note.isUnlocked === true || note.unlocked === true,
    isDeleted: note.isDeleted === true, isPinned: note.isPinned === true,
    tags: items(note.tags).filter((tag): tag is string => typeof tag === 'string'),
    createdAt: typeof note.createdAt === 'string' ? note.createdAt : numeric(note.createdAt),
    updatedAt: typeof note.updatedAt === 'string' ? note.updatedAt : numeric(note.updatedAt, Number.NaN),
    wordCount: numeric(note.wordCount), characterCount: numeric(note.characterCount),
    folderId: text(note.folderId),
  };
}
export interface AppPreferences extends RecordValue {
  appearance: 'system' | 'light' | 'dark'; accentColorHex: string; language: string;
  defaultFontSize: number; zoomScale: number; showWordCountBar: boolean;
  newNoteStartsWith: string; defaultSort: string; sortDirection: string;
  groupByDate: boolean; sortCheckedItemsToBottom: boolean;
  enableMarkdownShortcuts: boolean; enableMathNotes: boolean;
  useBiometricsForLockedNotes: boolean; autoLockMinutes: number;
}
export const defaultPreferences: AppPreferences = {
  appearance: 'light', accentColorHex: '#E5A900', language: 'en',
  defaultFontSize: 15.5, zoomScale: 1, showWordCountBar: true, newNoteStartsWith: 'body',
  defaultSort: 'dateEdited', sortDirection: 'descending', groupByDate: true,
  sortCheckedItemsToBottom: false, enableMarkdownShortcuts: true, enableMathNotes: true,
  useBiometricsForLockedNotes: true, autoLockMinutes: 5,
};
export function preferences(value: unknown): AppPreferences {
  const source = record(value);
  const merged = { ...defaultPreferences, ...source };
  return {
    ...merged,
    appearance: ['system', 'light', 'dark'].includes(text(merged.appearance)) ? merged.appearance : 'light',
    defaultFontSize: Math.min(28, Math.max(12, numeric(merged.defaultFontSize, 15.5))),
    zoomScale: Math.min(2, Math.max(0.7, numeric(merged.zoomScale, 1))),
  } as AppPreferences;
}
export function dateValue(value: unknown): Date | null {
  const date = typeof value === 'number' ? new Date(value * 1000) : typeof value === 'string' ? new Date(value) : null;
  return date && Number.isFinite(date.getTime()) && date.getTime() > 0 ? date : null;
}
export function dateLabel(value: unknown, detailed = false): string {
  const date = dateValue(value);
  const locale = typeof document !== 'undefined' && document.documentElement.lang ? document.documentElement.lang : undefined;
  return date ? new Intl.DateTimeFormat(locale, detailed
    ? { dateStyle: 'medium', timeStyle: 'short' } : { month: 'short', day: 'numeric' }).format(date) : '';
}
export function isMac(): boolean {
  if (typeof document !== 'undefined' && document.documentElement.dataset.platform) {
    return document.documentElement.dataset.platform === 'macos';
  }
  if (typeof navigator === 'undefined') return false;
  const nav = navigator as Navigator & { userAgentData?: { platform?: string } };
  const platform = nav.userAgentData?.platform || nav.platform || nav.userAgent;
  return /mac|iphone|ipad|ipod/i.test(platform);
}
export function primaryKey(event: Pick<KeyboardEvent, 'metaKey' | 'ctrlKey'>): boolean {
  return isMac() ? event.metaKey : event.ctrlKey;
}
export const modifierLabel = (): string => isMac() ? '⌘' : 'Ctrl+';
export function isTextInput(target: EventTarget | null): boolean {
  return target instanceof HTMLElement && (target.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(target.tagName));
}
export function titleOf(value: unknown, fallback = modelText('无标题', 'Untitled')): string { return text(record(value).title).trim() || fallback; }
