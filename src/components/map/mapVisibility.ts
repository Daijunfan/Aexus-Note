import { useSyncExternalStore } from 'react';
import { flushSync } from 'react-dom';
import type { NoteVisibilityInvalidation } from '../../api';
import type { MapDocument, NoteSummary } from './types';

// Every visible note may occur in a binding picker, a link suggestion or an open DSL draft.
// Only the host's authoritative revocation event advances this generation, never a normal save.
let visibility = 0;
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
};
export const mapVisibility = (): number => visibility;
export const useMapVisibility = (): number => useSyncExternalStore(subscribe, mapVisibility, mapVisibility);

if (typeof window !== 'undefined') window.addEventListener('aexus:note-visibility-invalidated', event => {
  const detail = (event as CustomEvent<NoteVisibilityInvalidation>).detail;
  if (!detail?.operation || (detail.operation === 'session.refresh' && !detail.noteIds?.length)) return;
  // Commit the mask before returning to the host, including portalled menus and code dialogs.
  flushSync(() => {
    visibility += 1;
    for (const listener of [...listeners]) listener();
  });
});

/** Topology projections follow core privacy.rs even for a temporarily unlocked editor. */
export function projectNoteSummary(note: NoteSummary): NoteSummary {
  if (!note.isLocked && !note.isDeleted && !note.isRedacted) return note;
  return { id: note.id, isLocked: note.isLocked, isDeleted: note.isDeleted, isRedacted: true,
    title: note.isDeleted ? 'Deleted Note' : 'Locked Note' };
}

/** Never display a pre-lock title from an optimistic edit, undo stack or recovery copy.
 * The original CAS snapshot remains owned by the document hook, not by this projection. */
export function projectMap(map: MapDocument, notes: readonly NoteSummary[]): MapDocument {
  const byId = new Map(notes.map(note => [note.id.toUpperCase(), note]));
  let changed = false;
  const nodes = map.nodes.map(node => {
    if (node.noteBinding.kind !== 'linkedNote') return node;
    const note = byId.get(node.noteBinding.noteId.toUpperCase());
    if (note && !note.isLocked && !note.isDeleted && !note.isRedacted) {
      // A stored mask can outlive a lock. Keep the safe title, but allow a new one
      // once the current catalog confirms that the binding is public again.
      if (!node.isRedacted) return node;
      changed = true;
      return { ...node, isRedacted: false };
    }
    changed = true;
    return {
      id: node.id, code: node.code, title: !note || note.isDeleted ? 'Deleted Note' : 'Locked Note',
      x: node.x, y: node.y, colorHex: node.colorHex, noteBinding: node.noteBinding, isRedacted: true,
    };
  });
  return changed ? { ...map, nodes } : map;
}
