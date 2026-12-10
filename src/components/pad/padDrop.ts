import { countPadChecklist } from './padNoteActions';
import type { PadNoteProjection } from './padNoteActions';
import { isPrivateNote, numberValue, record, stringValue } from './types';
import type { PadNoteSummary, PadSnapshot, Translate } from './types';

export type PadDropToken = { kind: 'note' | 'folder'; id: string };
export interface PadDropPoint { x: number; y: number }
export interface PadDropNotePayload extends Pick<PadNoteProjection, 'title'> {
  noteId: string;
  subtitle: string;
}
export interface PadDropInsertion {
  notes: PadDropNotePayload[];
  edges: PadSnapshot['directedEdges'];
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function uuid(value: unknown): string | null {
  return typeof value === 'string' && uuidPattern.test(value) ? value.toUpperCase() : null;
}

/** Native handleCanvasDropToken: prefixes are case-sensitive; bare IDs must be active Notes. */
export function parsePadDropToken(raw: unknown, activeNoteIds: Iterable<string> = []): PadDropToken | null {
  if (typeof raw !== 'string') return null;
  const token = raw.trim();
  for (const prefix of ['aexus-note:', 'note:']) {
    if (!token.startsWith(prefix)) continue;
    const id = uuid(token.slice(prefix.length));
    return id ? { kind: 'note', id } : null;
  }
  for (const prefix of ['aexus-folder:', 'folder:']) {
    if (!token.startsWith(prefix)) continue;
    const id = uuid(token.slice(prefix.length));
    return id ? { kind: 'folder', id } : null;
  }
  const id = uuid(token);
  if (!id) return null;
  for (const activeId of activeNoteIds) {
    if (uuid(activeId) === id) return { kind: 'note', id };
  }
  return null;
}

/** Coordinates are local iframe viewport pixels; the draw.io bridge applies pan/zoom. */
export function padDropPoint(raw: unknown): PadDropPoint | null {
  const value = record(raw);
  if (typeof value.x !== 'number' || !Number.isFinite(value.x)
    || typeof value.y !== 'number' || !Number.isFinite(value.y)) return null;
  return { x: Math.max(0, value.x), y: Math.max(0, value.y) };
}

function checklist(note: PadNoteSummary): { done: number; total: number } {
  if (note.document !== undefined && note.document !== null) return countPadChecklist(note.document);
  const total = Math.max(0, Math.trunc(numberValue(note.checklistTotal)));
  return { done: Math.min(total, Math.max(0, Math.trunc(numberValue(note.checklistDone)))), total };
}

function tags(note: PadNoteSummary): string[] {
  return Array.isArray(note.tags) ? note.tags.filter((tag: unknown): tag is string => typeof tag === 'string') : [];
}

function payload(note: PadNoteSummary, folder: boolean, t: Translate): PadDropNotePayload | null {
  const noteId = uuid(note.id);
  if (!noteId || note.isDeleted === true) return null;
  if (isPrivateNote(note) || note.document === null) {
    return folder ? null : { noteId, title: t('已锁定笔记', 'Locked Note'), subtitle: t('🔒 已锁定', '🔒 Locked') };
  }
  const { done, total } = checklist(note);
  const noteTags = tags(note);
  const taskSummary = total > 0 ? `✓ ${done}/${total}` : '';
  const subtitle = folder
    ? taskSummary || (noteTags.length ? '#' + noteTags[0] : '')
    : [taskSummary, noteTags.slice(0, 2).map((tag) => '#' + tag).join(' ')].filter(Boolean).join(' · ');
  return { noteId, title: note.title || t('无标题笔记', 'Untitled Note'), subtitle };
}

/** Supply an ordinary Note resolved by note.get; a deleted/malformed Note creates nothing. */
export function buildPadNoteDrop(note: PadNoteSummary, t: Translate): PadDropInsertion | null {
  const item = payload(note, false, t);
  return item ? { notes: [item], edges: [] } : null;
}

/** Preserve readable catalog order and direct folder membership, matching native insertion. */
export function buildPadFolderDrop(
  folderId: string,
  notes: readonly PadNoteSummary[],
  links: ReadonlyArray<Pick<PadSnapshot['directedEdges'][number], 'sourceNoteId' | 'targetNoteId'>>,
  t: Translate,
): PadDropInsertion {
  const id = uuid(folderId);
  const result: PadDropInsertion = { notes: [], edges: [] };
  if (!id) return result;
  const inserted = new Set<string>();
  for (const note of notes) {
    if (uuid(stringValue(note.folderId)) !== id) continue;
    const item = payload(note, true, t);
    if (!item || inserted.has(item.noteId)) continue;
    result.notes.push(item);
    inserted.add(item.noteId);
  }
  for (const link of links) {
    const sourceNoteId = uuid(link.sourceNoteId);
    const targetNoteId = uuid(link.targetNoteId);
    if (sourceNoteId && targetNoteId && inserted.has(sourceNoteId) && inserted.has(targetNoteId)) {
      result.edges.push({ sourceNoteId, targetNoteId, label: '' });
    }
  }
  return result;
}
