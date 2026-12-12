import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { applyDelta, entityDelta, renderSnapshot } from './persistence';
import { onWorkspaceReplacement, workspaceGeneration } from './lifecycle';

type DraftStatus = 'saved' | 'saving' | 'error';

// Mirrors share one live snapshot and one serialized writer, including edits awaiting debounce.
export function createDraftState<T>(initial: T) {
  let snapshot = { draft: initial, status: 'saved' as DraftStatus };
  const listeners = new Set<() => void>();
  return {
    owner: workspaceGeneration(), version: 0, savedVersion: 0, queue: Promise.resolve(),
    timer: undefined as ReturnType<typeof setTimeout> | undefined,
    subscribe(notify: () => void) {
      listeners.add(notify);
      return () => { listeners.delete(notify); };
    },
    snapshot: () => snapshot,
    publish(draft: T, status: DraftStatus) {
      if (snapshot.draft === draft && snapshot.status === status) return;
      snapshot = { draft, status };
      for (const notify of listeners) notify();
    },
  };
}

/** A serialized, awaitable save queue scoped to one committed store generation. */
export function useDurableDraft<T extends { id: string; updatedAt: number; [key: string]: unknown }>(
  initial: T, save: (value: T) => Promise<T | void>, onError: (error: unknown) => void, delay = 400,
  shared?: ReturnType<typeof createDraftState<T>>,
) {
  const [state] = useState(() => shared ?? createDraftState(initial));
  const snapshot = useSyncExternalStore(state.subscribe, state.snapshot);
  const saveRef = useRef(save), errorRef = useRef(onError);
  saveRef.current = save; errorRef.current = onError;
  const ownsStore = () => state.owner === workspaceGeneration();
  const enqueue = useCallback((): Promise<void> => {
    clearTimeout(state.timer);
    if (!ownsStore()) return Promise.resolve();
    const pending = state.queue.catch(() => undefined).then(async () => {
      if (!ownsStore() || state.savedVersion === state.version) return;
      const atVersion = state.version, before = state.snapshot().draft;
      state.publish(before, 'saving');
      try {
        const saved = await saveRef.current(before);
        if (!ownsStore()) return;
        state.savedVersion = atVersion;
        const current = state.snapshot().draft;
        const next = !saved ? current : atVersion === state.version ? renderSnapshot(saved)
          : renderSnapshot(applyDelta(saved, entityDelta(before, current)), saved);
        state.publish(next, state.savedVersion === state.version ? 'saved' : 'saving');
      } catch (error) {
        if (!ownsStore()) return;
        state.publish(state.snapshot().draft, 'error');
        errorRef.current(error); throw error;
      }
    });
    state.queue = pending;
    return pending;
  }, [state]);
  const flush = useCallback(async (): Promise<void> => {
    await enqueue();
    while (ownsStore() && state.savedVersion !== state.version) await enqueue();
  }, [state, enqueue]);
  const change = useCallback((update: T | ((value: T) => T)) => {
    if (!ownsStore()) return;
    const value = typeof update === 'function' ? (update as (value: T) => T)(state.snapshot().draft) : update;
    state.version += 1;
    state.publish(value, 'saving');
    clearTimeout(state.timer);
    state.timer = setTimeout(() => { void enqueue().catch(() => undefined); }, delay);
  }, [state, delay, enqueue]);
  useEffect(() => () => { void enqueue().catch(() => undefined); }, [enqueue]);
  useEffect(() => onWorkspaceReplacement(() => { clearTimeout(state.timer); state.savedVersion = state.version; }), [state]);
  useEffect(() => registerWorkspaceFlush(flush), [flush]);
  return { ...snapshot, change, flush };
}
