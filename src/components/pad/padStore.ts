import { request } from '../../api';
import { registerWorkspaceFlush } from '../../store/transitions';

let generation = 0;
const active = new Set<Promise<unknown>>();
if (typeof window !== 'undefined') window.addEventListener('aexus:store-replaced', () => { generation += 1; });

export function padStoreVersion(): number { return generation; }

export function assertPadStore(version: number): void {
  if (version !== generation) throw new Error('The note store was replaced; this previous session is no longer active.');
}

/** Tasks here must not enter a write barrier: the barrier waits for them first. */
export function trackPadTask<T>(task: () => Promise<T>): Promise<T> {
  const pending = task();
  active.add(pending);
  void pending.then(() => { active.delete(pending); }, () => { active.delete(pending); });
  return pending;
}

registerWorkspaceFlush(() => {
  if (!active.size) return;
  return (async () => {
    while (active.size) await Promise.allSettled([...active]);
  })();
}, { priority: -100 });

/** Ignore replies from the previous database; callers must not continue that write chain. */
export function padRequest<T = unknown>(operation: string, payload: Record<string, unknown> = {}): Promise<T> {
  const version = generation;
  return trackPadTask(async () => {
    const value = await request<T>(operation, payload);
    assertPadStore(version);
    return value;
  });
}
