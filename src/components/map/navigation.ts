import { subscribeMapStore } from './storeLifetime';

let pendingNoteId: string | null = null;
subscribeMapStore(() => { pendingNoteId = null; });
const listeners = new Set<(noteId: string) => void>();

// App imports this module before mounting the workspace, retaining inspector handoffs.
if (typeof window !== 'undefined') {
  window.addEventListener('aexus:focus-map-note', (event: Event) => {
    const detail: unknown = (event as CustomEvent<unknown>).detail;
    if (!detail || typeof detail !== 'object' || !('noteId' in detail) || typeof detail.noteId !== 'string') return;
    pendingNoteId = detail.noteId;
    listeners.forEach(listener => listener(detail.noteId as string));
  });
}
export function subscribeMapFocus(listener: (noteId: string) => void): () => void {
  listeners.add(listener);
  if (pendingNoteId) listener(pendingNoteId);
  return () => { listeners.delete(listener); };
}
export function acknowledgeMapFocus(noteId: string): void {
  if (pendingNoteId === noteId) pendingNoteId = null;
}
