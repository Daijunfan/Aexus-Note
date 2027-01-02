import { useCallback, useEffect, useRef, useState } from 'react';
import { registerWorkspaceFlush, useWorkspaceStore } from '../../store';
import { workspaceApi } from './api';
import type { QueryResult } from './api';
import type { DatabaseConfig, WorkspaceDatabase, WorkspaceItem } from './domain';
import { retainActiveView } from './domain';
import { acknowledged, applyDelta, combineSupersedeMasks, deltaEmpty, discardEntityWrite, discardEntityWritesFor, entityDelta, failedWriteError, flushEntityWrites, hasFailedWrite as hasEntityFailedWrite, hasFailedWrites, hasQueuedOrFailedWrite, inFlightSupersedeMask, mergeSupersedeMask, reconcileClean, renderSnapshot, retryEntityWritesFor, sourceSnapshot, versionedSource } from './persistence';
import type { Persisted, SupersedeMask } from './persistence';
import { errorText } from './ui';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';

// A server read may finish after a newer query or write. The shared persistence
// owner keeps the last ACK, while this mounted view owns its optimistic cells.
function projectedRows(values: WorkspaceItem[], current: WorkspaceItem[], pending: Set<string>, wholeList: boolean) {
  const previous = new Map(current.map(item => [item.id, item]));
  const rows = values.map(value => {
    const local = previous.get(value.id);
    previous.delete(value.id);
    if (local && pending.has(value.id)) return local;
    const ack = acknowledged<WorkspaceItem>('item', value.id);
    if (local && local.updatedAt > value.updatedAt && (!ack || local.updatedAt >= ack.updatedAt)) return local;
    return ack && ack.updatedAt > value.updatedAt ? renderSnapshot(ack) : value;
  });
  // Keep a conflicting draft even if a later list no longer contains its row.
  // A filtered query must still honor its own membership.
  if (wholeList) for (const [key, item] of previous) if (pending.has(key)) rows.push(item);
  return rows;
}

export function useDatabase(id: string, refreshRevision?: number, previewConfig?: DatabaseConfig | null) {
  const revision = useWorkspaceStore(state => state.revision);
  const owner = useRef(workspaceGeneration());
  const ownsStore = () => owner.current === workspaceGeneration();
  const [database, setDatabase] = useState<WorkspaceDatabase | null>(null), [allItems, setAllItems] = useState<WorkspaceItem[]>([]);
  const [result, setResult] = useState<QueryResult | null>(null);
  const [appliedQuery, setAppliedQuery] = useState('');
  const searchTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const [loading, setLoading] = useState(true), [error, setError] = useState(''), [saving, setSaving] = useState(0);
  const [hasFailedWrite, setHasFailedWrite] = useState(false);
  const databaseRef = useRef<WorkspaceDatabase | null>(null), itemRef = useRef<WorkspaceItem[]>([]), itemIdsRef = useRef(new Set<string>());
  const previewConfigRef = useRef<DatabaseConfig | null>(previewConfig ?? null);
  previewConfigRef.current = previewConfig ?? null;
  const queryRef = useRef(''), queue = useRef<Promise<void>>(Promise.resolve()), serial = useRef(0);
  const currentId = useRef(id), rowVersions = useRef(new Map<string, number>());
  const pendingRows = useRef(new Set<string>()), configVersion = useRef(0), confirmedConfig = useRef(0);
  const pendingItemMasks = useRef(new Map<string, SupersedeMask>()), pendingDbMask = useRef<SupersedeMask | null>(null);
  currentId.current = id;
  const ownsEntity = useCallback((key: string, value: Persisted) => {
    if (key === 'database:' + id) return true;
    if (!key.startsWith('item:')) return false;
    const itemId = key.slice(5);
    return value.databaseId === id || pendingRows.current.has(itemId) || itemIdsRef.current.has(itemId);
  }, [id]);
  const syncFailedState = useCallback(() => {
    if (!ownsStore() || currentId.current !== id) return;
    setHasFailedWrite(hasFailedWrites(ownsEntity));
  }, [id, ownsEntity]);
  const onError = useCallback((value: unknown) => {
    if (!ownsStore()) return;
    setError(errorText(value));
    syncFailedState();
  }, [syncFailedState]);
  useEffect(() => {
    pendingItemMasks.current.clear();
    pendingDbMask.current = null;
    syncFailedState();
  }, [id, syncFailedState]);
  const replaceDatabase = (value: WorkspaceDatabase) => {
    if (!ownsStore() || currentId.current !== id || value.id.toUpperCase() !== id.toUpperCase()) return;
    databaseRef.current = value; setDatabase(value);
  };
  const acceptDatabaseRead = (value: WorkspaceDatabase) => {
    if (configVersion.current !== confirmedConfig.current) return;
    const ack = acknowledged<WorkspaceDatabase>('database', value.id);
    const newest = ack && ack.updatedAt > value.updatedAt ? ack : value;
    const shown = databaseRef.current;
    if (shown?.id === newest.id && shown.updatedAt > newest.updatedAt) return;
    replaceDatabase(renderSnapshot({ ...newest, advancedConfig: renderSnapshot(newest.advancedConfig) }));
  };
  const acceptDatabaseWrite = (version: number, saved: WorkspaceDatabase) => {
    if (!ownsStore() || currentId.current !== id) return;
    confirmedConfig.current = version;
    // A later edit already owns the displayed fields. Only the just-returned
    // database token may advance those fields' save baseline.
    const current = databaseRef.current;
    if (current && version !== configVersion.current) {
      replaceDatabase(renderSnapshot({ ...current, updatedAt: saved.updatedAt,
        advancedConfig: renderSnapshot({ ...current.advancedConfig, updatedAt: saved.updatedAt }) }));
    } else acceptDatabaseRead(saved);
  };
  const replaceItems = (values: WorkspaceItem[]) => {
    if (!ownsStore() || currentId.current !== id) return;
    const merged = projectedRows(values, itemRef.current, pendingRows.current, true);
    itemRef.current = merged;
    itemIdsRef.current = new Set(merged.map(item => item.id));
    setAllItems(merged);
  };
  const applyItems = (items: WorkspaceItem[]) => {
    if (!items.length) return;
    const byId = new Map(items.map(item => [item.id, renderSnapshot(item)]));
    const seen = new Set<string>();
    const nextRows = itemRef.current.map(value => {
      const updated = byId.get(value.id);
      if (updated) { seen.add(value.id); return updated; }
      return value;
    });
    for (const [itemId, updated] of byId) {
      if (!seen.has(itemId)) nextRows.push(updated);
      itemIdsRef.current.add(itemId);
    }
    itemRef.current = nextRows;
    setAllItems(nextRows);
    setResult(current => current ? { ...current, items: current.items.map(value => byId.get(value.id) ?? value) } : current);
  };
  const applyItem = (item: WorkspaceItem) => applyItems([item]);
  const acceptItemWrites = (savedItems: WorkspaceItem[]) => {
    if (!ownsStore() || currentId.current !== id || !savedItems.length) return;
    const optimisticById = pendingRows.current.size
      ? new Map(itemRef.current.filter(item => pendingRows.current.has(item.id)).map(item => [item.id, item]))
      : null;
    applyItems(savedItems.map(saved => {
      const optimistic = optimisticById?.get(saved.id);
      return optimistic ? { ...optimistic, updatedAt: saved.updatedAt } : saved;
    }));
  };
  const acceptItemWrite = (saved: WorkspaceItem) => acceptItemWrites([saved]);
  const reloadQuery = useCallback(async (config?: DatabaseConfig): Promise<QueryResult | undefined> => {
    const db = databaseRef.current; if (!ownsStore() || !db || db.id.toUpperCase() !== id.toUpperCase()) return undefined;
    if (!config) clearTimeout(searchTimer.current);
    const ticket = ++serial.current, search = queryRef.current;
    const effective = config ?? previewConfigRef.current ?? db.advancedConfig;
    const current = () => ownsStore() && currentId.current === id && ticket === serial.current && queryRef.current === search;
    try {
      const next = await workspaceApi.query(db.id, effective, search);
      if (current()) {
        setAppliedQuery(search);
        setResult({ ...next, items: projectedRows(next.items, itemRef.current, pendingRows.current, false) });
        return next;
      }
      return undefined;
    } catch (reason) {
      if (current()) throw reason;
      return undefined;
    }
  }, [id]);
  useEffect(() => {
    let cancelled = false;
    const current = () => !cancelled && ownsStore() && currentId.current === id;
    const refresh = async () => {
      // Only background reads wait for the writer. A write's own projection
      // refresh must never wait on the queue containing that same operation.
      while (current()) {
        const tail = queue.current;
        await tail;
        if (!current()) return;
        if (tail !== queue.current) continue;
        const db = await workspaceApi.database(id).catch(reason => {
          if (!current() || tail !== queue.current) return null;
          throw reason;
        });
        if (!current()) return;
        if (!db || tail !== queue.current) continue;
        if (!databaseRef.current || !hasFailedWrites(ownsEntity)) acceptDatabaseRead(db);
        const queryResult = await reloadQuery();
        if (!current()) return;
        if (tail !== queue.current) continue;
        if (queryResult && queryResult.total === queryResult.items.length) {
          replaceItems(queryResult.items);
        } else {
          const items = await workspaceApi.items(id).catch(reason => {
            if (!current() || tail !== queue.current) return null;
            throw reason;
          });
          if (!current()) return;
          if (!items || tail !== queue.current) continue;
          replaceItems(items);
        }
        return;
      }
    };
    ++serial.current; setLoading(true);
    void refresh().catch(value => { if (current()) onError(value); }).finally(() => { if (current()) setLoading(false); });
    return () => { cancelled = true; };
  }, [id, revision, refreshRevision, onError, reloadQuery]);
  // The initial fetch and completed writes already issue a query. Only actual
  // search edits schedule another one, without rerendering every row per key.
  const setQuery = useCallback((text: string) => {
    if (queryRef.current === text) return;
    queryRef.current = text;
    clearTimeout(searchTimer.current);
    searchTimer.current = setTimeout(() => {
      const tail = queue.current;
      void tail.then(() => {
        if (tail === queue.current && ownsStore() && queryRef.current === text && currentId.current === id) return reloadQuery();
      }).catch(onError);
    }, 160);
  }, [id, reloadQuery, onError]);
  useEffect(() => () => { clearTimeout(searchTimer.current); ++serial.current; }, [id]);
  const write = <T,>(action: () => Promise<T>): Promise<T> => {
    ++serial.current;
    setSaving(count => count + 1);
    const pending = queue.current.then(() => { assertWorkspaceGeneration(owner.current); return action(); });
    queue.current = pending.then(() => {
      if (!hasFailedWrites(ownsEntity)) {
        if (ownsStore() && currentId.current === id) setError('');
      }
      syncFailedState();
    }, () => {
      syncFailedState();
    });
    return pending.catch(value => { onError(value); throw value; }).finally(() => { if (ownsStore()) setSaving(count => Math.max(0, count - 1)); });
  };
  const refreshItems = async () => {
    const queryResult = await reloadQuery();
    if (queryResult && queryResult.total === queryResult.items.length) {
      if (currentId.current === id) replaceItems(queryResult.items);
      return;
    }
    const items = await workspaceApi.items(id);
    if (currentId.current === id) replaceItems(items);
  };
  const onSave = (item: WorkspaceItem): Promise<WorkspaceItem | void> => {
    const changes = entityDelta(versionedSource('item', item), item);
    if (deltaEmpty(changes)) {
      const revertMask = combineSupersedeMasks(inFlightSupersedeMask('item', item.id), pendingItemMasks.current.get(item.id) ?? null);
      if (!hasQueuedOrFailedWrite('item', item.id) && !revertMask) return Promise.resolve();
      const reconciled = reconcileClean<WorkspaceItem>('item', item.id, item);
      if (reconciled) {
        pendingRows.current.delete(item.id);
        pendingItemMasks.current.delete(item.id);
        applyItem(reconciled);
        if (!hasFailedWrites(ownsEntity)) {
          if (ownsStore() && currentId.current === id) setError('');
        }
        syncFailedState();
        return Promise.resolve(reconciled);
      }
      if (hasEntityFailedWrite('item', item.id)) {
        const reason = failedWriteError('item', item.id);
        onError(reason);
        return Promise.reject(reason);
      }
      if (!revertMask) return Promise.resolve();
      // An earlier save for this row is still in flight or queued; capture its mask before awaiting queue.
      const version = (rowVersions.current.get(item.id) ?? 0) + 1; rowVersions.current.set(item.id, version); pendingRows.current.add(item.id);
      applyItem(item);
      return write(async () => {
        const saved = await workspaceApi.saveItem(item, changes, revertMask);
        if (rowVersions.current.get(item.id) === version) { pendingRows.current.delete(item.id); pendingItemMasks.current.delete(item.id); }
        acceptItemWrite(saved);
        await reloadQuery();
        return saved;
      });
    }
    const current = itemRef.current.find(value => value.id === item.id) ?? item;
    const version = (rowVersions.current.get(item.id) ?? 0) + 1; rowVersions.current.set(item.id, version); pendingRows.current.add(item.id);
    pendingItemMasks.current.set(item.id, mergeSupersedeMask(pendingItemMasks.current.get(item.id) ?? null, changes));
    applyItem(applyDelta(current, changes));
    return write(async () => {
      try {
        const saved = await workspaceApi.saveItem(item, changes);
        if (rowVersions.current.get(item.id) === version) { pendingRows.current.delete(item.id); pendingItemMasks.current.delete(item.id); }
        acceptItemWrite(saved);
        // Deadline changes and deletions can update the database's saved timeline.
        if ('dueDate' in changes.fields) acceptDatabaseRead(await workspaceApi.database(id));
        await reloadQuery();
        return saved;
      } catch (err) {
        if (rowVersions.current.get(item.id) === version) {
          pendingRows.current.delete(item.id);
          pendingItemMasks.current.delete(item.id);
          const ack = acknowledged<WorkspaceItem>('item', item.id);
          if (ack) applyItem(ack);
        }
        throw err;
      }
    });
  };
  const onCreate = (values: Partial<WorkspaceItem>): Promise<WorkspaceItem | undefined> => write(async () => {
    const item = await workspaceApi.createItem(id, values); await refreshItems(); return item;
  });
  const onApplyTemplate = (templateId: string, values?: Partial<WorkspaceItem>): Promise<WorkspaceItem | undefined> => write(async () => {
    const item = await workspaceApi.applyTemplate(id, templateId, values);
    const latest = acknowledged<WorkspaceDatabase>('database', id);
    if (latest) acceptDatabaseRead(latest);
    await refreshItems();
    return item;
  });
  const onDelete = (itemId: string): Promise<void> => write(async () => {
    await workspaceApi.deleteItem(itemId);
    pendingRows.current.delete(itemId);
    pendingItemMasks.current.delete(itemId);
    if (!hasFailedWrites(ownsEntity)) {
      if (ownsStore() && currentId.current === id) setError('');
    }
    syncFailedState();
    acceptDatabaseRead(await workspaceApi.database(id));
    await refreshItems();
  });
  const onDiscardItem = (itemId: string): Promise<void> => write(async () => {
    const discarded = await discardEntityWrite('item', itemId);
    pendingRows.current.delete(itemId);
    pendingItemMasks.current.delete(itemId);
    if (discarded === 'missing' && ownsStore() && currentId.current === id) {
      setAllItems(rows => rows.filter(row => row.id !== itemId));
      setResult(current => current ? { ...current, items: current.items.filter(row => row.id !== itemId) } : current);
    }
    if (!hasFailedWrites(ownsEntity)) {
      if (ownsStore() && currentId.current === id) setError('');
    }
    syncFailedState();
    await refreshItems();
  });
  const onMove = (itemId: string, columnId: string | null, targetId?: string, after?: boolean): Promise<void> => write(async () => {
    // Flat lists reorder incomplete rows across stages without changing their status.
    const siblings = itemRef.current.filter(item => columnId ? item.columnId === columnId : !item.isCompleted)
      .sort((a, b) => a.sortOrder - b.sortOrder || a.createdAt - b.createdAt);
    if (targetId) {
      const source = itemRef.current.find(item => item.id === itemId);
      const target = siblings.findIndex(item => item.id === targetId);
      if (!source || target < 0 || itemId === targetId) return;
      const ordered = siblings.filter(item => item.id !== itemId);
      // Lists follow the drag direction. Board cards have an explicit before/after drop line.
      const index = after === undefined ? target : ordered.findIndex(item => item.id === targetId) + Number(after);
      ordered.splice(index, 0, source);
      await workspaceApi.reorderItems(id, columnId, ordered);
    } else if (columnId) {
      await workspaceApi.moveItem(itemId, columnId, (siblings.at(-1)?.sortOrder ?? -1) + 1);
    }
    await refreshItems();
  });
  const onTimeline = (item: WorkspaceItem, span: { startDate: number; endDate: number }): Promise<void> => {
    const db = databaseRef.current, version = ++configVersion.current;
    if (db) replaceDatabase(renderSnapshot({ ...db, advancedConfig: renderSnapshot({ ...db.advancedConfig,
      timelineSpansByKey: { ...db.advancedConfig.timelineSpansByKey, [item.id]: span } }) }));
    return write(async () => {
      const saved = await workspaceApi.timeline(item, span);
      acceptItemWrite(saved);
      const latest = acknowledged<WorkspaceDatabase>('database', item.databaseId);
      if (latest) acceptDatabaseWrite(version, latest);
      await refreshItems();
    });
  };
  const onConfig = (config: DatabaseConfig): Promise<void> => {
    const db = databaseRef.current; if (!db) return Promise.resolve();
    const changes = entityDelta(sourceSnapshot(config), config), version = ++configVersion.current;
    const next = { ...retainActiveView(applyDelta(db.advancedConfig, changes)), updatedAt: db.updatedAt };
    replaceDatabase(renderSnapshot({ ...db, advancedConfig: renderSnapshot(next) }));
    // Decouple local view switching / sorting / filtering from persistence failures so users are never locked out of views.
    void reloadQuery(next).catch(() => undefined);
    return write(async () => {
      try {
        const saved = await workspaceApi.saveConfig(db.id, next, changes);
        const latest = acknowledged<WorkspaceDatabase>('database', db.id);
        acceptDatabaseWrite(version, latest ?? { ...db, updatedAt: saved.updatedAt, advancedConfig: saved });
        await reloadQuery();
      } catch (err) {
        const isLocalViewOnly = Object.keys(changes.fields).every(field =>
          field === 'activeViewTabId' || field === 'activeViewType' || field === 'filterGroup' || field === 'sortRules' || field === 'groupBy' || field === 'viewTabs'
        );
        if (!isLocalViewOnly && configVersion.current === version) {
          const ack = acknowledged<WorkspaceDatabase>('database', db.id);
          if (ack) replaceDatabase(renderSnapshot(ack));
        }
        throw err;
      }
    });
  };
  const onDatabase = (value: WorkspaceDatabase): Promise<void> => {
    const changes = entityDelta(versionedSource('database', value), value);
    if (deltaEmpty(changes)) {
      const revertMask = combineSupersedeMasks(inFlightSupersedeMask('database', value.id), pendingDbMask.current);
      if (!hasQueuedOrFailedWrite('database', value.id) && !revertMask) return Promise.resolve();
      const reconciled = reconcileClean<WorkspaceDatabase>('database', value.id, value);
      if (reconciled) {
        pendingDbMask.current = null;
        confirmedConfig.current = configVersion.current;
        acceptDatabaseRead(reconciled);
        if (!hasFailedWrites(ownsEntity)) {
          if (ownsStore() && currentId.current === id) setError('');
        }
        syncFailedState();
        return Promise.resolve();
      }
      if (hasEntityFailedWrite('database', value.id)) {
        const reason = failedWriteError('database', value.id);
        onError(reason);
        return Promise.reject(reason);
      }
      if (!revertMask) return Promise.resolve();
      const version = ++configVersion.current;
      replaceDatabase(renderSnapshot(value));
      return write(async () => {
        const saved = await workspaceApi.saveDatabase(value, changes, revertMask);
        if (configVersion.current === version) pendingDbMask.current = null;
        acceptDatabaseWrite(version, saved);
        await refreshItems();
      });
    }
    const version = ++configVersion.current;
    pendingDbMask.current = mergeSupersedeMask(pendingDbMask.current, changes);
    const current = databaseRef.current;
    if (current) replaceDatabase(renderSnapshot(applyDelta(current, changes)));
    return write(async () => {
      try {
        const saved = await workspaceApi.saveDatabase(value, changes);
        if (configVersion.current === version) pendingDbMask.current = null;
        acceptDatabaseWrite(version, saved);
        await refreshItems();
      } catch (err) {
        if (configVersion.current === version) {
          pendingDbMask.current = null;
          const ack = acknowledged<WorkspaceDatabase>('database', value.id);
          if (ack) replaceDatabase(renderSnapshot(ack));
        }
        throw err;
      }
    });
  };
  const onDeleteColumn = (columnId: string, targetColumnId: string): Promise<void> => {
    const version = ++configVersion.current;
    return write(async () => {
      const { database: saved, movedItems } = await workspaceApi.deleteColumn(id, columnId, targetColumnId);
      acceptDatabaseWrite(version, saved);
      acceptItemWrites(movedItems);
      await refreshItems();
    });
  };
  const retry = (onlyItemId?: string) => {
    // Retry only clears the drafts it actually retried. Edits submitted while
    // the user-authorized replay is in flight wait behind it in this same queue.
    const version = configVersion.current;
    const rows = onlyItemId
      ? [[onlyItemId, rowVersions.current.get(onlyItemId)] as const]
      : [...pendingRows.current].map(key => [key, rowVersions.current.get(key)] as const);
    const predicate = onlyItemId
      ? ((key: string) => key === 'item:' + onlyItemId)
      : ownsEntity;
    return write(async () => {
      await retryEntityWritesFor(predicate);
      assertWorkspaceGeneration(owner.current);
      if (currentId.current !== id) return;
      if (!onlyItemId) {
        confirmedConfig.current = version;
        if (configVersion.current === version) pendingDbMask.current = null;
      }
      for (const [key, rowVersion] of rows) {
        if (rowVersions.current.get(key) === rowVersion) {
          pendingRows.current.delete(key);
          pendingItemMasks.current.delete(key);
        }
      }
      if (!onlyItemId) {
        const restored = await workspaceApi.database(id);
        acceptDatabaseRead(restored);
      }
      await refreshItems();
      if (!hasFailedWrites(ownsEntity)) {
        if (ownsStore() && currentId.current === id) setError('');
      }
      syncFailedState();
    });
  };
  const discardAll = () => {
    const version = configVersion.current;
    return write(async () => {
      await discardEntityWritesFor(ownsEntity);
      assertWorkspaceGeneration(owner.current);
      if (currentId.current !== id) return;
      confirmedConfig.current = version;
      pendingRows.current.clear();
      pendingItemMasks.current.clear();
      pendingDbMask.current = null;
      const restored = await workspaceApi.database(id);
      acceptDatabaseRead(restored);
      await refreshItems();
      if (ownsStore() && currentId.current === id) setError('');
      syncFailedState();
    });
  };
  const flush = useCallback(async () => {
    if (!ownsStore()) return;
    let tail: Promise<void>;
    try {
      do {
        tail = queue.current;
        await tail;
        if (!ownsStore()) return;
        await flushEntityWrites(ownsEntity);
      } while (ownsStore() && tail !== queue.current);
    } catch (reason) {
      if (ownsStore() && currentId.current === id) {
        setError(errorText(reason));
        setHasFailedWrite(hasFailedWrites(ownsEntity));
      }
      throw reason;
    }
  }, [id, ownsEntity]);
  useEffect(() => registerWorkspaceFlush(flush), [flush]);
  const currentItem = (itemId: string) => acknowledged<WorkspaceItem>('item', itemId) ?? itemRef.current.find(item => item.id === itemId);
  return { database, allItems, items: result?.items ?? [], result, query: queryRef.current, appliedQuery, setQuery, loading, error, setError, hasFailedWrite, saving,
    onSave, onCreate, onApplyTemplate, onDelete, onDiscardItem, onMove, onTimeline, onConfig, onDatabase, onDeleteColumn, onError, flush, retry, discardAll, currentItem, preview: reloadQuery };
}
