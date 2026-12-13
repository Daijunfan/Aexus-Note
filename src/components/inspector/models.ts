import { isEnglishDocument } from '../common/useLanguage';

export interface NoteInspectorProps {
  noteId: string;
  note: unknown;
  document?: unknown;
  revision: number;
  onOpenNote?: (id: string) => void;
  onOpenEntity?: (id: string, kind?: string, subId?: string) => void | Promise<void>;
  onChanged?: () => void;
  onBeforeMutation?: () => Promise<void>;
  onError?: (message: string) => void;
  onNotice?: (message: string) => void;
  onClose?: () => void;
}

export type JsonObject = Record<string, unknown>;

export function object(value: unknown): JsonObject {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? value as JsonObject : {};
}
export function string(value: unknown, fallback = ''): string {
  return typeof value === 'string' ? value : fallback;
}
export function number(value: unknown, fallback = 0): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}
export function array(value: unknown): unknown[] { return Array.isArray(value) ? value : []; }
export function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : typeof error === 'string' ? error : (isEnglishDocument() ? 'Operation failed' : '操作未能完成');
}
export function redacted(value: unknown): boolean {
  const note = object(value);
  return note.isDeleted === true || note.isRedacted === true || note.isLockedRedacted === true
    || (note.isLocked === true && note.isUnlocked !== true);
}
export function tagsFor(value: unknown): string[] {
  return array(object(value).tags).filter((tag): tag is string => typeof tag === 'string');
}

export interface FolderInfo { id: string; name: string; colorHex: string; }
export interface RelatedNote { id: string; title: string; folderId: string; colorHex: string; contextSnippet?: string; }
export interface NoteRelations {
  outgoing: RelatedNote[];
  backlinks: RelatedNote[];
}
export interface StudioLink { id: string; kind: string; entityId: string; title: string; subId?: string; containerId?: string; }
export interface PadBinding {
  id: string; diagramId: string; pageId: string; cellId: string; cellLabel: string;
  diagramTitle: string; accentHex: string;
}
export interface NoteVersion {
  id: string; title: string; plainText: string; reason: string; createdAt: number;
}
export interface DiffLine { id: number; kind: 'added' | 'removed' | 'unchanged'; text: string; }
export interface DiffResult { lines: DiffLine[]; addedCount: number; removedCount: number; }
export interface Heading { id: string; text: string; level: number; }
export interface NoteMetrics {
  wordCount: number; characterCount: number; readingMinutes: number;
  checklistTotal: number; checklistCompleted: number;
}

export function cssColor(value: unknown, fallback = 'var(--ax-accent, #E5A900)'): string {
  const raw = string(value).trim(), color = raw.startsWith('#') ? raw : '#' + raw;
  return /^#(?:[\da-fA-F]{3}|[\da-fA-F]{6}|[\da-fA-F]{8})$/.test(color) ? color : fallback;
}

export function folderColor(folderId: string, explicit?: unknown): string {
  const raw = string(explicit).trim();
  if (raw) return cssColor(raw, '#E5A900');
  const palette = ['#E5A900', '#007AFF', '#34C759', '#AF52DE', '#FF9500', '#FF2D55', '#30B0C7', '#5856D6'];
  // Only the low three bits are needed for native FNV-1a64 modulo eight.
  let index = 5;
  for (const byte of new TextEncoder().encode(folderId.toUpperCase())) index = ((index ^ byte) * 3) & 7;
  return palette[index] ?? '#E5A900';
}
