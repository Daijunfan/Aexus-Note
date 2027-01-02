import { useMemo, useRef, useSyncExternalStore } from 'react';
import { request } from '../../api';
import type { RequestPayload } from '../../api';
import { registerWorkspaceFlush } from '../../store/transitions';

let generation = 0;
const listeners = new Set<() => void>();
const pending = new Set<Promise<unknown>>();
export function trackMapOperation<T>(operation: Promise<T>): Promise<T> {
  pending.add(operation);
  void operation.then(() => pending.delete(operation), () => pending.delete(operation));
  return operation;
}
registerWorkspaceFlush(() => {
  if (pending.size === 0) return;
  const expected = generation;
  return (async () => {
    while (expected === generation && pending.size > 0) await Promise.allSettled([...pending]);
  })();
}, { priority: -100 });
if (typeof window !== 'undefined') window.addEventListener('aexus:store-replaced', () => {
  generation += 1; pending.clear();
  [...listeners].forEach(listener => listener());
});

export class MapStoreReplacedError extends Error {
  constructor() { super('The workspace was replaced; the previous Map operation was cancelled.'); this.name = 'MapStoreReplacedError'; }
}
export const mapStoreGeneration = (): number => generation;
export const isMapStoreCurrent = (expected: number): boolean => expected === generation;
export function assertMapStoreCurrent(expected: number): void {
  if (!isMapStoreCurrent(expected)) throw new MapStoreReplacedError();
}
export function subscribeMapStore(listener: () => void): () => void {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}
export const useMapStoreGeneration = (): number => useSyncExternalStore(subscribeMapStore, mapStoreGeneration, mapStoreGeneration);

function isReadOnlyMapOperation(operation: string): boolean {
  return /(?:^|\.)(?:get|list|findByNote|layout|svg|serialize|parse|export)$/.test(operation)
    || operation === 'note.links'
    || operation === 'note.backlinks';
}

export function mapRequest<T = unknown>(operation: string, payload: RequestPayload = {}): Promise<T> {
  const expected = generation;
  const task = request<T>(operation, payload).then(result => {
    assertMapStoreCurrent(expected);
    return result;
  });
  return isReadOnlyMapOperation(operation) ? task : trackMapOperation(task);
}

/** A mounted owner may never write or publish results into a replacement store. */
export function useMapStoreLease() {
  const expected = useRef(generation).current;
  return useMemo(() => ({
    current: () => isMapStoreCurrent(expected),
    assert: () => assertMapStoreCurrent(expected),
    request: async <T = unknown>(operation: string, payload: RequestPayload = {}): Promise<T> => {
      assertMapStoreCurrent(expected);
      const result = await mapRequest<T>(operation, payload);
      assertMapStoreCurrent(expected);
      return result;
    },
  }), [expected]);
}
