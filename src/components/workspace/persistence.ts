import { object } from './domain';
import { assertWorkspaceGeneration, onWorkspaceReplacement, workspaceGeneration } from './lifecycle';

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
  if (!Number.isFinite(value)) throw new Error('The workspace entity has no finite save token. Reload it before saving.');
  return value;
}
interface PendingWrite { signature: string; send: (current: Persisted) => Promise<Persisted> }
interface RecordState {
  value: Persisted; history: Map<number, Persisted>; queue: Promise<void>; pending: PendingWrite[]; error: unknown;
  read: () => Promise<Persisted>; generation: number;
}
function rememberVersion(state: RecordState, value: Persisted) {
  state.history.set(value.updatedAt, value);
  if (state.history.size > 32) state.history.delete(state.history.keys().next().value!);
}
const records = new Map<string, RecordState>();
onWorkspaceReplacement(() => { records.clear(); });
const recordKey = (kind: string, id: string) => kind + ':' + id;
export function remember<T extends Persisted>(kind: string, value: T, read: () => Promise<T>): T {
  token(value.updatedAt);
  const key = recordKey(kind, value.id), existing = records.get(key);
  if (!existing) records.set(key, { value, history: new Map([[value.updatedAt, value]]), queue: Promise.resolve(), pending: [], error: null, read, generation: workspaceGeneration() });
  else {
    existing.read = read; rememberVersion(existing, value);
    if (!existing.error && !existing.pending.length && value.updatedAt >= existing.value.updatedAt) existing.value = value;
  }
  return renderSnapshot(value);
}
export function acknowledged<T extends Persisted>(kind: string, id: string): T | undefined { return records.get(recordKey(kind, id))?.value as T | undefined; }
export function acknowledgeSideEffect<T extends Persisted>(kind: string, value: T): void {
  const state = records.get(recordKey(kind, value.id));
  if (state) { token(value.updatedAt); state.value = value; rememberVersion(state, value); }
}
export function versionedSource<T extends Persisted>(kind: string, value: T): T {
  const owner = (value as Snapshot)[ownerKey]; if (owner !== undefined) assertWorkspaceGeneration(owner);
  const source = sourceSnapshot(value); if (source !== value) return source;
  const state = records.get(recordKey(kind, value.id)); return (state?.history.get(value.updatedAt) ?? state?.value ?? value) as T;
}
export function queueWrite<T extends Persisted>(kind: string, id: string, signature: string, send: (current: T) => Promise<T>): Promise<T> {
  const state = records.get(recordKey(kind, id));
  if (!state) return Promise.reject(new Error('Reload the workspace entity before saving.'));
  if (state.error && state.pending.some(value => value.signature === signature)) return Promise.reject(state.error);
  const job: PendingWrite = { signature, send: current => send(current as T) };
  state.pending.push(job);
  const pending = state.queue.then(async () => {
    assertWorkspaceGeneration(state.generation);
    if (state.error) throw state.error;
    try {
      const saved = await job.send(state.value); assertWorkspaceGeneration(state.generation); token(saved.updatedAt);
      state.value = saved; rememberVersion(state, saved); state.pending = state.pending.filter(value => value !== job);
      return renderSnapshot(saved as T);
    } catch (error) { state.error = error; throw error; }
  });
  state.queue = pending.then(() => undefined, () => undefined);
  return pending;
}
export async function afterWrites<T>(kind: string, id: string, action: (current: Persisted) => Promise<T>): Promise<T> {
  const state = records.get(recordKey(kind, id));
  if (!state) throw new Error('Reload the workspace entity before this action.');
  await state.queue; assertWorkspaceGeneration(state.generation); if (state.error) throw state.error;
  const result = await action(state.value); assertWorkspaceGeneration(state.generation); return result;
}
export async function flushEntityWrites(): Promise<void> {
  await Promise.all([...records.values()].map(value => value.queue));
  const failed = [...records.values()].find(value => value.error);
  if (failed) throw failed.error;
}
/** Explicit user retry: read the new entity version, then replay only the retained field edits. */
export async function retryEntityWrites(): Promise<void> {
  const ordered = [...records.entries()].sort(([left], [right]) => Number(left.startsWith('database:')) - Number(right.startsWith('database:')));
  for (const [, state] of ordered) {
    await state.queue;
    if (!state.error) continue;
    assertWorkspaceGeneration(state.generation);
    const fresh = await state.read(); assertWorkspaceGeneration(state.generation); token(fresh.updatedAt); state.value = fresh; state.error = null;
    while (state.pending.length) {
      const next = state.pending[0];
      try { assertWorkspaceGeneration(state.generation); const saved = await next.send(state.value); assertWorkspaceGeneration(state.generation); token(saved.updatedAt); state.value = saved; rememberVersion(state, saved); state.pending.shift(); }
      catch (error) { state.error = error; throw error; }
    }
  }
}
export async function discardEntityWrites(): Promise<void> {
  for (const state of records.values()) {
    await state.queue;
    if (!state.error) continue;
    assertWorkspaceGeneration(state.generation);
    const fresh = await state.read(); assertWorkspaceGeneration(state.generation); token(fresh.updatedAt); state.value = fresh; state.pending = []; state.error = null;
  }
}
