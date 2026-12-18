import { useCallback, useEffect, useRef, useState } from 'react';
import { errorText, mapApi } from './mapApi';
import type { MapPatch } from './mapApi';
import { isEnglishDocument } from '../common/useLanguage';
import { readEntityConflict } from './conflicts';
import type { EntityConflict } from './conflicts';
import { snapshotMap } from './mapRecovery';
import type { MapSnapshot } from './mapRecovery';
import { registerWorkspaceFlush } from '../../store/transitions';
import { useWorkspaceStore } from '../../store/workspace';
import type { DetachedNote, MapDocument } from './types';
import { getTopicBinding, walkTopics } from './mindmapTypes';
import { subscribeMapStore, useMapStoreLease } from './storeLifetime';
import { mapVisibility, useMapVisibility } from './mapVisibility';

interface History { undo: MapSnapshot[]; redo: MapSnapshot[] }
const detachedIds = (map: MapDocument): Set<string> => {
  const ids = new Set(map.nodes.flatMap(node =>
    node.noteBinding.kind === 'detachedMapNote' ? [node.noteBinding.mapNoteId] : []));
  const collect = (topic: Parameters<typeof getTopicBinding>[0]) => {
    const b = getTopicBinding(topic);
    if (b.kind === 'detachedMapNote') ids.add(b.mapNoteId);
  };
  if (map.mindmap?.root) walkTopics(map.mindmap.root, collect);
  for (const floating of map.mindmap?.floating ?? []) walkTopics(floating, collect);
  return ids;
};
function changedFields(before: MapDocument, next: MapDocument): MapPatch {
  return {
    ...(before.title !== next.title ? { title: next.title } : {}),
    ...(before.folderId !== next.folderId ? { folderId: next.folderId } : {}),
    ...(before.parentMapId !== next.parentMapId ? { parentMapId: next.parentMapId } : {}),
    ...(before.mapKind !== next.mapKind ? { mapKind: next.mapKind } : {}),
    ...(before.nodes !== next.nodes ? { nodes: next.nodes } : {}),
    ...(before.edges !== next.edges ? { edges: next.edges } : {}),
    ...(before.mindmap !== next.mindmap ? { mindmap: next.mindmap } : {}),
    ...(before.sortOrder !== next.sortOrder ? { sortOrder: next.sortOrder } : {}),
  };
}
export function useMapDocument(id: string | null, revision: number) {
  const store = useMapStoreLease();
  const visibility = useMapVisibility();
  const [verified, setVerified] = useState<{ id: string; visibility: number } | null>(null);
  const checkingVisibility = visibility > 0 && Boolean(id) && (verified?.id !== id || verified?.visibility !== visibility);
  const [map, setMap] = useState<MapDocument | null>(null);
  const [notes, setNotes] = useState<DetachedNote[]>([]);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [recovery, setRecovery] = useState<MapSnapshot | null>(null);
  const [conflict, setConflict] = useState<EntityConflict | null>(null);
  const [, setHistoryVersion] = useState(0);
  const mapRef = useRef<MapDocument | null>(null);
  const notesRef = useRef<DetachedNote[]>([]);
  const acknowledged = useRef(new Map<string, MapDocument>());
  const history = useRef(new Map<string, History>());
  const retiredByMap = useRef(new Map<string, Set<string>>());
  const currentId = useRef(id);
  const tail = useRef<Promise<unknown>>(Promise.resolve());
  const inFlightWrites = useRef(0);
  const failure = useRef<unknown>(null);
  const failedTokens = useRef(new Map<string, number>());
  const version = useRef(0);
  const epoch = useRef(0);
  const mounted = useRef(true);
  currentId.current = id;

  useEffect(() => {
    mounted.current = true;
    const reset = () => {
      epoch.current += 1; version.current += 1; currentId.current = null;
      mapRef.current = null; notesRef.current = []; acknowledged.current.clear(); history.current.clear();
      retiredByMap.current.clear(); failedTokens.current.clear(); failure.current = null; tail.current = Promise.resolve(); inFlightWrites.current = 0;
      setVerified(null); setMap(null); setNotes([]); setRecovery(null); setConflict(null); setError(null); setLoading(false); setSaving(false);
    };
    const unsubscribe = subscribeMapStore(reset);
    const unregister = registerWorkspaceFlush(() => {
      if (!store.current()) return;
      if (inFlightWrites.current === 0) {
        if (failure.current) throw failure.current;
        return;
      }
      return tail.current.then(() => {
        if (store.current() && failure.current) throw failure.current;
      });
    });
    return () => { mounted.current = false; unregister(); unsubscribe(); if (!store.current()) reset(); };
  }, [store, setRecovery]);
  const isMapActive = useWorkspaceStore(state => state.section === 'map');
  const dirtyRef = useRef(true);
  const lastLoadKeyRef = useRef('');
  useEffect(() => {
    const loadKey = `${id ?? ''}:${revision}:${visibility}`;
    const prevParts = lastLoadKeyRef.current.split(':');
    const visibilityChanged = prevParts.length === 3 && prevParts[2] !== String(visibility);
    if (lastLoadKeyRef.current !== loadKey) {
      lastLoadKeyRef.current = loadKey;
      dirtyRef.current = true;
    }
    let active = true;
    if (!id) { dirtyRef.current = false; mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setLoading(false); return; }
    const changedMap = mapRef.current?.id !== id;
    if (visibilityChanged && !isMapActive) {
      // Keep hidden visibility-invalidated projections empty and unverified until reactivated.
      mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setVerified(null); setLoading(false);
      return;
    }
    if (!isMapActive && !changedMap) return;
    if (!isMapActive && changedMap) {
      mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setLoading(false);
      return;
    }
    if (!dirtyRef.current && !changedMap) return;
    if (changedMap) { mapRef.current = null; setMap(null); notesRef.current = []; setNotes([]); }
    setLoading(changedMap);
    const requestedVersion = version.current;
    void tail.current.then(() => {
      store.assert();
      if (visibility !== mapVisibility()) return null;
      // A conflict must not prevent a fresh security projection or silently rebase its draft.
      if (!checkingVisibility && !changedMap && failure.current) throw failure.current;
      return mapApi.get(id).then(async nextMap => [nextMap, await mapApi.referencedDetached(nextMap)] as const);
    }).then(result => {
      if (!result || !active || !store.current() || visibility !== mapVisibility() || currentId.current !== id) return;
      const [nextMap, nextNotes] = result;
      dirtyRef.current = false;
      setVerified({ id, visibility });
      if (requestedVersion !== version.current || (!changedMap && failure.current)) return;
      const priorAck = acknowledged.current.get(nextMap.id);
      if (priorAck && priorAck.updatedAt !== nextMap.updatedAt) {
        const stack = history.current.get(nextMap.id);
        if (stack) {
          const sameGraph = JSON.stringify(priorAck.nodes) === JSON.stringify(nextMap.nodes)
            && JSON.stringify(priorAck.edges) === JSON.stringify(nextMap.edges)
            && JSON.stringify(priorAck.mindmap ?? null) === JSON.stringify(nextMap.mindmap ?? null);
          if (sameGraph) {
            const rebase = (entry: MapSnapshot): MapSnapshot => ({
              ...entry,
              map: {
                ...entry.map,
                title: nextMap.title,
                folderId: nextMap.folderId,
                parentMapId: nextMap.parentMapId ?? null,
                sortOrder: nextMap.sortOrder,
              },
            });
            stack.undo = stack.undo.map(rebase);
            stack.redo = stack.redo.map(rebase);
          } else {
            history.current.delete(nextMap.id);
            setHistoryVersion(value => value + 1);
          }
        }
      }
      acknowledged.current.set(nextMap.id, nextMap);
      mapRef.current = nextMap; notesRef.current = nextNotes;
      setMap(nextMap); setNotes(nextNotes); setError(null);
    }).catch((cause: unknown) => { if (active && store.current() && visibility === mapVisibility()) setError(errorText(cause)); })
      .finally(() => { if (active && store.current() && visibility === mapVisibility()) setLoading(false); });
    return () => { active = false; };
  }, [id, revision, visibility, isMapActive, checkingVisibility, store]);

  const registerDetached = useCallback((note: DetachedNote) => {
    if (!store.current()) return;
    const next = [...notesRef.current.filter(item => item.id !== note.id), note];
    notesRef.current = next; setNotes(next);
  }, []);
  const persist = useCallback((next: MapDocument, before: MapDocument, restore: DetachedNote[] = [], retrying = false, baselineToken?: number): Promise<void> => {
    const writeVersion = ++version.current, writeEpoch = epoch.current;
    const patch = changedFields(before, next);
    setSaving(true);
    if (!failure.current) setError(null);
    const writeEpochCounted = writeEpoch;
    inFlightWrites.current += 1;
    const task = tail.current.then(async () => {
      store.assert();
      if (writeEpoch !== epoch.current) return;
      if (retrying) failure.current = null;
      if (failure.current) throw failure.current;
      const latest = acknowledged.current.get(next.id);
      if (!latest) throw new Error(isEnglishDocument() ? 'Reload the map before editing.' : '请先重新载入图谱后再编辑。');
      if (restore.length > 0) {
        const beforeIds = detachedIds(before), needed = detachedIds(next);
        for (const note of restore) {
          if (needed.has(note.id) && !beforeIds.has(note.id)) {
            const live = await mapApi.detachedNote(note.id);
            registerDetached(await mapApi.restoreDetached(live.id, live.updatedAt));
          }
        }
      }
      const expectedUpdatedAt = baselineToken ?? latest.updatedAt;
      failedTokens.current.set(next.id, expectedUpdatedAt);
      const saved = await mapApi.patch(next.id, patch, expectedUpdatedAt);
      acknowledged.current.set(saved.id, saved);
      const oldIds = detachedIds(before), newIds = detachedIds(next);
      const retired = retiredByMap.current.get(next.id) ?? new Set<string>();
      oldIds.forEach(noteId => { if (!newIds.has(noteId)) retired.add(noteId); });
      newIds.forEach(noteId => retired.delete(noteId));
      retiredByMap.current.set(next.id, retired);
      if (retired.size > 0) {
        const existing = new Map((await mapApi.detachedNotes(next.id)).map(note => [note.id, note]));
        for (const noteId of retired) {
          const note = existing.get(noteId) ?? await mapApi.detachedNote(noteId).catch(() => null);
          if (note) await mapApi.retainDetached(noteId, note.updatedAt);
          retired.delete(noteId);
        }
      }
      failure.current = null;
      if (mounted.current && currentId.current === next.id && version.current === writeVersion) {
        mapRef.current = saved; setMap(saved); setError(null); setConflict(null);
        if (retrying) setRecovery(null);
      }
    });
    tail.current = task.catch(() => undefined).finally(() => {
      if (writeEpochCounted === epoch.current) inFlightWrites.current = Math.max(0, inFlightWrites.current - 1);
    });
    return task.catch((cause: unknown) => {
      if (!store.current()) throw cause;
      if (writeEpoch !== epoch.current) return;
      failure.current = cause;
      if (mounted.current && currentId.current === next.id) {
        setError(errorText(cause)); setConflict(readEntityConflict(cause));
        setRecovery(snapshotMap(mapRef.current ?? next, notesRef.current));
      }
      throw cause;
    }).finally(() => { if (mounted.current && store.current() && version.current === writeVersion) setSaving(false); });
  }, []);

  const replace = useCallback((next: MapDocument, recordHistory = true, baselineToken?: number): Promise<void> => {
    store.assert();
    const before = mapRef.current;
    if (!before || before.id !== next.id) return Promise.reject(new Error(isEnglishDocument() ? 'Map changed while editing.' : '编辑期间图谱已切换。'));
    if (next === before) return Promise.resolve();
    if (recordHistory) {
      const stack = history.current.get(next.id) ?? { undo: [], redo: [] };
      stack.undo = [...stack.undo, snapshotMap(before, notesRef.current)].slice(-40); stack.redo = [];
      history.current.set(next.id, stack); setHistoryVersion(value => value + 1);
    }
    mapRef.current = next; setMap(next);
    return persist(next, before, [], false, baselineToken);
  }, [persist]);
  const mutate = useCallback((transform: (current: MapDocument) => MapDocument): Promise<void> => {
    if (!mapRef.current) return Promise.reject(new Error(isEnglishDocument() ? 'No map selected.' : '未选中图谱。'));
    return replace(transform(mapRef.current));
  }, [replace]);
  const travel = useCallback((direction: 'undo' | 'redo'): Promise<void> => {
    const before = mapRef.current;
    if (!before) return Promise.resolve();
    const stack = history.current.get(before.id), restore = stack?.[direction].pop();
    if (!stack || !restore) return Promise.resolve();
    stack[direction === 'undo' ? 'redo' : 'undo'].push(snapshotMap(before, notesRef.current));
    const currentNotes = new Map(notesRef.current.map(note => [note.id, note]));
    restore.notes.forEach(note => { if (!currentNotes.has(note.id)) currentNotes.set(note.id, note); });
    notesRef.current = [...currentNotes.values()]; setNotes(notesRef.current);
    mapRef.current = restore.map; setMap(restore.map); setHistoryVersion(value => value + 1);
    return persist(restore.map, before, restore.notes);
  }, [persist]);
  const retry = useCallback((): Promise<void> => {
    const current = mapRef.current;
    const latest = current ? acknowledged.current.get(current.id) : null;
    const rejected = readEntityConflict(failure.current);
    const baseline = current && rejected && (!rejected.entity || rejected.entity === 'topology') ? failedTokens.current.get(current.id) : undefined;
    return current && latest ? persist(current, latest, notesRef.current, true, baseline) : Promise.resolve();
  }, [persist]);
  const reload = useCallback(async (): Promise<void> => {
    const current = mapRef.current;
    if (!current) return;
    const startedAt = mapVisibility();
    const isCurrent = () => store.current() && currentId.current === current.id && startedAt === mapVisibility();
    setLoading(true);
    await tail.current;
    if (!isCurrent()) return;
    setRecovery(snapshotMap(mapRef.current ?? current, notesRef.current));
    try {
      const latest = await mapApi.get(current.id), latestNotes = await mapApi.referencedDetached(latest);
      if (!isCurrent()) return;
      epoch.current += 1; version.current += 1; failure.current = null;
      acknowledged.current.set(latest.id, latest); history.current.delete(latest.id);
      mapRef.current = latest; notesRef.current = latestNotes;
      setMap(latest); setNotes(latestNotes); setError(null); setConflict(null);
    } catch (cause) { if (isCurrent()) { setError(errorText(cause)); throw cause; } }
    finally { if (isCurrent()) setLoading(false); }
  }, []);
  const clearRecovered = useCallback(() => {
    epoch.current += 1; failure.current = null; setRecovery(null); setError(null); setConflict(null);
  }, []);
  const stack = map ? history.current.get(map.id) : undefined;
  return { map, notes, loading, checkingVisibility, saving, error, conflict, recovery, mutate, replace, retry, reload, clearRecovered, registerDetached,
    canUndo: Boolean(stack?.undo.length), canRedo: Boolean(stack?.redo.length),
    undo: () => travel('undo'), redo: () => travel('redo'), current: () => mapRef.current };
}
