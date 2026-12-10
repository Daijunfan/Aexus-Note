import { useCallback, useEffect, useRef, useState } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { applyDelta, entityDelta, renderSnapshot } from './persistence';
import { onWorkspaceReplacement, workspaceGeneration } from './lifecycle';

/** A serialized, awaitable save queue scoped to one committed store generation. */
export function useDurableDraft<T extends { id: string; updatedAt: number; [key: string]: unknown }>(
  initial: T, save: (value: T) => Promise<T | void>, onError: (error: unknown) => void, delay = 400,
) {
  const [draft, setDraft] = useState<T>(initial);
  const [status, setStatus] = useState<'saved' | 'saving' | 'error'>('saved');
  const owner = useRef(workspaceGeneration()), current = useRef(initial);
  const version = useRef(0), savedVersion = useRef(0);
  const saveRef = useRef(save), errorRef = useRef(onError);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const queue = useRef<Promise<void>>(Promise.resolve());
  const mounted = useRef(true);
  saveRef.current = save; errorRef.current = onError;
  const ownsStore = () => owner.current === workspaceGeneration();
  const enqueue = useCallback((): Promise<void> => {
    clearTimeout(timer.current);
    if (!ownsStore()) return Promise.resolve();
    const pending = queue.current.catch(() => undefined).then(async () => {
      if (!ownsStore() || savedVersion.current === version.current) return;
      const atVersion = version.current, snapshot = current.current;
      if (mounted.current) setStatus('saving');
      try {
        const saved = await saveRef.current(snapshot);
        if (!ownsStore()) return;
        savedVersion.current = atVersion;
        if (saved) {
          const next = atVersion === version.current ? renderSnapshot(saved) : renderSnapshot(applyDelta(saved, entityDelta(snapshot, current.current)), saved);
          current.current = next; if (mounted.current) setDraft(next);
        }
        if (mounted.current) setStatus(savedVersion.current === version.current ? 'saved' : 'saving');
      } catch (error) {
        if (!ownsStore()) return;
        if (mounted.current) setStatus('error');
        errorRef.current(error); throw error;
      }
    });
    queue.current = pending;
    return pending;
  }, []);
  const flush = useCallback(async (): Promise<void> => {
    clearTimeout(timer.current);
    if (!ownsStore()) return;
    await enqueue();
    while (ownsStore() && savedVersion.current !== version.current) await enqueue();
  }, [enqueue]);
  const change = useCallback((update: T | ((value: T) => T)) => {
    if (!ownsStore()) return;
    const value = typeof update === 'function' ? (update as (value: T) => T)(current.current) : update;
    current.current = value; version.current += 1;
    setDraft(value); setStatus('saving'); clearTimeout(timer.current);
    timer.current = setTimeout(() => { void enqueue().catch(() => undefined); }, delay);
  }, [delay, enqueue]);
  useEffect(() => {
    mounted.current = true;
    return () => { mounted.current = false; clearTimeout(timer.current); if (ownsStore()) void enqueue().catch(() => undefined); };
  }, [enqueue]);
  useEffect(() => onWorkspaceReplacement(() => { clearTimeout(timer.current); savedVersion.current = version.current; }), []);
  useEffect(() => registerWorkspaceFlush(flush), [flush]);
  return { draft, change, status, flush };
}
