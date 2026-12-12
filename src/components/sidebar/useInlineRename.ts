import { useCallback, useLayoutEffect, useRef, useState } from 'react';
import type { Dispatch, SetStateAction } from 'react';
import { registerWorkspaceFlush } from '../../store';
import type { TreeRow } from './model';
import { errorMessage, loadRenameRevision, renameItem } from './sidebarApi';

export interface InlineRenameDraft { row: TreeRow; value: string }
interface PendingRename extends InlineRenameDraft { version: number; expectedUpdatedAt?: number }
interface Options { onBeforeMutation?: () => Promise<void>; onSaved: () => void; onError: (reason: unknown) => void }

/** A local name draft participates in the workspace's final flush phase. */
export function useInlineRename(options: Options) {
  const callbacks = useRef(options); callbacks.current = options;
  const pending = useRef<PendingRename | null>(null);
  const version = useRef(0);
  const live = useRef(false);
  const generation = useRef(0);
  const work = useRef<Promise<void> | null>(null);
  const [draft, publishDraft] = useState<InlineRenameDraft | null>(null);
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const setDraft: Dispatch<SetStateAction<InlineRenameDraft | null>> = useCallback(action => {
    if (!live.current) return;
    const previous = pending.current;
    const value = typeof action === 'function' ? action(previous) : action;
    pending.current = value ? { ...value, version: ++version.current,
      expectedUpdatedAt: previous?.row.key === value.row.key ? previous.expectedUpdatedAt : undefined } : null;
    publishDraft(value); setFailed(false); setFailure(null);
  }, []);
  const discardIfRevoked = useCallback((revoked: (row: TreeRow) => boolean) => {
    if (!pending.current || !revoked(pending.current.row)) return;
    generation.current += 1;
    pending.current = null;
    work.current = null;
    setDraft(null);
    setSaving(false);
  }, [setDraft]);
  const flush = useCallback((): Promise<void> => {
    if (!live.current) return Promise.resolve();
    const owner = generation.current;
    const currentOwner = () => live.current && owner === generation.current;
    if (work.current) return work.current;
    if (!pending.current) return Promise.resolve();
    const save = async () => {
      setSaving(true); setFailed(false); setFailure(null);
      try {
        while (pending.current) {
          const current = pending.current;
          const title = current.value.trim();
          if (!title || title === current.row.title) {
            if (pending.current?.version === current.version) { pending.current = null; publishDraft(null); }
            continue;
          }
          if (current.row.kind !== 'folder' && current.expectedUpdatedAt === undefined) {
            current.expectedUpdatedAt = await loadRenameRevision(current.row);
            if (!currentOwner()) return;
            if (pending.current?.row.key === current.row.key && pending.current.expectedUpdatedAt === undefined) pending.current.expectedUpdatedAt = current.expectedUpdatedAt;
          }
          if (pending.current?.version !== current.version) continue;
          const savedRevision = await renameItem(current.row, title, current.expectedUpdatedAt);
          if (!currentOwner()) return;
          const latest = pending.current;
          if (latest?.version === current.version) { pending.current = null; publishDraft(null); }
          else if (latest?.row.key === current.row.key) latest.expectedUpdatedAt = savedRevision;
          callbacks.current.onSaved();
        }
      } catch (reason) {
        if (!currentOwner()) return;
        setFailed(true); setFailure(errorMessage(reason)); callbacks.current.onError(reason); throw reason;
      } finally { if (currentOwner()) setSaving(false); }
    };
    const task = save().finally(() => { if (work.current === task) work.current = null; });
    work.current = task;
    return task;
  }, []);
  useLayoutEffect(() => {
    live.current = true;
    const unregister = registerWorkspaceFlush(() => {
      if (!live.current || (!work.current && !pending.current)) return;
      return flush();
    }, { priority: 100 });
    return () => {
      live.current = false;
      generation.current += 1;
      pending.current = null;
      work.current = null;
      unregister();
    };
  }, [flush]);
  const commit = useCallback(async (): Promise<boolean> => {
    if (!live.current) return false;
    const owner = generation.current;
    try {
      await callbacks.current.onBeforeMutation?.();
      if (!live.current || owner !== generation.current) return false;
      await flush();
      return live.current && owner === generation.current;
    } catch (reason) {
      if (live.current && owner === generation.current) callbacks.current.onError(reason);
      return false;
    }
  }, [flush]);
  const retry = useCallback(async (): Promise<boolean> => {
    // Explicit retry adopts a new base version; ordinary navigation never rebases conflicts.
    if (work.current) return false;
    if (pending.current) pending.current.expectedUpdatedAt = undefined;
    setFailed(false);
    return commit();
  }, [commit]);
  return { draft, setDraft, saving, failed, failure, flush, commit, retry, discardIfRevoked };
}
