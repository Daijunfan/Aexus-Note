import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { recoverLockedNoteSession } from '../../store';
import type { DraftRecoveryCredential } from '../../store';
import { flushSync } from 'react-dom';
import { request, WorkspaceRequestError } from '../../api';
import type { NoteVisibilityInvalidation } from '../../api';
import { message, noteRecord } from '../common/models';
import type { NoteRecord } from '../common/models';

export type RecoverAccess = (id: string, credential: DraftRecoveryCredential) => Promise<void> | null;
interface Draft { document: unknown; version: number; expectedUpdatedAt?: number; protected: boolean; }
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
const suspendedMessage = () => document.documentElement.lang.startsWith('en')
  ? 'Access changed. Your draft is still here. Unlock the note and retry the save.'
  : '访问权限已变化，草稿已保留。请解锁笔记后重试保存。';
export function useNoteSession(id: string | null, revision: number, onSaved: () => void) {
  const [note, setNote] = useState<NoteRecord | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saveConflict, setSaveConflict] = useState(false);
  const failed = useRef(new Map<string, { message: string; conflict: boolean }>());
  const [saveState, setSaveState] = useState<'saved' | 'pending' | 'saving' | 'error'>('saved');
  const drafts = useRef(new Map<string, Draft>());
  const acknowledged = useRef(new Map<string, number>());
  const saveGeneration = useRef(new Map<string, number>());
  const noteRef = useRef(note); noteRef.current = note;
  const activeId = useRef(id); activeId.current = id;
  const loadSequence = useRef(0);
  const storeEpoch = useRef(0);
  const visibilityEpoch = useRef(0);
  const editVersion = useRef(0);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const drain = useRef<Promise<boolean> | null>(null);
  const savedCallback = useRef(onSaved); savedCallback.current = onSaved;
  const [reloadToken, setReloadToken] = useState(0);
  const owner = useRef<symbol | null>(null);
  useLayoutEffect(() => {
    owner.current = Symbol();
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
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    if (drain.current) return drain.current;
    if (drafts.current.size === 0) return Promise.resolve(true);
    const workspace = storeEpoch.current;
    const visibility = visibilityEpoch.current;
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
          if (expectedUpdatedAt === undefined || !Number.isFinite(expectedUpdatedAt)) throw new Error('缺少笔记版本信息，草稿已保留。请重新载入后继续。');
          const saved = noteRecord(await request('note.update', { id: noteId, document: draft.document, expectedUpdatedAt }));
          if (storeEpoch.current !== workspace || visibilityEpoch.current !== visibility) return false;
          if (saved.id !== noteId || typeof saved.updatedAt !== 'number' || !Number.isFinite(saved.updatedAt)) throw new Error('保存响应缺少有效版本，草稿已保留。');
          acknowledged.current.set(noteId, saved.updatedAt);
          saveGeneration.current.set(noteId, (saveGeneration.current.get(noteId) ?? 0) + 1);
          if (drafts.current.get(noteId)?.version === draft.version) drafts.current.delete(noteId);
          const latest = drafts.current.get(noteId);
          if (latest && typeof saved.updatedAt === 'number') latest.expectedUpdatedAt = saved.updatedAt;
          if (activeId.current === noteId) setNote(project(saved, latest));
        } catch (failure) {
          if (storeEpoch.current !== workspace || visibilityEpoch.current !== visibility) return false;
          const conflict = failure instanceof WorkspaceRequestError && failure.code === 'conflict';
          failed.current.set(noteId, { message: message(failure), conflict });
          setSaveState('error'); setSaveError(message(failure)); setSaveConflict(conflict); return false;
        }
      }
      setSaveState('saved');
      savedCallback.current();
      return true;
    };
    const promise = work().finally(() => { if (drain.current === promise) drain.current = null; });
    drain.current = promise;
    return promise;
  }, []);
  const updateDocument = useCallback((document: unknown) => {
    const noteId = activeId.current;
    const source = noteRef.current;
    if (!noteId || !source || source.id !== noteId || !editable(source)) return;
    const previous = drafts.current.get(noteId);
    if (previous?.protected && !source.isLocked) return;
    drafts.current.set(noteId, { document, version: ++editVersion.current, protected: source.isLocked, expectedUpdatedAt: previous?.expectedUpdatedAt ?? acknowledged.current.get(noteId) });
    setNote((current) => current?.id === noteId && editable(current) ? { ...current, document } : current);
    if (timer.current) clearTimeout(timer.current);
    if (failed.current.has(noteId)) return;
    setSaveState('pending'); setSaveError(null); setSaveConflict(false);
    timer.current = setTimeout(() => { void flush(); }, 350);
  }, [flush]);
  useEffect(() => {
    const current = ++loadSequence.current;
    if (!id) { setNote(null); setLoading(false); setError(null); return; }
    const savedAtStart = saveGeneration.current.get(id) ?? 0;
    setLoading(true); setError(null);
    void request('note.get', { id }).then((value) => {
      if (loadSequence.current !== current) return;
      if ((saveGeneration.current.get(id) ?? 0) !== savedAtStart) { setLoading(false); return; }
      const loaded = noteRecord(value);
      if (loaded.id !== id) throw new Error('笔记响应与当前选择不一致。');
      const draft = drafts.current.get(id);
      if (!draft && typeof loaded.updatedAt === 'number' && Number.isFinite(loaded.updatedAt)) acknowledged.current.set(id, loaded.updatedAt);
      setNote(project(loaded, draft)); setLoading(false);
    }).catch((failure: unknown) => {
      if (loadSequence.current === current) {
        // A failed refresh must not unmount this note's live editor or media drafts.
        // New selections never borrow the previous note; valid lock/delete responses still replace it above.
        setNote((existing) => existing?.id === id ? existing : null);
        setLoading(false); setError(message(failure));
      }
    });
    return () => { loadSequence.current += 1; };
  }, [id, revision, reloadToken]);
  useEffect(() => {
    const beforeUnload = (event: BeforeUnloadEvent) => {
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
      const noteId = activeId.current;
      if (!noteId || !detail) return;
      const visible = noteRef.current;
      if (detail.noteIds) {
        if (!detail.noteIds.some((key) => key.toLowerCase() === noteId.toLowerCase())) return;
      } else if (visible?.id === noteId && !visible.isLocked) return;
      // Reject the old read and any late write projection before React can paint.
      visibilityEpoch.current += 1;
      loadSequence.current += 1;
      if (timer.current) { clearTimeout(timer.current); timer.current = null; }
      noteRef.current = null;
      const draft = drafts.current.get(noteId);
      if (draft) {
        draft.protected = true;
        if (!failed.current.has(noteId)) failed.current.set(noteId, { message: suspendedMessage(), conflict: false });
      }
      flushSync(() => {
        setNote(null); setError(null); setLoading(true);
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
      drafts.current.clear(); acknowledged.current.clear(); saveGeneration.current.clear(); failed.current.clear();
      setSaveConflict(false);
      setNote(null); setSaveError(null); setError(null); setSaveState('saved');
      setReloadToken((value) => value + 1);
    };
    window.addEventListener('aexus:note-visibility-invalidated', invalidate);
    window.addEventListener('aexus:store-replaced', reset);
    return () => {
      window.removeEventListener('aexus:note-visibility-invalidated', invalidate);
      window.removeEventListener('aexus:store-replaced', reset);
    };
  }, []);
  const discardDraft = async () => {
    const noteId = activeId.current;
    if (timer.current) { clearTimeout(timer.current); timer.current = null; }
    const workspace = storeEpoch.current;
    if (drain.current) await drain.current;
    if (storeEpoch.current !== workspace || activeId.current !== noteId) return;
    if (noteId) { drafts.current.delete(noteId); acknowledged.current.delete(noteId); failed.current.delete(noteId); }
    setSaveConflict(false);
    setSaveError(null); setSaveState(drafts.current.size ? 'pending' : 'saved');
    setReloadToken((value) => value + 1);
  };
  const saveDraftAsNew = async (): Promise<string> => {
    const current = noteRef.current;
    if (!current || current.isLocked) throw new Error('锁定笔记不能复制为未加密笔记。');
    const draft = drafts.current.get(current.id);
    if (!draft) throw new Error('没有待保存的草稿。');
    if (draft.protected) throw new Error(suspendedMessage());
    const workspace = storeEpoch.current;
    const saved = noteRecord(await request('note.create', { document: draft.document, folderId: current.folderId }));
    if (storeEpoch.current !== workspace) throw new Error('工作区已更换。');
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
  return { note: note?.id === id ? note : null, setNote, loading, error, saveError, saveConflict, saveState, updateDocument, recoverAccess, flush, retrySave, discardDraft, saveDraftAsNew, reload: () => setReloadToken((value) => value + 1) };
}
