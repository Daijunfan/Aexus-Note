import { useCallback, useEffect, useRef, useState } from 'react';
import { isTauri } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import type { NativeCloseRequest } from '../../api/native-close';
import { detachedIds, errorText, mapApi } from './mapApi';
import type { MapPatch } from './mapApi';
import { isEnglishDocument } from '../common/useLanguage';
import { readEntityConflict } from './conflicts';
import type { EntityConflict } from './conflicts';
import { snapshotMap } from './mapRecovery';
import type { MapSnapshot } from './mapRecovery';
import { registerWorkspaceFlush } from '../../store/transitions';
import { useWorkspaceStore } from '../../store/workspace';
import { getTopicBinding, walkTopics, type MindTopic } from './mindmapTypes';
import type { DetachedNote, MapDocument } from './types';
import { subscribeMapStore, trackMapOperation, useMapStoreLease } from './storeLifetime';
import { mapVisibility, useMapVisibility } from './mapVisibility';

const EMPTY_UNLOCKED_TITLES: ReadonlyMap<string, string> = new Map();

function extractUnlockedNoteTitles(doc: MapDocument): ReadonlyMap<string, string> {
  const titles = new Map<string, string>();
  const isLive = (title: string | null | undefined, isRedacted: boolean | undefined) =>
    !isRedacted && Boolean(title) && title !== 'Locked Note' && title !== '已锁定笔记';
  for (const node of doc.nodes) {
    if (node.noteBinding.kind === 'linkedNote' && isLive(node.title, node.isRedacted)) {
      titles.set(node.noteBinding.noteId.toUpperCase(), node.title);
    }
  }
  const collectTopic = (topic: MindTopic) => {
    const binding = getTopicBinding(topic);
    if (binding.kind === 'linkedNote' && isLive(topic.title, topic.isRedacted)) {
      titles.set(binding.noteId.toUpperCase(), topic.title);
    }
  };
  if (doc.mindmap?.root) walkTopics(doc.mindmap.root, collectTopic);
  if (doc.mindmap?.floating) {
    for (const floating of doc.mindmap.floating) walkTopics(floating, collectTopic);
  }
  return titles.size > 0 ? titles : EMPTY_UNLOCKED_TITLES;
}

interface History { undo: MapSnapshot[]; redo: MapSnapshot[] }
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
  const [unlockedNoteTitles, setUnlockedNoteTitles] = useState<ReadonlyMap<string, string>>(EMPTY_UNLOCKED_TITLES);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [recovery, setRecoveryState] = useState<MapSnapshot | null>(null);
  const recoveryRef = useRef<MapSnapshot | null>(null);
  const setRecovery = useCallback((next: MapSnapshot | null) => {
    recoveryRef.current = next;
    setRecoveryState(next);
  }, []);
  const [conflict, setConflict] = useState<EntityConflict | null>(null);
  const [, setHistoryVersion] = useState(0);
  const mapRef = useRef<MapDocument | null>(null);
  const notesRef = useRef<DetachedNote[]>([]);
  const acknowledged = useRef(new Map<string, MapDocument>());
  const history = useRef(new Map<string, History>());
  const pruned = useRef(new Set<string>());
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
      pruned.current.clear(); failedTokens.current.clear(); failure.current = null; tail.current = Promise.resolve(); inFlightWrites.current = 0;
      setVerified(null); setMap(null); setNotes([]); setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES); setRecovery(null); setConflict(null); setError(null); setLoading(false); setSaving(false);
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
  const releaseHistory = useCallback((mapId: string) => {
    if (history.current.delete(mapId) && mounted.current) setHistoryVersion(value => value + 1);
    // Serialize pruning after any pending delete/undo. Never operate on a replacement store.
    const cleanup = tail.current.then(async () => {
      if (store.current()) await mapApi.pruneDetached(mapId);
    });
    tail.current = trackMapOperation(cleanup).catch(cause => {
      if (mounted.current && store.current()) setError(errorText(cause));
    });
    return cleanup;
  }, [store]);
  useEffect(() => {
    if (!id) return;
    const release = () => {
      if (store.current() && acknowledged.current.has(id)) return releaseHistory(id);
    };
    // Complete cleanup inside the native close barrier, after editor and metadata writes.
    let closing = false;
    const listener = isTauri() && listen<NativeCloseRequest>('aexus://close-requested', ({ payload }) => {
      closing = ['close', 'quit', 'replace'].includes(payload.action);
    });
    const unregister = registerWorkspaceFlush(() => {
      if (!closing) return;
      closing = false;
      return release();
    }, { priority: 200 });
    window.addEventListener('pagehide', release);
    return () => {
      window.removeEventListener('pagehide', release);
      unregister();
      if (listener) void listener.then(stop => stop()).catch(cause => console.warn(errorText(cause)));
      release();
    };
  }, [id, releaseHistory]);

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
    if (!id) { dirtyRef.current = false; mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES); setLoading(false); return; }
    const changedMap = mapRef.current?.id !== id;
    if (visibilityChanged) setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES);
    if (visibilityChanged && !isMapActive) {
      // Keep hidden visibility-invalidated projections empty and unverified until reactivated.
      mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES); setVerified(null); setLoading(false);
      return;
    }
    if (!isMapActive && !changedMap) return;
    if (!isMapActive && changedMap) {
      mapRef.current = null; notesRef.current = []; setMap(null); setNotes([]); setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES); setLoading(false);
      return;
    }
    if (!dirtyRef.current && !changedMap) return;
    if (changedMap) { mapRef.current = null; setMap(null); notesRef.current = []; setNotes([]); setUnlockedNoteTitles(EMPTY_UNLOCKED_TITLES); }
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
      setUnlockedNoteTitles(extractUnlockedNoteTitles(nextMap));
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
            releaseHistory(nextMap.id);
          }
        }
      }
      acknowledged.current.set(nextMap.id, nextMap);
      mapRef.current = nextMap; notesRef.current = nextNotes;
      setMap(nextMap); setNotes(nextNotes); setError(null);
    }).catch((cause: unknown) => { if (active && store.current() && visibility === mapVisibility()) setError(errorText(cause)); })
      .finally(() => { if (active && store.current() && visibility === mapVisibility()) setLoading(false); });
    return () => { active = false; };
  }, [id, revision, visibility, isMapActive, checkingVisibility, store, releaseHistory]);

  const registerDetached = useCallback((note: DetachedNote) => {
    if (!store.current() || note.mapId !== currentId.current) return;
    const upper = note.id.toUpperCase();
    const next = [...notesRef.current.filter(item => item.id.toUpperCase() !== upper), note];
    notesRef.current = next; setNotes(next);
  }, []);
  const discardCreated = useCallback(async (note: DetachedNote) => {
    store.assert();
    const upper = note.id.toUpperCase();
    // Never prematurely delete a newly created detached note if a failed write retained it in the draft.
    if (failure.current && recoveryRef.current && detachedIds(recoveryRef.current.map).has(upper)) {
      return;
    }
    const result = await mapApi.removeDetached(note.id, note.updatedAt);
    if (!result.deleted) return;
    pruned.current.add(upper);
    if (note.mapId === currentId.current) {
      notesRef.current = notesRef.current.filter(item => item.id.toUpperCase() !== upper);
      setNotes(notesRef.current);
    }
  }, [store]);
  const persist = useCallback((next: MapDocument, before: MapDocument, restore: DetachedNote[] = [], retrying = false, baselineToken?: number): Promise<void> => {
    const writeVersion = ++version.current, writeEpoch = epoch.current;
    const patch = changedFields(before, next);
    // Capture both stacks at enqueue time, including rapid Undo followed by Redo.
    const stack = history.current.get(next.id);
    const retain = new Set<string>();
    if (stack) for (const entry of [...stack.undo, ...stack.redo]) {
      for (const note of entry.notes) retain.add(note.id.toUpperCase());
    }
    const needed = detachedIds(next);
    for (const id of needed) retain.delete(id);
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
      const previous = detachedIds(latest);
      const expectedUpdatedAt = baselineToken ?? latest.updatedAt;
      failedTokens.current.set(next.id, expectedUpdatedAt);
      const recreated: DetachedNote[] = [];
      let saved: MapDocument;
      try {
        for (const note of restore) {
          const upper = note.id.toUpperCase();
          if (!needed.has(upper) || previous.has(upper)) continue;
          if (pruned.current.has(upper)) {
            // Legacy GC or a rolled-back creation explicitly removed this row.
            const restored = await mapApi.createDetached(next.id, note.title, note.document, note.id);
            recreated.push(restored);
            registerDetached(restored);
          } else {
            const restored = await mapApi.restoreDetached(note.id);
            if (restored) registerDetached(restored);
          }
          store.assert();
        }
        saved = await mapApi.patch(next.id, patch, expectedUpdatedAt, [...retain]);
      } catch (cause) {
        for (const note of recreated) {
          try {
            store.assert();
            await mapApi.removeDetached(note.id, note.updatedAt);
            const upper = note.id.toUpperCase();
            if (note.mapId === currentId.current) {
              notesRef.current = notesRef.current.filter(item => item.id.toUpperCase() !== upper);
              setNotes(notesRef.current);
            }
          } catch {
            // Preserve the original write failure even if rollback cleanup fails
          }
        }
        throw cause;
      }
      acknowledged.current.set(saved.id, saved);
      for (const note of recreated) pruned.current.delete(note.id.toUpperCase());
      // topology.update owns reference checks, asset cleanup and GC in the same transaction.
      for (const id of saved.prunedDetachedNoteIds ?? []) pruned.current.add(id.toUpperCase());
      if (currentId.current === saved.id && mapRef.current) {
        const live = detachedIds(version.current === writeVersion ? saved : mapRef.current);
        notesRef.current = notesRef.current.filter(note => !previous.has(note.id.toUpperCase()) || live.has(note.id.toUpperCase()));
        setNotes(notesRef.current);
      }
      failure.current = null;
      if (mounted.current && currentId.current === next.id && version.current === writeVersion) {
        mapRef.current = saved; setMap(saved); setUnlockedNoteTitles(extractUnlockedNoteTitles(saved)); setError(null); setConflict(null);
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
    if (failure.current) return Promise.reject(failure.current);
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
    // Block Undo/Redo while a write failure is active to prevent corrupting the history stack.
    if (failure.current) return Promise.resolve();
    const before = mapRef.current;
    if (!before) return Promise.resolve();
    const stack = history.current.get(before.id), restore = stack?.[direction].pop();
    if (!stack || !restore) return Promise.resolve();
    stack[direction === 'undo' ? 'redo' : 'undo'].push(snapshotMap(before, notesRef.current));
    const currentNotes = new Map(notesRef.current.map(note => [note.id.toUpperCase(), note]));
    restore.notes.forEach(note => { const k = note.id.toUpperCase(); if (!currentNotes.has(k)) currentNotes.set(k, note); });
    notesRef.current = [...currentNotes.values()]; setNotes(notesRef.current);
    mapRef.current = restore.map; setMap(restore.map); setHistoryVersion(value => value + 1);
    return persist(restore.map, before, restore.notes);
  }, [persist]);
  const retry = useCallback((): Promise<void> => {
    const current = mapRef.current;
    const latest = current ? acknowledged.current.get(current.id) : null;
    const rejected = readEntityConflict(failure.current);
    const baseline = current && rejected && (!rejected.entity || rejected.entity === 'topology') ? failedTokens.current.get(current.id) : undefined;
    return current && latest ? persist(current, latest, recoveryRef.current?.notes ?? notesRef.current, true, baseline) : Promise.resolve();
  }, [persist]);
  const reload = useCallback(async (preserveDraft = true): Promise<void> => {
    const current = mapRef.current;
    if (!current) return;
    const startedAt = mapVisibility();
    const isCurrent = () => store.current() && currentId.current === current.id && startedAt === mapVisibility();
    setLoading(true);
    await tail.current;
    if (!isCurrent()) return;
    if (preserveDraft) {
      setRecovery(snapshotMap(mapRef.current ?? current, notesRef.current));
    } else {
      setRecovery(null);
    }
    try {
      const latest = await mapApi.get(current.id), latestNotes = await mapApi.referencedDetached(latest);
      if (!isCurrent()) return;
      epoch.current += 1; version.current += 1; failure.current = null;
      acknowledged.current.set(latest.id, latest); releaseHistory(latest.id);
      mapRef.current = latest; notesRef.current = latestNotes;
      setMap(latest); setNotes(latestNotes); setUnlockedNoteTitles(extractUnlockedNoteTitles(latest)); setError(null); setConflict(null);
      if (!preserveDraft) setRecovery(null);
    } catch (cause) { if (isCurrent()) { setError(errorText(cause)); throw cause; } }
    finally { if (isCurrent()) setLoading(false); }
  }, [releaseHistory, setRecovery]);
  const clearRecovered = useCallback(() => {
    if (currentId.current) releaseHistory(currentId.current);
    epoch.current += 1; failure.current = null; setRecovery(null); setError(null); setConflict(null);
  }, [releaseHistory, setRecovery]);
  const stack = map ? history.current.get(map.id) : undefined;
  const activeUnlockedTitles = checkingVisibility ? EMPTY_UNLOCKED_TITLES : unlockedNoteTitles;
  const hasFailure = Boolean(failure.current || error);
  return { map, notes, unlockedNoteTitles: activeUnlockedTitles, loading, checkingVisibility, saving, error, conflict, recovery, mutate, replace, retry, reload, clearRecovered, registerDetached, discardCreated,
    canUndo: !hasFailure && Boolean(stack?.undo.length), canRedo: !hasFailure && Boolean(stack?.redo.length),
    undo: () => travel('undo'), redo: () => travel('redo'), current: () => mapRef.current };
}
