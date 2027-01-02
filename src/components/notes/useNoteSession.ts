import { startTransition, useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { recoverLockedNoteSession } from '../../store';
import { discardNoteEditorPending, flushNoteEditorDrafts, subscribeNoteEditorSettled, useWorkspaceStore } from '../../store/workspace';
import type { DraftRecoveryCredential } from '../../store';
import { flushSync } from 'react-dom';
import { request, WorkspaceRequestError } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';
import { message, noteRecord } from '../common/models';
import { linkedPads } from '../editor/visualTargets';
import { array, readDocument, readSegment, record, text as readText } from '../editor/model';
import { isEnglishDocument } from '../common/useLanguage';
import type { NoteRecord } from '../common/models';

export type RecoverAccess = (id: string, credential: DraftRecoveryCredential) => Promise<void> | null;
interface Draft { originalPads: string[]; document: unknown; version: number; expectedUpdatedAt?: number; protected: boolean; }
function deriveLiveTitle(document: unknown): string {
  const decoded = readDocument(document);
  if (!decoded.valid) return '';
  for (const entry of decoded.segments) {
    const seg = readSegment(entry);
    if (seg.kind !== 'richText') continue;
    for (const para of array(seg.data.paragraphs)) {
      const line = array(record(para).runs).map(run => {
        const r = record(run);
        const expr = readText(r.latexExpression);
        return expr ? `$${expr}$` : readText(r.text);
      }).join('').trim();
      if (line) return line;
    }
  }
  return '';
}

function editable(note: NoteRecord) {
  return !note.isDeleted && !note.isRedacted && (!note.isLocked || note.isUnlocked);
}
function project(note: NoteRecord, draft?: Draft): NoteRecord {
  if (note.isRedacted || (note.isLocked && !note.isUnlocked)) {
    return noteRecord({ id: note.id, isLocked: true, isDeleted: note.isDeleted, updatedAt: note.updatedAt });
  }
  return draft && editable(note) && (!draft.protected || note.isLocked)
    ? { ...note, document: draft.document } : note;
}
const suspendedMessage = () => isEnglishDocument()
  ? 'Access changed. Your draft is still here. Unlock the note and retry the save.'
  : '访问权限已变化，草稿已保留。请解锁笔记后重试保存。';
export function useNoteSession(id: string | null, revision: number, onSaved: () => void, active = true) {
  const [note, setNote] = useState<NoteRecord | null>(null);
  const [loading, setLoading] = useState(false);
  const [revalidatingMask, setRevalidatingMask] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saveConflict, setSaveConflict] = useState(false);
  const failed = useRef(new Map<string, { message: string; conflict: boolean }>());
  const [saveState, setSaveState] = useState<'saved' | 'pending' | 'saving' | 'error'>('saved');
  const drafts = useRef(new Map<string, Draft>());
  const pendingDiscardReload = useRef(new Set<string>());
  const deferredExternal = useRef<{ id: string; loaded: NoteRecord; seq: number } | null>(null);
  const noteCache = useRef(new Map<string, NoteRecord>());
  const acknowledged = useRef(new Map<string, number>());
  const acknowledgedDoc = useRef(new Map<string, { updatedAt: number; document: unknown }>());
  const rememberAckDoc = useCallback((noteId: string, updatedAt: number, document: unknown) => {
    acknowledgedDoc.current.delete(noteId);
    acknowledgedDoc.current.set(noteId, { updatedAt, document });
    if (acknowledgedDoc.current.size > 25) {
      const oldest = acknowledgedDoc.current.keys().next().value;
      if (oldest !== undefined) acknowledgedDoc.current.delete(oldest);
    }
  }, []);
  const cacheNote = useCallback((entry: NoteRecord) => {
    if (editable(entry) && !entry.isLocked) {
      noteCache.current.delete(entry.id);
      noteCache.current.set(entry.id, entry);
      if (noteCache.current.size > 25) {
        const oldest = noteCache.current.keys().next().value;
        if (oldest !== undefined) noteCache.current.delete(oldest);
      }
    } else {
      noteCache.current.delete(entry.id);
    }
  }, []);
  const saveGeneration = useRef(new Map<string, number>());
  const noteRef = useRef(note); noteRef.current = note;
  const activeId = useRef(id); activeId.current = id;
  const activeRef = useRef(active); activeRef.current = active;
  const completedLoadKey = useRef<string | null>(null);
  const loadSequence = useRef(0);
  const storeEpoch = useRef(0);
  const visibilityEpoch = useRef(0);
  const globalEvictEpoch = useRef(0);
  const evictEpoch = useRef(0);
  const pendingGlobalTeardown = useRef<{ id: string; epoch: number } | null>(null);
  const revisionRef = useRef(revision); revisionRef.current = revision;
  const reloadingDiscard = useRef<{ id: string; owner: symbol | null; eviction: number } | null>(null);
  const flushingForGlobalEvict = useRef<NoteRecord | null>(null);
  const editVersion = useRef(0);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const drain = useRef<Promise<boolean> | null>(null);
  const savedCallback = useRef(onSaved); savedCallback.current = onSaved;
  const [reloadToken, setReloadToken] = useState(0);
  const owner = useRef<symbol | null>(null);
  useLayoutEffect(() => {
    owner.current = Symbol();
    pendingGlobalTeardown.current = null;
    setRevalidatingMask(false);
    return () => { owner.current = null; };
  }, [id]);

  // A protected draft blocks every normal transition, including a flush before
  // unlocking. Only this still-mounted note can reauthenticate without saving.
  const recoverAccess = useCallback<RecoverAccess>((noteId, credential) => {
    const workspace = storeEpoch.current;
    const instance = owner.current;
    const draft = drafts.current.get(noteId);
    const stillOwned = () => instance !== null && workspace === storeEpoch.current && instance === owner.current
      && activeId.current === noteId && drafts.current.get(noteId) === draft;
    const eligible = (key: string) => {
      const masked = noteRef.current;
      return key === noteId && stillOwned() && !!draft?.protected && masked?.id === noteId
        && masked.isLocked && !masked.isUnlocked && !masked.isDeleted;
    };
    if (!eligible(noteId)) return null;
    return recoverLockedNoteSession(noteId, credential, eligible).then(() => {
      // Reload the verified projection; do not reset the draft's CAS base, clear
      // any earlier conflict or retry a save without the user's action.
      if (stillOwned()) savedCallback.current();
    });
  }, []);
  const flush = useCallback((): Promise<boolean> => {
    if (activeId.current) flushNoteEditorDrafts(activeId.current);
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (drain.current) return drain.current;
    if (drafts.current.size === 0) return Promise.resolve(true);
    const workspace = storeEpoch.current;
    const visibility = visibilityEpoch.current;
    const globalEvict = globalEvictEpoch.current;
    const work = async (): Promise<boolean> => {
      while (drafts.current.size > 0) {
        const entry = drafts.current.entries().next().value as [string, Draft] | undefined;
        if (!entry) break;
        const [noteId, draft] = entry;
        const previousFailure = failed.current.get(noteId);
        if (previousFailure) { setSaveState('error'); setSaveError(previousFailure.message); setSaveConflict(previousFailure.conflict); return false; }
        setSaveState('saving'); setSaveError(null); setSaveConflict(false);
        try {
          const expectedUpdatedAt = draft.expectedUpdatedAt;
          const english = isEnglishDocument();
          if (expectedUpdatedAt === undefined || !Number.isFinite(expectedUpdatedAt)) {
            throw new Error(english ? 'Missing note version metadata; your draft was kept. Reload to continue.' : '缺少笔记版本信息，草稿已保留。请重新载入后继续。');
          }
          const saved = noteRecord(await request('note.update', { id: noteId, document: draft.document, expectedUpdatedAt }));
          if (storeEpoch.current !== workspace || visibilityEpoch.current !== visibility) return false;
          if (saved.id !== noteId || typeof saved.updatedAt !== 'number' || !Number.isFinite(saved.updatedAt)) {
            throw new Error(english ? 'The save response is missing a valid version; your draft was kept.' : '保存响应缺少有效版本，草稿已保留。');
          }
          acknowledged.current.set(noteId, saved.updatedAt);
          if (editable(saved)) {
            rememberAckDoc(noteId, saved.updatedAt, draft.document);
          } else {
            acknowledgedDoc.current.delete(noteId);
          }
          saveGeneration.current.set(noteId, (saveGeneration.current.get(noteId) ?? 0) + 1);
          if (drafts.current.get(noteId)?.version === draft.version) drafts.current.delete(noteId);
          const latest = drafts.current.get(noteId);
          if (latest && typeof saved.updatedAt === 'number') latest.expectedUpdatedAt = saved.updatedAt;
          // Publish reverse references only after a committed document change. This relation
          // never replaces existing node bindings or links owned by other editors.
          const pads = linkedPads(draft.document);
          if (latest) latest.originalPads = pads;
          if (!draft.protected && pads.join() !== draft.originalPads.join()) {
            await request('cross-link.replaceOutgoing', {
              sourceKind: 'note', sourceId: noteId, relationType: 'noteVisualLink',
              targets: pads.map(id => ({ kind: 'drawioDiagram', id })),
            }).catch(reason => {
              window.dispatchEvent(new CustomEvent('aexus:toast', { detail: {
                message: (english ? 'Note saved. Could not sync Pad links: ' : '笔记已保存，画板反向链接未同步：') + message(reason),
              } }));
            });
            if (storeEpoch.current !== workspace || visibilityEpoch.current !== visibility) return false;
          }
          // Preserve CAS acknowledgement above even if an unscoped global eviction landed mid-save,
          // without caching or painting until the revalidation note.get confirms the note survived.
          if (globalEvictEpoch.current !== globalEvict) {
            if (activeId.current === noteId && (
              noteRef.current?.id !== noteId
              || typeof noteRef.current.updatedAt !== 'number'
              || noteRef.current.updatedAt < saved.updatedAt
            )) {
              setReloadToken((value) => value + 1);
            }
            if (drafts.current.size > 0) continue;
            break;
          }
          // Preserve our exact authored document object reference on our own save ack so
          // backend JSON key normalization never echoes into setContent and resets the caret/undo stack.
          const projected = project(saved, latest ?? draft);
          cacheNote(projected);
          if (activeId.current === noteId) {
            startTransition(() => setNote(projected));
          }
        } catch (failure) {
          if (storeEpoch.current !== workspace || visibilityEpoch.current !== visibility) return false;
          const conflict = failure instanceof WorkspaceRequestError && failure.code === 'conflict';
          failed.current.set(noteId, { message: message(failure), conflict });
          setSaveState('error'); setSaveError(message(failure)); setSaveConflict(conflict); return false;
        }
      }
      setSaveState('saved');
      // In Tauri desktop, commands::request already broadcasts aexus://data-changed.
      if (!('__TAURI_INTERNALS__' in window)) savedCallback.current();
      return true;
    };
    const promise = work().finally(() => { if (drain.current === promise) drain.current = null; });
    drain.current = promise;
    return promise;
  }, [cacheNote, rememberAckDoc]);
  const hasPending = useCallback(() => timer.current !== null || drain.current !== null || drafts.current.size > 0, []);
  const updateDocument = useCallback((document: unknown) => {
    const noteId = activeId.current;
    const source = noteRef.current ?? flushingForGlobalEvict.current;
    if (!noteId || !source || source.id !== noteId || !editable(source)) return;
    if (reloadingDiscard.current?.id === noteId) return;
    const previous = drafts.current.get(noteId);
    if (previous?.protected && !source.isLocked) return;
    drafts.current.set(noteId, { document, originalPads: previous?.originalPads ?? linkedPads(source.document), version: ++editVersion.current, protected: source.isLocked, expectedUpdatedAt: previous?.expectedUpdatedAt ?? acknowledged.current.get(noteId) });
    useWorkspaceStore.getState().setLiveNoteTitle(noteId, deriveLiveTitle(document));
    startTransition(() => {
      setNote((current) => current?.id === noteId && editable(current) ? { ...current, document } : current);
    });
    if (timer.current) clearTimeout(timer.current);
    if (failed.current.has(noteId)) return;
    setSaveState('pending'); setSaveError(null); setSaveConflict(false);
    timer.current = setTimeout(() => { void flush(); }, 750);
  }, [flush]);
  const applyLoadedNote = useCallback((id: string, loaded: NoteRecord) => {
    if (activeId.current !== id) return;
    if (pendingGlobalTeardown.current?.id === id) pendingGlobalTeardown.current = null;
    setRevalidatingMask(false);
    const isDiscard = pendingDiscardReload.current.delete(id);
    if (!isDiscard && !drafts.current.has(id) && editable(loaded)) {
      const probeState = flushNoteEditorDrafts(id);
      if (probeState === 'composing') {
        deferredExternal.current = { id, loaded, seq: loadSequence.current };
        setLoading(false);
        return;
      }
    }
    if (deferredExternal.current?.id === id) deferredExternal.current = null;
    if (isDiscard) {
      discardNoteEditorPending(id);
      const freshDoc = loaded.document && typeof loaded.document === 'object'
        ? { ...(loaded.document as Record<string, unknown>) }
        : loaded.document;
      const resetNote = project({ ...loaded, document: freshDoc });
      if (typeof loaded.updatedAt === 'number' && Number.isFinite(loaded.updatedAt)) {
        acknowledged.current.set(id, loaded.updatedAt);
      }
      cacheNote(resetNote);
      setNote(resetNote);
      setLoading(false);
      return;
    }
    if (!editable(loaded)) acknowledgedDoc.current.delete(id);
    const draft = drafts.current.get(id);
    const existing = noteRef.current;
    const cachedEntry = noteCache.current.get(id);
    const ackEntry = acknowledgedDoc.current.get(id);
    const versionMatches = !draft && editable(loaded) && typeof loaded.updatedAt === 'number'
      && loaded.updatedAt === acknowledged.current.get(id);
    const preservedDoc = versionMatches
      ? (existing?.id === id && editable(existing) && existing.updatedAt === loaded.updatedAt
        ? existing.document
        : ackEntry && ackEntry.updatedAt === loaded.updatedAt
          ? ackEntry.document
          : cachedEntry && editable(cachedEntry) && cachedEntry.updatedAt === loaded.updatedAt
            ? cachedEntry.document
            : undefined)
      : (cachedEntry && !draft && editable(loaded) && editable(cachedEntry)
        && typeof loaded.updatedAt === 'number' && cachedEntry.updatedAt === loaded.updatedAt
        ? cachedEntry.document
        : undefined);
    if (!draft && typeof loaded.updatedAt === 'number' && Number.isFinite(loaded.updatedAt)) {
      acknowledged.current.set(id, loaded.updatedAt);
      if (ackEntry && ackEntry.updatedAt !== loaded.updatedAt) acknowledgedDoc.current.delete(id);
    }
    if (preservedDoc !== undefined) {
      const merged: NoteRecord = { ...loaded, document: preservedDoc };
      cacheNote(merged);
      // A neighbor may have changed or been locked without touching this note's updatedAt.
      startTransition(() => setNote(merged));
      setLoading(false);
      return;
    }
    const projected = project(loaded, draft);
    cacheNote(projected);
    setNote(projected); setLoading(false);
  }, [cacheNote]);
  useEffect(() => {
    if (!id) return;
    return subscribeNoteEditorSettled(id, () => {
      const teardown = pendingGlobalTeardown.current;
      if (teardown && teardown.id === id && teardown.epoch === globalEvictEpoch.current) {
        const visible = noteRef.current;
        const cleanupSource = visible?.id === id && editable(visible) ? visible : null;
        if (cleanupSource && flushNoteEditorDrafts(id) === 'composing') return;
        pendingGlobalTeardown.current = null;
        noteRef.current = null;
        flushingForGlobalEvict.current = cleanupSource;
        try {
          flushSync(() => {
            setRevalidatingMask(false);
            setNote(null);
            setLoading(true);
          });
        } finally {
          flushingForGlobalEvict.current = null;
        }
        return;
      }
      const pending = deferredExternal.current;
      if (!pending || pending.id !== id || pending.seq !== loadSequence.current) return;
      deferredExternal.current = null;
      applyLoadedNote(id, pending.loaded);
    });
  }, [id, applyLoadedNote]);
  useEffect(() => {
    if (id && reloadingDiscard.current && reloadingDiscard.current.id === id && reloadingDiscard.current.owner === owner.current && reloadingDiscard.current.eviction === evictEpoch.current) {
      return;
    }
    if (reloadingDiscard.current && (reloadingDiscard.current.id !== id || reloadingDiscard.current.owner !== owner.current)) {
      reloadingDiscard.current = null;
    }
    if (!id) {
      loadSequence.current += 1;
      completedLoadKey.current = null;
      deferredExternal.current = null;
      setNote(null); setLoading(false); setError(null);
      return;
    }
    const loadKey = `${id}:${revision}:${reloadToken}:${storeEpoch.current}:${visibilityEpoch.current}:${evictEpoch.current}`;
    if (!active && !pendingGlobalTeardown.current) {
      loadSequence.current += 1;
      deferredExternal.current = null;
      if (noteRef.current?.id !== id) {
        completedLoadKey.current = null;
        setNote(null); setLoading(false); setError(null);
      }
      return;
    }
    if (completedLoadKey.current === loadKey && noteRef.current?.id === id && !pendingGlobalTeardown.current) {
      return;
    }
    const current = ++loadSequence.current;
    deferredExternal.current = null;
    const savedAtStart = saveGeneration.current.get(id) ?? 0;
    const isSwitching = noteRef.current?.id !== id;
    let loadingTimer: ReturnType<typeof setTimeout> | null = null;
    if (isSwitching) {
      // Never render an unverified cached body before note.get confirms existence and access.
      setNote(null);
      setLoading(false);
      loadingTimer = setTimeout(() => {
        if (loadSequence.current === current) setLoading(true);
      }, 80);
    }
    setError(null);
    void request('note.get', { id }).then((value) => {
      if (loadingTimer) { clearTimeout(loadingTimer); loadingTimer = null; }
      if (loadSequence.current !== current) return;
      const needsReveal = noteRef.current?.id !== id || pendingGlobalTeardown.current?.id === id;
      const saveAdvanced = (saveGeneration.current.get(id) ?? 0) !== savedAtStart;
      if (saveAdvanced && !needsReveal) { completedLoadKey.current = loadKey; setLoading(false); return; }
      const loaded = noteRecord(value);
      if (loaded.id !== id) throw new Error(isEnglishDocument() ? 'The note response did not match the current selection.' : '笔记响应与当前选择不一致。');
      const ack = acknowledged.current.get(id);
      if (saveAdvanced && editable(loaded) && ack !== undefined && (typeof loaded.updatedAt !== 'number' || loaded.updatedAt < ack)) {
        setReloadToken((next) => next + 1);
        return;
      }
      completedLoadKey.current = loadKey;
      applyLoadedNote(id, loaded);
    }).catch((failure: unknown) => {
      if (loadingTimer) { clearTimeout(loadingTimer); loadingTimer = null; }
      if (loadSequence.current === current) {
        const text = message(failure);
        const notFound = (failure instanceof WorkspaceRequestError && failure.code === 'not_found')
          || /not found|does not exist|不存在|找不到/i.test(text);
        if (notFound) {
          completedLoadKey.current = null;
          pendingGlobalTeardown.current = null;
          setRevalidatingMask(false);
          pendingDiscardReload.current.delete(id);
          noteCache.current.delete(id);
          drafts.current.delete(id);
          acknowledged.current.delete(id);
          acknowledgedDoc.current.delete(id);
          failed.current.delete(id);
          deferredExternal.current = null;
          setNote(null);
          setLoading(false); setError(text);
          return;
        }
        // A failed refresh must not unmount this note's live editor or media drafts.
        // New selections never borrow the previous note; valid lock/delete responses still replace it above.
        setNote((existing) => existing?.id === id ? existing : null);
        setLoading(false); setError(text);
      }
    });
    return () => {
      if (loadingTimer) clearTimeout(loadingTimer);
      loadSequence.current += 1;
    };
  }, [id, revision, reloadToken, active, applyLoadedNote]);
  useEffect(() => {
    const beforeUnload = (event: BeforeUnloadEvent) => {
      if (activeId.current) flushNoteEditorDrafts(activeId.current);
      if (drafts.current.size === 0) return;
      event.preventDefault(); event.returnValue = ''; void flush();
    };
    const flushEvent = () => { void flush(); };
    window.addEventListener('beforeunload', beforeUnload);
    window.addEventListener('blur', flushEvent);
    return () => {
      window.removeEventListener('beforeunload', beforeUnload);
      window.removeEventListener('blur', flushEvent);
      if (timer.current) clearTimeout(timer.current);
      void flush();
    };
  }, [flush]);
  useEffect(() => {
    const invalidate = (event: Event) => {
      const detail = (event as CustomEvent<NoteVisibilityInvalidation>).detail;
      if (detail?.noteIds) {
        const drop = new Set(detail.noteIds.map((key) => key.toLowerCase()));
        for (const key of detail.noteIds) useWorkspaceStore.getState().clearLiveNoteTitle(key);
        for (const cachedId of Array.from(noteCache.current.keys())) {
          if (drop.has(cachedId.toLowerCase())) noteCache.current.delete(cachedId);
        }
        for (const ackId of Array.from(acknowledgedDoc.current.keys())) {
          if (drop.has(ackId.toLowerCase())) acknowledgedDoc.current.delete(ackId);
        }
      } else {
        useWorkspaceStore.getState().clearLiveNoteTitle();
        noteCache.current.clear();
        acknowledgedDoc.current.clear();
      }
      const noteId = activeId.current;
      if (!noteId || !detail) return;
      const visible = noteRef.current;
      if (detail.noteIds) {
        if (!detail.noteIds.some((key) => key.toLowerCase() === noteId.toLowerCase())) return;
      } else if (visible?.id === noteId && !visible.isLocked) return;
      // Reject the old read and any late write projection before React can paint.
      visibilityEpoch.current += 1;
      loadSequence.current += 1;
      completedLoadKey.current = null;
      pendingGlobalTeardown.current = null;
      reloadingDiscard.current = null;
      deferredExternal.current = null;
      if (timer.current) { clearTimeout(timer.current); timer.current = null; }
      noteRef.current = null;
      const draft = drafts.current.get(noteId);
      if (draft) {
        draft.protected = true;
        if (!failed.current.has(noteId)) failed.current.set(noteId, { message: suspendedMessage(), conflict: false });
      }
      flushSync(() => {
        setRevalidatingMask(false);
        setNote(null); setError(null); setLoading(activeRef.current);
        const failure = failed.current.get(noteId);
        if (failure) { setSaveState('error'); setSaveError(failure.message); setSaveConflict(failure.conflict); }
        setReloadToken((value) => value + 1);
      });
    };
    const reset = () => {
      storeEpoch.current += 1;
      drain.current = null;
      noteRef.current = null;
      if (timer.current) { clearTimeout(timer.current); timer.current = null; }
      loadSequence.current += 1;
      completedLoadKey.current = null;
      pendingGlobalTeardown.current = null;
      setRevalidatingMask(false);
      reloadingDiscard.current = null;
      deferredExternal.current = null;
      pendingDiscardReload.current.clear();
      useWorkspaceStore.getState().clearLiveNoteTitle();
      drafts.current.clear(); noteCache.current.clear(); acknowledged.current.clear(); acknowledgedDoc.current.clear(); saveGeneration.current.clear(); failed.current.clear();
      setSaveConflict(false);
      setNote(null); setSaveError(null); setError(null); setSaveState('saved');
      setReloadToken((value) => value + 1);
    };
    const deleteMapKeys = <T,>(map: Map<string, T>, targets: Set<string> | null) => {
      if (!targets) { map.clear(); return; }
      for (const key of Array.from(map.keys())) {
        if (targets.has(key.toLowerCase())) map.delete(key);
      }
    };
    const deleteSetKeys = (set: Set<string>, targets: Set<string> | null) => {
      if (!targets) { set.clear(); return; }
      for (const key of Array.from(set.values())) {
        if (targets.has(key.toLowerCase())) set.delete(key);
      }
    };
    const evict = (event: Event) => {
      const detail = (event as CustomEvent<{ id?: string; ids?: string[]; permanent?: boolean } | undefined>).detail;
      let targets: Set<string> | null;
      if (Array.isArray(detail?.ids)) {
        targets = new Set(detail.ids.filter((entry): entry is string => typeof entry === 'string' && entry.length > 0).map((entry) => entry.toLowerCase()));
        if (targets.size === 0) return;
      } else if (typeof detail?.id === 'string' && detail.id) {
        targets = new Set([detail.id.toLowerCase()]);
      } else {
        targets = null;
      }
      const permanent = detail?.permanent !== false;
      deleteMapKeys(noteCache.current, targets);
      if (permanent) {
        if (targets) {
          deleteSetKeys(pendingDiscardReload.current, targets);
          deleteMapKeys(drafts.current, targets);
          deleteMapKeys(acknowledged.current, targets);
          deleteMapKeys(acknowledgedDoc.current, targets);
          deleteMapKeys(failed.current, targets);
          deleteMapKeys(saveGeneration.current, targets);
        } else {
          pendingDiscardReload.current.clear();
        }
        if (deferredExternal.current && (!targets || targets.has(deferredExternal.current.id.toLowerCase()))) {
          deferredExternal.current = null;
        }
      }
      const noteId = activeId.current;
      if (!noteId || (targets && !targets.has(noteId.toLowerCase()))) return;
      evictEpoch.current += 1;
      loadSequence.current += 1;
      completedLoadKey.current = null;
      reloadingDiscard.current = null;
      deferredExternal.current = null;
      if (permanent) {
        if (targets) {
          visibilityEpoch.current += 1;
          pendingGlobalTeardown.current = null;
          if (timer.current) { clearTimeout(timer.current); timer.current = null; }
          noteRef.current = null;
          flushSync(() => {
            setRevalidatingMask(false);
            setNote(null);
            setError(null);
            setLoading(activeRef.current);
            setSaveConflict(false);
            setSaveError(null);
            setSaveState(drafts.current.size ? 'pending' : 'saved');
            setReloadToken((value) => value + 1);
          });
          return;
        }
        // Unscoped global eviction fallback: advance globalEvictEpoch (keeping in-flight CAS
        // acknowledgements intact), mask immediately without aborting active IME composition,
        // and preserve any pending debounced edit until revalidation note.get completes.
        const nextGlobalEpoch = ++globalEvictEpoch.current;
        const visible = noteRef.current;
        const cleanupSource = visible?.id === noteId && editable(visible) ? visible : null;
        const probeState = cleanupSource ? flushNoteEditorDrafts(noteId) : 'clean';
        if (probeState === 'composing') {
          pendingGlobalTeardown.current = { id: noteId, epoch: nextGlobalEpoch };
          flushSync(() => {
            setRevalidatingMask(true);
            setError(null);
            setReloadToken((value) => value + 1);
          });
          return;
        }
        pendingGlobalTeardown.current = null;
        noteRef.current = null;
        flushingForGlobalEvict.current = cleanupSource;
        try {
          flushSync(() => {
            setRevalidatingMask(false);
            setNote(null);
            setError(null);
            setLoading(activeRef.current);
            setReloadToken((value) => value + 1);
          });
        } finally {
          flushingForGlobalEvict.current = null;
        }
        return;
      }
      setReloadToken((value) => value + 1);
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:note-evict-cache', evict);
    window.addEventListener('aexus:store-replaced', reset);
    return () => {
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:note-evict-cache', evict);
      window.removeEventListener('aexus:store-replaced', reset);
    };
  }, []);
  const discardDraft = async () => {
    const noteId = activeId.current;
    if (!noteId || reloadingDiscard.current) return;
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    // Preserve any settled debounced editor edits inside drafts.current in case note.get fails.
    flushNoteEditorDrafts(noteId);
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    const instance = owner.current;
    const workspace = storeEpoch.current;
    const visibility = visibilityEpoch.current;
    const eviction = evictEpoch.current;
    const startRevision = revisionRef.current;
    const sameDiscard = () => owner.current === instance && storeEpoch.current === workspace
      && visibilityEpoch.current === visibility && evictEpoch.current === eviction && activeId.current === noteId;
    reloadingDiscard.current = { id: noteId, owner: instance, eviction };
    try {
      if (drain.current) await drain.current;
      if (!sameDiscard()) return;
      const requestSeq = ++loadSequence.current;
      const value = await request('note.get', { id: noteId });
      if (!sameDiscard()) return;
      const loaded = noteRecord(value);
      const english = isEnglishDocument();
      if (loaded.id !== noteId) throw new Error(english ? 'The note response does not match the current selection.' : '笔记响应与当前选择不一致。');
      if (editable(loaded) && (typeof loaded.updatedAt !== 'number' || !Number.isFinite(loaded.updatedAt))) {
        throw new Error(english ? 'The note response is missing a valid version; your draft was kept.' : '笔记响应缺少有效版本，草稿已保留。');
      }
      loadSequence.current = Math.max(loadSequence.current, requestSeq) + 1;
      completedLoadKey.current = null;
      noteCache.current.delete(noteId);
      useWorkspaceStore.getState().clearLiveNoteTitle(noteId);
      drafts.current.delete(noteId);
      acknowledged.current.delete(noteId);
      acknowledgedDoc.current.delete(noteId);
      failed.current.delete(noteId);
      deferredExternal.current = null;
      pendingDiscardReload.current.add(noteId);
      flushSync(() => {
        setSaveConflict(false);
        setSaveError(null);
        setError(null);
        setSaveState(drafts.current.size ? 'pending' : 'saved');
        applyLoadedNote(noteId, loaded);
      });
      await new Promise<void>((resolve) => { setTimeout(resolve, 0); });
    } finally {
      if (reloadingDiscard.current?.owner === instance && reloadingDiscard.current.id === noteId && reloadingDiscard.current.eviction === eviction) {
        reloadingDiscard.current = null;
      }
    }
    if (revisionRef.current !== startRevision && sameDiscard()) {
      setReloadToken((value) => value + 1);
    }
  };
  const saveDraftAsNew = async (): Promise<string> => {
    const english = isEnglishDocument();
    const current = noteRef.current;
    if (!current || current.isLocked) throw new Error(english ? 'Locked notes cannot be saved as an unencrypted copy.' : '锁定笔记不能复制为未加密笔记。');
    const draft = drafts.current.get(current.id);
    if (!draft) throw new Error(english ? 'No pending draft to save.' : '没有待保存的草稿。');
    if (draft.protected) throw new Error(suspendedMessage());
    const workspace = storeEpoch.current;
    const saved = noteRecord(await request('note.create', { document: draft.document, folderId: current.folderId }));
    if (storeEpoch.current !== workspace) throw new Error(english ? 'The workspace was replaced.' : '工作区已更换。');
    if (drafts.current.get(current.id)?.version === draft.version) { drafts.current.delete(current.id); failed.current.delete(current.id); setSaveConflict(false); }
    setSaveError(null); setSaveState(drafts.current.size ? 'pending' : 'saved'); savedCallback.current();
    return saved.id;
  };
  const retrySave = () => {
    const noteId = activeId.current;
    const current = noteRef.current;
    if (!noteId || !current || current.id !== noteId || !editable(current)) return Promise.resolve(false);
    if (drafts.current.get(noteId)?.protected && !current.isLocked) return Promise.resolve(false);
    if (!failed.current.get(noteId)?.conflict) failed.current.delete(noteId);
    return flush();
  };
  return { note: note?.id === id ? note : null, setNote, loading, revalidatingMask, error, saveError, saveConflict, saveState, updateDocument, recoverAccess, flush, hasPending, retrySave, discardDraft, saveDraftAsNew, reload: () => setReloadToken((value) => value + 1) };
}
