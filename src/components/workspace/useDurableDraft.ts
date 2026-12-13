import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { applyDelta, beginDirtyDraft, deltaEmpty, endDirtyDraft, entityDelta, renderSnapshot } from './persistence';
import { onWorkspaceReplacement, workspaceGeneration } from './lifecycle';

type DraftStatus = 'saved' | 'saving' | 'error';

// Mirrors share one live snapshot and one serialized writer, including edits awaiting debounce.
export function createDraftState<T>(initial: T) {
  let snapshot = { draft: initial, status: 'saved' as DraftStatus };
  const listeners = new Set<() => void>();
  return {
    owner: workspaceGeneration(), version: 0, savedVersion: 0, resetEpoch: 0,
    activeMounts: 0,
    dirtyTokens: new Set<symbol>(),
    suppressUnmountFlush: false,
    queue: Promise.resolve(),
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
  shared?: ReturnType<typeof createDraftState<T>>, entityKind?: 'page' | 'database' | 'item',
  beforeFlush?: () => void,
) {
  const [state] = useState(() => shared ?? createDraftState(initial));
  const [dirtyToken] = useState(() => Symbol('draft-dirty'));
  const snapshot = useSyncExternalStore(state.subscribe, state.snapshot);
  const saveRef = useRef(save), errorRef = useRef(onError), beforeFlushRef = useRef(beforeFlush);
  saveRef.current = save; errorRef.current = onError; beforeFlushRef.current = beforeFlush;
  const ownsStore = () => state.owner === workspaceGeneration();
  const entityIdRef = useRef(initial.id);
  entityIdRef.current = snapshot.draft.id;
  const markDirty = useCallback((id: string) => {
    if (!entityKind) return;
    state.dirtyTokens.add(dirtyToken);
    beginDirtyDraft(entityKind, id, dirtyToken);
  }, [state, entityKind, dirtyToken]);
  const clearAllDirty = useCallback((id: string) => {
    if (!entityKind) return;
    for (const token of state.dirtyTokens) endDirtyDraft(entityKind, id, token);
    state.dirtyTokens.clear();
    endDirtyDraft(entityKind, id, dirtyToken);
  }, [state, entityKind, dirtyToken]);
  const enqueue = useCallback((): Promise<void> => {
    beforeFlushRef.current?.();
    clearTimeout(state.timer);
    state.timer = undefined;
    if (!ownsStore()) return Promise.resolve();
    const pending = state.queue.catch(() => undefined).then(async () => {
      if (!ownsStore() || state.savedVersion === state.version) return;
      const epoch = state.resetEpoch;
      const atVersion = state.version, before = state.snapshot().draft;
      state.publish(before, 'saving');
      try {
        const saved = await saveRef.current(before);
        if (!ownsStore() || state.resetEpoch !== epoch) return;
        state.savedVersion = atVersion;
        const current = state.snapshot().draft;
        const next = !saved ? current : atVersion === state.version ? renderSnapshot(saved)
          : renderSnapshot(applyDelta(saved, entityDelta(before, current)), saved);
        const clean = state.savedVersion === state.version;
        if (clean) clearAllDirty(next.id);
        state.publish(next, clean ? 'saved' : 'saving');
      } catch (error) {
        if (!ownsStore() || state.resetEpoch !== epoch) return;
        state.publish(state.snapshot().draft, 'error');
        errorRef.current(error); throw error;
      }
    });
    state.queue = pending;
    return pending;
  }, [state, clearAllDirty]);
  const flush = useCallback(async (): Promise<void> => {
    beforeFlushRef.current?.();
    await enqueue();
    while (ownsStore() && state.savedVersion !== state.version) await enqueue();
  }, [state, enqueue]);
  const change = useCallback((update: T | ((value: T) => T)) => {
    if (!ownsStore()) return;
    const value = typeof update === 'function' ? (update as (value: T) => T)(state.snapshot().draft) : update;
    state.version += 1;
    markDirty(value.id);
    state.publish(value, 'saving');
    clearTimeout(state.timer);
    state.timer = setTimeout(() => { void enqueue().catch(() => undefined); }, delay);
  }, [state, delay, enqueue, markDirty]);
  const cancelTimer = useCallback(() => {
    clearTimeout(state.timer);
    state.timer = undefined;
  }, [state]);
  const setSuppressUnmountFlush = useCallback((flag: boolean) => {
    state.suppressUnmountFlush = flag;
  }, [state]);
  const discard = useCallback(() => {
    clearTimeout(state.timer);
    state.timer = undefined;
    state.resetEpoch += 1;
    state.savedVersion = state.version;
    clearAllDirty(entityIdRef.current);
    state.publish(state.snapshot().draft, 'saved');
  }, [state, clearAllDirty]);
  const reset = useCallback((fresh: T) => {
    if (!ownsStore()) return;
    clearTimeout(state.timer);
    state.timer = undefined;
    state.resetEpoch += 1;
    state.savedVersion = state.version;
    clearAllDirty(entityIdRef.current);
    clearAllDirty(fresh.id);
    state.publish(renderSnapshot(fresh), 'saved');
  }, [state, clearAllDirty]);
  const draftVersion = useCallback(() => state.version, [state]);
  const reconcileRetried = useCallback((ack: T, expectedVersion?: number, previousDraft?: T): boolean => {
    if (!ownsStore()) return false;
    const current = state.snapshot().draft;
    if ((expectedVersion !== undefined && state.version === expectedVersion) || deltaEmpty(entityDelta(ack, current))) {
      clearTimeout(state.timer);
      state.timer = undefined;
      state.resetEpoch += 1;
      state.savedVersion = state.version;
      clearAllDirty(entityIdRef.current);
      clearAllDirty(ack.id);
      state.publish(renderSnapshot(ack), 'saved');
      return true;
    }
    if (previousDraft) {
      const merged = renderSnapshot(applyDelta(ack, entityDelta(previousDraft, current)), ack);
      state.publish(merged, 'saving');
    }
    return false;
  }, [state, clearAllDirty]);
  const syncExternal = useCallback((updater: (current: T, clean: boolean) => T) => {
    if (!ownsStore()) return;
    const current = state.snapshot();
    const clean = state.savedVersion === state.version && current.status === 'saved';
    const next = updater(current.draft, clean);
    if (next !== current.draft) state.publish(next, current.status);
  }, [state]);
  useEffect(() => {
    state.activeMounts += 1;
    return () => {
      state.activeMounts = Math.max(0, state.activeMounts - 1);
      beforeFlushRef.current?.();
      const id = entityIdRef.current;
      if (state.activeMounts > 0) {
        if (state.savedVersion === state.version) clearAllDirty(id);
        return;
      }
      if (state.suppressUnmountFlush || state.savedVersion === state.version) {
        clearAllDirty(id);
        return;
      }
      void enqueue().catch(() => undefined).finally(() => {
        if (state.activeMounts === 0 && state.savedVersion === state.version) clearAllDirty(id);
      });
    };
  }, [enqueue, clearAllDirty, state]);
  useEffect(() => onWorkspaceReplacement(() => {
    clearTimeout(state.timer);
    state.timer = undefined;
    state.resetEpoch += 1;
    state.savedVersion = state.version;
    clearAllDirty(entityIdRef.current);
  }), [state, clearAllDirty]);
  useEffect(() => registerWorkspaceFlush(flush), [flush]);
  return { ...snapshot, change, flush, cancelTimer, setSuppressUnmountFlush, discard, reset, draftVersion, reconcileRetried, syncExternal };
}
