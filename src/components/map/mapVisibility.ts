import { useSyncExternalStore } from 'react';
import { flushSync } from 'react-dom';
import type { NoteVisibilityInvalidation } from '../../api';
import { isEnglishDocument } from '../common/useLanguage';
import { getTopicBinding, mapTopicTree, type MindTopic } from './mindmapTypes';
import type { MapDocument, NoteSummary } from './types';

function redactedNoteLabel(deleted: boolean): string {
  const en = isEnglishDocument();
  return deleted ? (en ? 'Deleted Note' : '已删除笔记') : (en ? 'Locked Note' : '已锁定笔记');
}

// Every visible note may occur in a binding picker, a link suggestion or an open DSL draft.
// Only the host's authoritative revocation event advances this generation, never a normal save.
let visibility = 0;
const invalidations: Array<{ generation: number; noteIds: ReadonlySet<string> | null }> = [];
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
};
export const mapVisibility = (): number => visibility;
export const useMapVisibility = (): number => useSyncExternalStore(subscribe, mapVisibility, mapVisibility);
export function mapVisibilityAffects(noteId: string | null | undefined, sinceGeneration: number): boolean {
  if (sinceGeneration >= visibility) return false;
  const target = noteId?.trim().toUpperCase();
  if (!invalidations.length || sinceGeneration < invalidations[0].generation - 1) return true;
  for (const entry of invalidations) {
    if (entry.generation <= sinceGeneration) continue;
    if (entry.noteIds === null) return true;
    if (target && entry.noteIds.has(target)) return true;
  }
  return false;
}

if (typeof window !== 'undefined') window.addEventListener('aexus:note-visibility-invalidated', event => {
  const detail = (event as CustomEvent<NoteVisibilityInvalidation>).detail;
  if (!detail?.operation || (detail.operation === 'session.refresh' && !detail.noteIds?.length)) return;
  const noteIds = detail.noteIds?.length ? new Set(detail.noteIds.map(id => id.toUpperCase())) : null;
  // Commit the mask before returning to the host, including portalled menus and code dialogs.
  flushSync(() => {
    visibility += 1;
    invalidations.push({ generation: visibility, noteIds });
    if (invalidations.length > 32) invalidations.shift();
    for (const listener of [...listeners]) listener();
  });
});

/** Topology projections follow core privacy.rs while honoring authoritative session-unlocked titles. */
export function projectNoteSummary(note: NoteSummary, unlockedNoteTitles?: ReadonlyMap<string, string>): NoteSummary {
  if (note.isLocked && !note.isDeleted && unlockedNoteTitles?.has(note.id.toUpperCase())) {
    return {
      ...note,
      title: unlockedNoteTitles.get(note.id.toUpperCase())!,
      isUnlocked: true,
      isRedacted: false,
    };
  }
  if ((!note.isLocked || note.isUnlocked === true) && !note.isDeleted && !note.isRedacted) return note;
  return { id: note.id, isLocked: note.isLocked, isDeleted: note.isDeleted, isRedacted: true,
    title: redactedNoteLabel(Boolean(note.isDeleted)) };
}

/** Never display a pre-lock title from an optimistic edit, undo stack or recovery copy.
 * The original CAS snapshot remains owned by the document hook, not by this projection. */
export function projectMap(
  map: MapDocument,
  notes: readonly NoteSummary[],
  unlockedNoteTitles?: ReadonlyMap<string, string>,
): MapDocument {
  const byId = new Map(notes.map(note => [note.id.toUpperCase(), note]));
  let changed = false;
  const nodes = map.nodes.map(node => {
    if (node.noteBinding.kind !== 'linkedNote') return node;
    const noteId = node.noteBinding.noteId.toUpperCase();
    const note = byId.get(noteId);
    if (note && !note.isDeleted && ((!note.isLocked && !note.isRedacted) || note.isUnlocked === true || Boolean(unlockedNoteTitles?.has(noteId)))) {
      // A stored mask can outlive a lock. Keep the safe title, but allow a new one
      // once the current catalog confirms that the binding is public again.
      if (!node.isRedacted) return node;
      changed = true;
      return { ...node, isRedacted: false };
    }
    changed = true;
    return {
      id: node.id, code: node.code, title: redactedNoteLabel(!note || Boolean(note.isDeleted)),
      x: node.x, y: node.y, colorHex: node.colorHex, noteBinding: node.noteBinding, isRedacted: true,
    };
  });
  let mindmap = map.mindmap ?? null;
  if (mindmap?.root) {
    let sheetChanged = false;
    const protectTopic = (topic: MindTopic): MindTopic => {
      const binding = getTopicBinding(topic);
      if (binding.kind !== 'linkedNote') return topic;
      const noteId = binding.noteId.toUpperCase();
      const note = byId.get(noteId);
      if (note && !note.isDeleted && ((!note.isLocked && !note.isRedacted) || note.isUnlocked === true || Boolean(unlockedNoteTitles?.has(noteId)))) {
        if (!topic.isRedacted) return topic;
        sheetChanged = true;
        return { ...topic, isRedacted: false };
      }
      sheetChanged = true;
      return {
        ...topic,
        title: redactedNoteLabel(!note || Boolean(note.isDeleted)),
        notes: '',
        callout: null,
        equation: null,
        link: null,
        labels: [],
        markers: [],
        isRedacted: true,
      };
    };
    const nextRoot = mapTopicTree(mindmap.root, protectTopic);
    const nextFloating = mindmap.floating?.map(item => mapTopicTree(item, protectTopic));
    if (sheetChanged) {
      changed = true;
      mindmap = { ...mindmap, root: nextRoot, ...(nextFloating ? { floating: nextFloating } : {}) };
    }
  }
  return changed ? { ...map, nodes, mindmap } : map;
}
