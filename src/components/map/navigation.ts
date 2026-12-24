import { useCallback, useEffect, useRef, useState } from 'react';
import { useWorkspaceStore } from '../../store/workspace';
import { subscribeMapStore } from './storeLifetime';

let pendingNoteId: string | null = null;
interface NodeFocus { mapId: string; nodeId: string }
let pendingNode: NodeFocus | null = null;
const nodeListeners = new Set<(target: NodeFocus) => void>();
subscribeMapStore(() => { pendingNoteId = null; pendingNode = null; });
const listeners = new Set<(noteId: string) => void>();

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
}
export function subscribeMapFocus(listener: (noteId: string) => void): () => void {
  listeners.add(listener);
  if (pendingNoteId) listener(pendingNoteId);
  return () => { listeners.delete(listener); };
}
export function acknowledgeMapFocus(noteId: string): void {
  if (pendingNoteId === noteId) pendingNoteId = null;
}

// An event may precede mounting. History replay, conversely, emits no event.
export function useMapArrival(mapId: string | undefined, enabled: boolean) {
  const target = useWorkspaceStore(s => s.activeTarget);
  const [arrival, setArrival] = useState<NodeFocus | null>(null);
  useEffect(() => {
    if (!enabled || !mapId) { setArrival(null); return; }
    const receive = (next: NodeFocus) => {
      if (next.mapId !== mapId) return;
      if (next === pendingNode) pendingNode = null;
      setArrival({ ...next });
    };
    nodeListeners.add(receive);
    if (pendingNode?.mapId === mapId) receive(pendingNode);
    else if (target.section === 'map' && target.id === mapId && target.subId) receive({ mapId, nodeId: target.subId });
    else setArrival(null);
    return () => { nodeListeners.delete(receive); };
  }, [enabled, mapId, target]);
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
