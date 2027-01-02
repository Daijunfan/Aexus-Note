import { useCallback, useEffect, useRef, useState } from 'react';
import { useWorkspaceStore } from '../../store/workspace';
import { subscribeMapStore } from './storeLifetime';

let pendingNoteId: string | null = null;
interface NodeFocus { mapId: string; nodeId: string }
let pendingNode: NodeFocus | null = null;
const nodeListeners = new Set<(target: NodeFocus) => void>();
subscribeMapStore(() => { pendingNoteId = null; pendingNode = null; });
const listeners = new Set<(noteId: string) => void>();

interface PendingMapFocusPayload {
  seq?: number;
  mapId?: string | null;
  nodeId?: string | null;
  noteId?: string | null;
}

let lastDispatchedFocusKey: string | null = null;

function readStorePendingMapFocus(): PendingMapFocusPayload | null {
  const store = useWorkspaceStore.getState() as unknown as {
    pendingMapFocus?: PendingMapFocusPayload | null;
  };
  return store.pendingMapFocus ?? null;
}

function clearStorePendingMapFocus(): void {
  const store = useWorkspaceStore.getState() as unknown as {
    clearPendingMapFocus?: () => void;
    consumePendingMapFocus?: () => unknown;
    setPendingMapFocus?: (value: null) => void;
  };
  if (typeof store.clearPendingMapFocus === 'function') {
    store.clearPendingMapFocus();
  } else if (typeof store.consumePendingMapFocus === 'function') {
    store.consumePendingMapFocus();
  } else if (typeof store.setPendingMapFocus === 'function') {
    store.setPendingMapFocus(null);
  }
}

function focusPayloadKey(focus: PendingMapFocusPayload): string {
  if (typeof focus.seq === 'number') return `seq:${focus.seq}`;
  return `${focus.mapId ?? ''}:${focus.nodeId ?? ''}:${focus.noteId ?? ''}`;
}

function syncPendingMapFocusFromStore(): void {
  const focus = readStorePendingMapFocus();
  if (!focus) {
    lastDispatchedFocusKey = null;
    return;
  }
  const key = focusPayloadKey(focus);
  if (key === lastDispatchedFocusKey) return;
  lastDispatchedFocusKey = key;
  if (typeof focus.mapId === 'string' && focus.mapId && typeof focus.nodeId === 'string' && focus.nodeId) {
    pendingNoteId = null;
    pendingNode = { mapId: focus.mapId, nodeId: focus.nodeId };
    nodeListeners.forEach(listener => listener(pendingNode!));
  } else if (typeof focus.noteId === 'string' && focus.noteId) {
    pendingNode = null;
    pendingNoteId = focus.noteId;
    listeners.forEach(listener => listener(focus.noteId!));
  }
}

// App imports this module before mounting the workspace, retaining inspector handoffs.
if (typeof window !== 'undefined') {
  window.addEventListener('aexus:focus-map-node', event => {
    const detail = (event as CustomEvent<NodeFocus>).detail;
    if (!detail || typeof detail.mapId !== 'string' || typeof detail.nodeId !== 'string' || !detail.nodeId) return;
    pendingNoteId = null;
    pendingNode = detail;
    nodeListeners.forEach(listener => listener(detail));
  });
  window.addEventListener('aexus:focus-map-note', (event: Event) => {
    const detail: unknown = (event as CustomEvent<unknown>).detail;
    if (!detail || typeof detail !== 'object' || !('noteId' in detail) || typeof detail.noteId !== 'string') return;
    pendingNode = null;
    pendingNoteId = detail.noteId;
    listeners.forEach(listener => listener(detail.noteId as string));
  });
  useWorkspaceStore.subscribe((state, prevState) => {
    const nextFocus = (state as unknown as { pendingMapFocus?: PendingMapFocusPayload | null }).pendingMapFocus ?? null;
    const prevFocus = (prevState as unknown as { pendingMapFocus?: PendingMapFocusPayload | null }).pendingMapFocus ?? null;
    if (nextFocus === prevFocus) return;
    if (nextFocus && prevFocus && typeof nextFocus.seq === 'number' && nextFocus.seq === prevFocus.seq) return;
    syncPendingMapFocusFromStore();
  });
  syncPendingMapFocusFromStore();
}
export function subscribeMapFocus(listener: (noteId: string) => void): () => void {
  syncPendingMapFocusFromStore();
  listeners.add(listener);
  if (pendingNoteId) listener(pendingNoteId);
  return () => { listeners.delete(listener); };
}
export function acknowledgeMapFocus(noteId: string): void {
  if (pendingNoteId === noteId) pendingNoteId = null;
  const focus = readStorePendingMapFocus();
  if (focus?.noteId === noteId) clearStorePendingMapFocus();
}

// An event may precede mounting. History replay, conversely, emits no event.
export function useMapArrival(mapId: string | undefined, enabled: boolean) {
  const target = useWorkspaceStore(s => s.activeTarget);
  const storePending = useWorkspaceStore(s => (s as unknown as { pendingMapFocus?: PendingMapFocusPayload | null }).pendingMapFocus ?? null);
  const storePendingSeq = storePending?.seq;
  const [arrival, setArrival] = useState<NodeFocus | null>(null);
  useEffect(() => {
    if (!enabled || !mapId) { setArrival(null); return; }
    syncPendingMapFocusFromStore();
    const receive = (next: NodeFocus) => {
      if (next.mapId !== mapId) return;
      if (next === pendingNode) pendingNode = null;
      const focus = readStorePendingMapFocus();
      if (focus?.mapId === next.mapId && focus?.nodeId === next.nodeId) clearStorePendingMapFocus();
      setArrival({ ...next });
    };
    nodeListeners.add(receive);
    if (pendingNode?.mapId === mapId) receive(pendingNode);
    else if (storePending?.mapId === mapId && storePending?.nodeId) receive({ mapId, nodeId: storePending.nodeId });
    else if (target.section === 'map' && target.id === mapId && target.subId) receive({ mapId, nodeId: target.subId });
    // Never clear an in-flight arrival simply because clearStorePendingMapFocus() reset storePending to null;
    // the consumer clears arrival once focusNode/focusTopic finishes.
    return () => { nodeListeners.delete(receive); };
  }, [enabled, mapId, target, storePendingSeq]);
  return [enabled && arrival?.mapId === mapId ? arrival : null, setArrival] as const;
}

export function useArrivalPulse(owner: string) {
  const [pulse, setPulse] = useState<string | null>(null);
  const timer = useRef(0);
  const frame = useRef(0);
  useEffect(() => {
    setPulse(null);
    return () => { window.clearTimeout(timer.current); cancelAnimationFrame(frame.current); };
  }, [owner]);
  const start = useCallback((id: string) => {
    window.clearTimeout(timer.current);
    cancelAnimationFrame(frame.current);
    // Reset the animation even when following the same link twice.
    setPulse(null);
    frame.current = requestAnimationFrame(() => {
      setPulse(id);
      timer.current = window.setTimeout(() => setPulse(null), 1500);
    });
  }, []);
  return [pulse, start] as const;
}
