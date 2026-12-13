import { useSyncExternalStore } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { isEnglishDocument } from '../common/useLanguage';
import { object } from './domain';
import { assertWorkspaceGeneration, onWorkspaceReplacement, workspaceGeneration } from './lifecycle';

function persistenceText(zh: string, en: string): string {
  return isEnglishDocument() ? en : zh;
}

export function isMissingEntityError(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /\b(workspace item|workspace database|block page|page|item)\s+not\s+found\b|query returned no rows/i.test(message);
}

export interface Persisted { id: string; updatedAt: number; [key: string]: unknown }
export interface EntityDelta { fields: Record<string, unknown>; dictionaries: Record<string, { values: Record<string, unknown>; deleted: string[] }> }
const snapshotKey = Symbol('aexus-workspace-render-snapshot');
const ownerKey = Symbol('aexus-workspace-store-owner');
type Snapshot = { [snapshotKey]?: Record<string, unknown>; [ownerKey]?: number };
const dictionaries = new Set(['propertyValues', 'properties', 'advancedConfig', 'itemRelationsByKey', 'timelineSpansByKey', 'columnSummaries', 'columnWidths']);
const ignored = new Set(['id', 'createdAt', 'updatedAt', 'expectedUpdatedAt', 'duringEditing']);
function equal(left: unknown, right: unknown): boolean { return Object.is(left, right) || JSON.stringify(left) === JSON.stringify(right); }
export function sourceSnapshot<T extends Record<string, unknown>>(value: T): T {
  return ((value as T & Snapshot)[snapshotKey] ?? value) as T;
}
export function renderSnapshot<T extends Record<string, unknown>>(value: T, source?: T): T {
  const next = { ...value };
  Object.defineProperty(next, snapshotKey, { value: source ?? value, enumerable: true });
  Object.defineProperty(next, ownerKey, { value: (source as Snapshot | undefined)?.[ownerKey] ?? (value as Snapshot)[ownerKey] ?? workspaceGeneration(), enumerable: true });
  return next;
}
export function entityDelta(before: Record<string, unknown>, after: Record<string, unknown>): EntityDelta {
  const fields: Record<string, unknown> = {}, maps: EntityDelta['dictionaries'] = {};
  for (const key of new Set([...Object.keys(before), ...Object.keys(after)])) {
    if (ignored.has(key) || equal(before[key], after[key])) continue;
    if (dictionaries.has(key) && !Array.isArray(before[key]) && !Array.isArray(after[key])) {
      const oldMap = object(before[key]), newMap = object(after[key]), values: Record<string, unknown> = {}, deleted: string[] = [];
      for (const name of new Set([...Object.keys(oldMap), ...Object.keys(newMap)])) {
        if (!(name in newMap)) deleted.push(name);
        else if (!equal(oldMap[name], newMap[name])) values[name] = newMap[name];
      }
      maps[key] = { values, deleted };
    } else fields[key] = after[key] === undefined ? null : after[key];
  }
  return { fields, dictionaries: maps };
}
export function deltaEmpty(delta: EntityDelta): boolean { return !Object.keys(delta.fields).length && !Object.keys(delta.dictionaries).length; }
export function applyDelta<T extends Record<string, unknown>>(entity: T, delta: EntityDelta): T {
  const merged: Record<string, unknown> = { ...entity, ...delta.fields };
  for (const [key, change] of Object.entries(delta.dictionaries)) {
    const values = { ...object(entity[key]), ...change.values };
    for (const id of change.deleted) delete values[id];
    merged[key] = values;
  }
  return merged as T;
}
export function payloadDelta(entity: Persisted, delta: EntityDelta): Record<string, unknown> {
  const merged = applyDelta(entity, delta);
  const fields = { ...delta.fields };
  for (const key of Object.keys(delta.dictionaries)) fields[key] = merged[key];
  return fields;
}
export function token(value: number): number {
  if (!Number.isFinite(value)) throw new Error(persistenceText('工作区条目缺少有效的保存版本标记，请重新载入后再保存。', 'The workspace entity has no finite save token. Reload it before saving.'));
  return value;
}
interface PendingWrite { signature: string; supersede?: boolean; delta?: EntityDelta; inFlight?: boolean; settled?: boolean; send: (current: Persisted) => Promise<Persisted> }
interface RecordState {
  value: Persisted; history: Map<number, Persisted>; queue: Promise<void>; pending: PendingWrite[]; error: unknown;
  read: () => Promise<Persisted>; generation: number;
}
function rememberVersion(state: RecordState, value: Persisted) {
  state.history.set(value.updatedAt, value);
  if (state.history.size > 32) state.history.delete(state.history.keys().next().value!);
}
const records = new Map<string, RecordState>();
const dirtyDrafts = new Map<string, Set<symbol>>();
let failedRevision = 0;
const failedListeners = new Set<() => void>();
type ResetMode = 'discard' | 'prepare-retry' | 'after-retry';
type ResetListener = (mode: ResetMode, predicate: (key: string, value: Persisted) => boolean) => void | Promise<void>;
const resetListeners = new Set<ResetListener>();
export function onEntityReset(listener: ResetListener): () => void {
  resetListeners.add(listener);
  return () => { resetListeners.delete(listener); };
}
export async function notifyEntityReset(mode: ResetMode, predicate: (key: string, value: Persisted) => boolean): Promise<void> {
  const tasks: Promise<void>[] = [];
  for (const listener of [...resetListeners]) {
    const out = listener(mode, predicate);
    if (out) tasks.push(out);
  }
  if (tasks.length) await Promise.all(tasks);
}
function notifyFailedState() {
  failedRevision += 1;
  for (const listener of failedListeners) listener();
}
function setRecordError(state: RecordState, next: unknown) {
  if (state.error === next) return;
  state.error = next;
  notifyFailedState();
}
export function useHasFailedWorkspaceWrites(): boolean {
  useSyncExternalStore(
    listener => { failedListeners.add(listener); return () => { failedListeners.delete(listener); }; },
    () => failedRevision,
    () => failedRevision,
  );
  return hasFailedWrites();
}
onWorkspaceReplacement(() => { records.clear(); dirtyDrafts.clear(); notifyFailedState(); });
const recordKey = (kind: string, id: string) => kind + ':' + id;
export function beginDirtyDraft(kind: string, id: string, ownerToken: symbol): void {
  const key = recordKey(kind, id);
  let set = dirtyDrafts.get(key);
  if (!set) { set = new Set(); dirtyDrafts.set(key, set); }
  set.add(ownerToken);
}
export function endDirtyDraft(kind: string, id: string, ownerToken: symbol): void {
  const key = recordKey(kind, id);
  const set = dirtyDrafts.get(key);
  if (!set) return;
  set.delete(ownerToken);
  if (!set.size) dirtyDrafts.delete(key);
}
export function hasActiveDraft(kind: string, id: string): boolean {
  const set = dirtyDrafts.get(recordKey(kind, id));
  return !!set && set.size > 0;
}
function serializeState<T>(state: RecordState, task: () => Promise<T>): Promise<T> {
  const pending = state.queue.then(task);
  state.queue = pending.then(() => undefined, () => undefined);
  return pending;
}
export function remember<T extends Persisted>(kind: string, value: T, read: () => Promise<T>): T {
  token(value.updatedAt);
  const key = recordKey(kind, value.id), existing = records.get(key);
  if (!existing) records.set(key, { value, history: new Map([[value.updatedAt, value]]), queue: Promise.resolve(), pending: [], error: null, read, generation: workspaceGeneration() });
  else {
    existing.read = read; rememberVersion(existing, value);
    if (!existing.error && !existing.pending.length && !hasActiveDraft(kind, value.id) && value.updatedAt >= existing.value.updatedAt) {
      existing.value = value;
    }
  }
  return renderSnapshot(value);
}
export function hasPendingOrFailedWrite(kind: string, id: string): boolean {
  if (hasActiveDraft(kind, id)) return true;
  const state = records.get(recordKey(kind, id));
  return !!state && (state.error != null || state.pending.length > 0);
}
export function hasQueuedOrFailedWrite(kind: string, id: string): boolean {
  const state = records.get(recordKey(kind, id));
  return !!state && (state.error != null || state.pending.length > 0);
}
export type SupersedeMask = { fields: Set<string>; dictionaries: Map<string, Set<string>> };
export function mergeSupersedeMask(target: SupersedeMask | null, delta: EntityDelta): SupersedeMask {
  const mask: SupersedeMask = target
    ? { fields: new Set(target.fields), dictionaries: new Map([...target.dictionaries].map(([k, v]) => [k, new Set(v)])) }
    : { fields: new Set(), dictionaries: new Map() };
  for (const key of Object.keys(delta.fields)) mask.fields.add(key);
  for (const [dictKey, change] of Object.entries(delta.dictionaries)) {
    let set = mask.dictionaries.get(dictKey);
    if (!set) { set = new Set(); mask.dictionaries.set(dictKey, set); }
    for (const name of Object.keys(change.values)) set.add(name);
    for (const name of change.deleted) set.add(name);
  }
  return mask;
}
export function combineSupersedeMasks(left: SupersedeMask | null, right: SupersedeMask | null): SupersedeMask | null {
  if (!left) return right;
  if (!right) return left;
  const fields = new Set([...left.fields, ...right.fields]);
  const dictionaries = new Map<string, Set<string>>();
  for (const source of [left.dictionaries, right.dictionaries]) {
    for (const [key, values] of source) {
      let set = dictionaries.get(key);
      if (!set) { set = new Set(); dictionaries.set(key, set); }
      for (const name of values) set.add(name);
    }
  }
  return fields.size || dictionaries.size ? { fields, dictionaries } : null;
}
export function inFlightSupersedeMask(kind: string, id: string): SupersedeMask | null {
  const state = records.get(recordKey(kind, id));
  if (!state || state.error != null || !state.pending.length) return null;
  const fields = new Set<string>();
  const dicts = new Map<string, Set<string>>();
  for (const job of state.pending) {
    if (!job.supersede || !job.delta) continue;
    for (const key of Object.keys(job.delta.fields)) fields.add(key);
    for (const [dictKey, change] of Object.entries(job.delta.dictionaries)) {
      let set = dicts.get(dictKey);
      if (!set) { set = new Set(); dicts.set(dictKey, set); }
      for (const name of Object.keys(change.values)) set.add(name);
      for (const name of change.deleted) set.add(name);
    }
  }
  return fields.size || dicts.size ? { fields, dictionaries: dicts } : null;
}
export function restrictDelta(
  delta: EntityDelta,
  mask: SupersedeMask,
): EntityDelta {
  const fields: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(delta.fields)) {
    if (mask.fields.has(key)) fields[key] = value;
  }
  const maps: EntityDelta['dictionaries'] = {};
  for (const [dictKey, change] of Object.entries(delta.dictionaries)) {
    const allowed = mask.dictionaries.get(dictKey);
    if (!allowed) continue;
    const values: Record<string, unknown> = {};
    for (const [name, value] of Object.entries(change.values)) {
      if (allowed.has(name)) values[name] = value;
    }
    const deleted = change.deleted.filter(name => allowed.has(name));
    if (Object.keys(values).length || deleted.length) maps[dictKey] = { values, deleted };
  }
  return { fields, dictionaries: maps };
}
export function hasInFlightWrite(kind: string, id: string): boolean {
  const state = records.get(recordKey(kind, id));
  return !!state && state.error == null && state.pending.length > 0;
}
export function hasFailedWrite(kind: string, id: string): boolean {
  const state = records.get(recordKey(kind, id));
  return !!state && state.error != null;
}
export function failedWriteError(kind: string, id: string): unknown {
  return records.get(recordKey(kind, id))?.error;
}
export function hasFailedWrites(predicate?: (key: string, value: Persisted) => boolean): boolean {
  for (const [key, state] of records.entries()) {
    if (state.error == null) continue;
    if (predicate && !predicate(key, state.value)) continue;
    return true;
  }
  return false;
}
export function reconcileClean<T extends Persisted>(kind: string, id: string, candidate: T): T | undefined {
  const state = records.get(recordKey(kind, id));
  if (!state) return undefined;
  if (state.error != null) {
    if (state.pending.every(job => job.supersede) && deltaEmpty(entityDelta(state.value, candidate))) {
      for (const job of state.pending) job.settled = true;
      state.pending = [];
      setRecordError(state, null);
      return renderSnapshot(state.value as T);
    }
    return undefined;
  }
  if (state.pending.length > 0) return undefined;
  return deltaEmpty(entityDelta(state.value, candidate)) ? renderSnapshot(state.value as T) : undefined;
}
function retireRecord(key: string, state: RecordState) {
  for (const job of state.pending) job.settled = true;
  state.pending = [];
  setRecordError(state, null);
  records.delete(key);
  dirtyDrafts.delete(key);
}
export async function deleteEntity(kind: string, id: string, remove: (expectedUpdatedAt: number) => Promise<void>): Promise<void> {
  const key = recordKey(kind, id);
  const state = records.get(key);
  if (!state) throw new Error(persistenceText('删除前请先重新载入该工作区条目。', 'Reload the workspace entity before deleting.'));
  await serializeState(state, async () => {
    assertWorkspaceGeneration(state.generation);
    let expectedUpdatedAt = token(state.value.updatedAt);
    try {
      if (state.error != null) {
        const fresh = await state.read();
        assertWorkspaceGeneration(state.generation);
        expectedUpdatedAt = token(fresh.updatedAt);
        state.value = fresh;
        rememberVersion(state, fresh);
      }
      await remove(expectedUpdatedAt);
    } catch (error) {
      if (isMissingEntityError(error)) {
        retireRecord(key, state);
        return;
      }
      throw error;
    }
    assertWorkspaceGeneration(state.generation);
    retireRecord(key, state);
  });
}
export function pruneEntities(predicate: (key: string, value: Persisted) => boolean): void {
  let clearedError = false;
  for (const [key, state] of [...records.entries()]) {
    if (!predicate(key, state.value)) continue;
    if (state.error != null) clearedError = true;
    for (const job of state.pending) job.settled = true;
    state.pending = [];
    state.error = null;
    records.delete(key);
    dirtyDrafts.delete(key);
  }
  if (clearedError) notifyFailedState();
}
export function acknowledged<T extends Persisted>(kind: string, id: string): T | undefined { return records.get(recordKey(kind, id))?.value as T | undefined; }
export function acknowledgeSideEffect<T extends Persisted>(kind: string, value: T): void {
  const state = records.get(recordKey(kind, value.id));
  if (state) { token(value.updatedAt); state.value = value; rememberVersion(state, value); }
}
export function syncEntityMetadata<T extends Persisted>(
  kind: string, id: string, patch: Partial<T> & { updatedAt: number }, expectedPreviousUpdatedAt?: number,
): T | undefined {
  const state = records.get(recordKey(kind, id));
  if (!state) return undefined;
  token(patch.updatedAt);
  if (patch.updatedAt <= state.value.updatedAt) return state.value as T;
  if (expectedPreviousUpdatedAt !== undefined && expectedPreviousUpdatedAt !== state.value.updatedAt) return undefined;
  const next = { ...state.value, ...patch } as T;
  rememberVersion(state, next);
  if (!state.error) state.value = next;
  return next;
}
export function versionedSource<T extends Persisted>(kind: string, value: T): T {
  const owner = (value as Snapshot)[ownerKey]; if (owner !== undefined) assertWorkspaceGeneration(owner);
  const source = sourceSnapshot(value); if (source !== value) return source;
  const state = records.get(recordKey(kind, value.id)); return (state?.history.get(value.updatedAt) ?? state?.value ?? value) as T;
}
export function queueWrite<T extends Persisted>(
  kind: string, id: string, signature: string, send: (current: T) => Promise<T>, options?: { supersede?: boolean; delta?: EntityDelta },
): Promise<T> {
  const state = records.get(recordKey(kind, id));
  if (!state) return Promise.reject(new Error(persistenceText('保存前请先重新载入该工作区条目。', 'Reload the workspace entity before saving.')));
  const supersede = options?.supersede === true;
  if (state.error && state.pending.some(value => value.signature === signature)) {
    if (supersede) {
      state.pending = state.pending.filter(value => {
        const keep = Boolean(value.inFlight || !value.supersede || value.signature === signature);
        if (!keep) value.settled = true;
        return keep;
      });
    }
    return Promise.reject(state.error);
  }
  const job: PendingWrite = { signature, supersede, delta: options?.delta, send: current => send(current as T) };
  if (supersede && state.error) {
    state.pending = state.pending.filter(value => {
      const keep = Boolean(value.inFlight || !value.supersede);
      if (!keep) value.settled = true;
      return keep;
    });
  }
  state.pending.push(job);
  return serializeState(state, async () => {
    assertWorkspaceGeneration(state.generation);
    if (job.settled) return renderSnapshot(state.value as T);
    if (state.error) throw state.error;
    job.inFlight = true;
    try {
      const saved = await job.send(state.value); assertWorkspaceGeneration(state.generation); token(saved.updatedAt);
      state.value = saved; rememberVersion(state, saved);
      job.settled = true;
      state.pending = state.pending.filter(value => value !== job);
      return renderSnapshot(saved as T);
    } catch (error) { setRecordError(state, error); throw error; }
    finally { job.inFlight = false; }
  });
}
export async function afterWrites<T>(kind: string, id: string, action: (current: Persisted) => Promise<T>): Promise<T> {
  const state = records.get(recordKey(kind, id));
  if (!state) throw new Error(persistenceText('执行此操作前请先重新载入该工作区条目。', 'Reload the workspace entity before this action.'));
  await state.queue; assertWorkspaceGeneration(state.generation); if (state.error) throw state.error;
  const result = await action(state.value); assertWorkspaceGeneration(state.generation); return result;
}
export async function flushEntityWrites(predicate?: (key: string, value: Persisted) => boolean): Promise<void> {
  const matching: [string, RecordState][] = [];
  for (const [key, state] of records.entries()) {
    if (!state.error && !state.pending.length) continue;
    if (predicate && !predicate(key, state.value)) continue;
    matching.push([key, state]);
  }
  if (!matching.length) return;
  await Promise.all(matching.map(([, state]) => state.queue));
  const failed = matching.find(([, state]) => state.error);
  if (failed) throw failed[1].error;
}
/** Explicit user retry: read the new entity version, then replay only the retained field edits. */
export async function retryEntityWrites(targetKeys?: string[]): Promise<void> {
  const filter = targetKeys ? new Set(targetKeys) : null;
  return retryEntityWritesFor(filter ? (key => filter.has(key)) : undefined);
}
export async function retryEntityWritesFor(predicate?: (key: string, value: Persisted) => boolean): Promise<void> {
  const ordered = [...records.entries()]
    .filter(([key, state]) => state.error != null && (!predicate || predicate(key, state.value)))
    .sort(([left], [right]) => Number(left.startsWith('database:')) - Number(right.startsWith('database:')));
  for (const [, state] of ordered) {
    await serializeState(state, async () => {
      if (!state.error) return;
      assertWorkspaceGeneration(state.generation);
      const fresh = await state.read(); assertWorkspaceGeneration(state.generation); token(fresh.updatedAt);
      rememberVersion(state, fresh);
      let current = fresh;
      let lastSupersede = -1;
      for (let i = state.pending.length - 1; i >= 0; i -= 1) {
        if (state.pending[i].supersede) { lastSupersede = i; break; }
      }
      if (lastSupersede > 0) {
        state.pending = state.pending.filter((job, index) => {
          const keep = !job.supersede || index === lastSupersede;
          if (!keep) job.settled = true;
          return keep;
        });
      }
      while (state.pending.length) {
        const next = state.pending[0];
        next.inFlight = true;
        try {
          assertWorkspaceGeneration(state.generation);
          const saved = await next.send(current);
          assertWorkspaceGeneration(state.generation);
          token(saved.updatedAt);
          current = saved;
          state.value = saved;
          rememberVersion(state, saved);
          next.settled = true;
          state.pending = state.pending.filter(value => value !== next);
        } catch (error) {
          setRecordError(state, error);
          throw error;
        } finally {
          next.inFlight = false;
        }
      }
      setRecordError(state, null);
    });
  }
}
export async function discardEntityWrite(kind: string, id: string): Promise<Persisted | 'missing' | undefined> {
  const key = recordKey(kind, id);
  const state = records.get(key);
  if (!state) return undefined;
  return serializeState(state, async () => {
    assertWorkspaceGeneration(state.generation);
    if (!state.error && !state.pending.length) return state.value;
    let fresh: Persisted;
    try {
      fresh = await state.read();
    } catch (error) {
      if (isMissingEntityError(error)) {
        retireRecord(key, state);
        return 'missing' as const;
      }
      throw error;
    }
    assertWorkspaceGeneration(state.generation);
    token(fresh.updatedAt);
    state.value = fresh;
    rememberVersion(state, fresh);
    for (const job of state.pending) job.settled = true;
    state.pending = [];
    setRecordError(state, null);
    return fresh;
  });
}
export async function discardEntityWritesFor(predicate?: (key: string, value: Persisted) => boolean): Promise<void> {
  const match = predicate ?? (() => true);
  for (const [key, state] of [...records.entries()]) {
    if (!state.error && !state.pending.length) continue;
    if (!match(key, state.value)) continue;
    await serializeState(state, async () => {
      if (!state.error && !state.pending.length) return;
      assertWorkspaceGeneration(state.generation);
      let fresh: Persisted;
      try {
        fresh = await state.read();
      } catch (error) {
        if (isMissingEntityError(error)) {
          retireRecord(key, state);
          await notifyEntityReset('discard', candidate => candidate === key);
          return;
        }
        throw error;
      }
      assertWorkspaceGeneration(state.generation); token(fresh.updatedAt); state.value = fresh; rememberVersion(state, fresh);
      for (const job of state.pending) job.settled = true;
      state.pending = [];
      setRecordError(state, null);
      await notifyEntityReset('discard', candidate => candidate === key);
    });
  }
}

// Keep unresolved entity writes (including unmounted synced blocks inside collapsed
// toggles or remounted inline databases) in the workspace close & navigation barrier.
registerWorkspaceFlush(() => flushEntityWrites(), { priority: 10 });
