import { useWorkspaceStore } from '../store/workspace';

export interface NoteVisibilityInvalidation {
  operation: 'note.close' | 'note.lock' | 'security.changePassword' | 'session.refresh';
  /** Omitted for global close/password changes. An empty list is never emitted. */
  noteIds?: string[];
}

function normalizedId(value: unknown): string | undefined {
  if (typeof value !== 'string' || !value.trim()) return undefined;
  const id = value.trim();
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)
    ? id.toUpperCase() : id;
}

/**
 * Call with the committed operation, or session.refresh after a rejected request.
 * Changes to projection_revision alone never establish a loss of visibility.
 */
export function notifyNoteVisibilityInvalidated(
  operation: string, id?: unknown, revokedNoteIds?: unknown,
): boolean {
  const explicit = operation === 'note.close' || operation === 'note.lock' || operation === 'security.changePassword';
  const target = normalizedId(id);
  const global = operation === 'security.changePassword' || (explicit && !target);
  const ids = new Set<string>();
  if (explicit && target) ids.add(target);
  if (Array.isArray(revokedNoteIds)) {
    for (const entry of revokedNoteIds) {
      const removed = normalizedId(entry);
      if (removed) ids.add(removed);
    }
  }
  if ((!global && ids.size === 0) || typeof window === 'undefined') return false;
  const detail: NoteVisibilityInvalidation = {
    operation: explicit ? operation : 'session.refresh',
    ...(global ? {} : { noteIds: [...ids] }),
  };
  // Never turn a committed write into a retry or replace the request's original error.
  try {
    window.dispatchEvent(new CustomEvent('aexus:note-visibility-invalidated', { detail }));
  } catch (error) {
    console.error('Could not notify protected note views.', error);
  }
  return true;
}

let browserRefreshPending = false;

/** The browser harness has no native data-changed event to schedule rehydration. */
export function notifyBrowserVisibility(
  operation: string, id?: unknown, revokedNoteIds?: unknown,
): void {
  if (!notifyNoteVisibilityInvalidated(operation, id, revokedNoteIds) || browserRefreshPending) return;
  browserRefreshPending = true;
  const refresh = () => {
    browserRefreshPending = false;
    useWorkspaceStore.getState().refresh();
  };
  if (typeof requestAnimationFrame === 'function') requestAnimationFrame(refresh);
  else queueMicrotask(refresh);
}
