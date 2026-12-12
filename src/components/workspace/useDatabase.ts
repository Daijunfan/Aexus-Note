import { useCallback, useEffect, useRef, useState } from 'react';
import { registerWorkspaceFlush, useWorkspaceStore } from '../../store';
import { workspaceApi } from './api';
import type { QueryResult } from './api';
import type { DatabaseConfig, WorkspaceDatabase, WorkspaceItem } from './domain';
import { retainActiveView } from './domain';
import { acknowledged, applyDelta, deltaEmpty, entityDelta, flushEntityWrites, renderSnapshot, retryEntityWrites, sourceSnapshot, versionedSource } from './persistence';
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

export function useDatabase(id: string, refreshRevision?: number) {
  const revision = useWorkspaceStore(state => state.revision);
  const owner = useRef(workspaceGeneration());
  const ownsStore = () => owner.current === workspaceGeneration();
  const [database, setDatabase] = useState<WorkspaceDatabase | null>(null), [allItems, setAllItems] = useState<WorkspaceItem[]>([]);
  const [result, setResult] = useState<QueryResult | null>(null);
  const [appliedQuery, setAppliedQuery] = useState('');
  const searchTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const [loading, setLoading] = useState(true), [error, setError] = useState(''), [saving, setSaving] = useState(0);
  const databaseRef = useRef<WorkspaceDatabase | null>(null), itemRef = useRef<WorkspaceItem[]>([]);
  const queryRef = useRef(''), queue = useRef<Promise<void>>(Promise.resolve()), serial = useRef(0);
  const currentId = useRef(id), lastWriteError = useRef<unknown>(null), rowVersions = useRef(new Map<string, number>());
  const pendingRows = useRef(new Set<string>()), configVersion = useRef(0), confirmedConfig = useRef(0);
  currentId.current = id;
  const onError = useCallback((value: unknown) => { if (ownsStore()) setError(errorText(value)); }, []);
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
    itemRef.current = merged; setAllItems(merged);
  };
  const applyItem = (item: WorkspaceItem) => {
    const marked = renderSnapshot(item);
    const rows = itemRef.current;
    itemRef.current = rows.some(value => value.id === marked.id)
      ? rows.map(value => value.id === marked.id ? marked : value) : [...rows, marked];
    setAllItems(itemRef.current);
    setResult(current => current ? { ...current, items: current.items.map(value => value.id === marked.id ? marked : value) } : current);
  };
  const acceptItemWrite = (saved: WorkspaceItem) => {
    if (!ownsStore() || currentId.current !== id) return;
    const optimistic = pendingRows.current.has(saved.id) ? itemRef.current.find(item => item.id === saved.id) : undefined;
    applyItem(optimistic ? { ...optimistic, updatedAt: saved.updatedAt } : saved);
  };
  const reloadQuery = useCallback(async (config?: DatabaseConfig) => {
    const db = databaseRef.current; if (!ownsStore() || !db || db.id.toUpperCase() !== id.toUpperCase()) return;
    if (!config) clearTimeout(searchTimer.current);
    const ticket = ++serial.current, search = queryRef.current;
    const current = () => ownsStore() && currentId.current === id && ticket === serial.current && queryRef.current === search;
    try {
      const next = await workspaceApi.query(db.id, config ?? db.advancedConfig, search);
      if (current()) {
        setAppliedQuery(search);
        setResult({ ...next, items: projectedRows(next.items, itemRef.current, pendingRows.current, false) });
      }
    } catch (reason) {
      if (current()) throw reason;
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
        const snapshot = await Promise.all([workspaceApi.database(id), workspaceApi.items(id)]).catch(reason => {
          if (!current() || tail !== queue.current) return null;
          throw reason;
        });
        if (!current()) return;
        if (!snapshot || tail !== queue.current) continue;
        const [db, items] = snapshot;
        if (!lastWriteError.current) acceptDatabaseRead(db);
        replaceItems(items);
        await reloadQuery();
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
    queue.current = pending.then(() => { lastWriteError.current = null; }, value => { lastWriteError.current = value; });
    return pending.catch(value => { onError(value); throw value; }).finally(() => { if (ownsStore()) setSaving(count => Math.max(0, count - 1)); });
  };
  const refreshItems = async () => {
    const items = await workspaceApi.items(id); if (currentId.current === id) replaceItems(items);
    await reloadQuery();
  };
  const onSave = (item: WorkspaceItem): Promise<void> => {
    const changes = entityDelta(versionedSource('item', item), item);
    if (deltaEmpty(changes)) return Promise.resolve();
    const current = itemRef.current.find(value => value.id === item.id) ?? item;
    const version = (rowVersions.current.get(item.id) ?? 0) + 1; rowVersions.current.set(item.id, version); pendingRows.current.add(item.id);
    applyItem(applyDelta(current, changes));
    return write(async () => {
      const saved = await workspaceApi.saveItem(item, changes);
      if (rowVersions.current.get(item.id) === version) pendingRows.current.delete(item.id);
      acceptItemWrite(saved);
      // Deadline changes and deletions can update the database's saved timeline.
      if ('dueDate' in changes.fields) acceptDatabaseRead(await workspaceApi.database(id));
      await reloadQuery();
    });
  };
  const onCreate = (values: Partial<WorkspaceItem>): Promise<WorkspaceItem | undefined> => write(async () => {
    const item = await workspaceApi.createItem(id, values); await refreshItems(); return item;
  });
  const onDelete = (itemId: string): Promise<void> => write(async () => {
    await workspaceApi.deleteItem(itemId); pendingRows.current.delete(itemId);
    acceptDatabaseRead(await workspaceApi.database(id));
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
    return write(async () => {
      const saved = await workspaceApi.saveConfig(db.id, next, changes);
      const latest = acknowledged<WorkspaceDatabase>('database', db.id);
      acceptDatabaseWrite(version, latest ?? { ...db, updatedAt: saved.updatedAt, advancedConfig: saved });
      await reloadQuery();
    });
  };
  const onDatabase = (value: WorkspaceDatabase): Promise<void> => {
    const changes = entityDelta(versionedSource('database', value), value), version = ++configVersion.current;
    const current = databaseRef.current;
    if (current) replaceDatabase(renderSnapshot(applyDelta(current, changes)));
    return write(async () => {
      const saved = await workspaceApi.saveDatabase(value, changes);
      acceptDatabaseWrite(version, saved);
      await refreshItems();
    });
  };
  const retry = () => {
    // Retry only clears the drafts it actually retried. Edits submitted while
    // the user-authorized replay is in flight wait behind it in this same queue.
    const version = configVersion.current;
    const rows = [...pendingRows.current].map(key => [key, rowVersions.current.get(key)] as const);
    return write(async () => {
      await retryEntityWrites();
      assertWorkspaceGeneration(owner.current);
      if (currentId.current !== id) return;
      confirmedConfig.current = version;
      for (const [key, rowVersion] of rows) {
        if (rowVersions.current.get(key) === rowVersion) pendingRows.current.delete(key);
      }
      const restored = await workspaceApi.database(id);
      acceptDatabaseRead(restored);
      await refreshItems();
      if (ownsStore() && currentId.current === id) setError('');
    });
  };
  const flush = useCallback(async () => {
    if (!ownsStore()) return;
    let tail: Promise<void>;
    do {
      tail = queue.current;
      await tail;
      if (!ownsStore()) return;
      await flushEntityWrites();
    } while (ownsStore() && tail !== queue.current);
    if (ownsStore() && lastWriteError.current) throw lastWriteError.current;
  }, []);
  useEffect(() => registerWorkspaceFlush(flush), [flush]);
  const currentItem = (itemId: string) => acknowledged<WorkspaceItem>('item', itemId) ?? itemRef.current.find(item => item.id === itemId);
  return { database, allItems, items: result?.items ?? [], result, query: queryRef.current, appliedQuery, setQuery, loading, error, setError, saving,
    onSave, onCreate, onDelete, onMove, onTimeline, onConfig, onDatabase, onError, flush, retry, currentItem, preview: reloadQuery };
}
