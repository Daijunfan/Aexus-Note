import { useSyncExternalStore } from 'react';
import { object } from './domain';
import { onWorkspaceReplacement } from './lifecycle';

export interface DatabaseLocation { databaseId: string; itemId?: string; sequence: number }
export interface PageLocation { pageId: string; blockId: string; sequence: number }
interface NavigationHandoff { database: DatabaseLocation | null; page: PageLocation | null }
let sequence = 0;
let handoff: NavigationHandoff = { database: null, page: null };
const listeners = new Set<() => void>();
function publish(next: NavigationHandoff): void { handoff = next; for (const listener of [...listeners]) listener(); }
function subscribe(listener: () => void): () => void { listeners.add(listener); return () => { listeners.delete(listener); }; }
const snapshot = () => handoff;
export function useNavigationHandoff(): NavigationHandoff { return useSyncExternalStore(subscribe, snapshot, snapshot); }
export function consumeDatabaseLocation(value: DatabaseLocation): void {
  if (handoff.database?.sequence === value.sequence) publish({ ...handoff, database: null });
}
export function consumePageLocation(value: PageLocation): void {
  if (handoff.page?.sequence === value.sequence) publish({ ...handoff, page: null });
}
window.addEventListener('aexus:open-database', event => {
  const detail = object((event as CustomEvent<unknown>).detail);
  if (typeof detail.databaseId !== 'string' || !detail.databaseId) return;
  publish({ ...handoff, database: { databaseId: detail.databaseId,
    ...(typeof detail.itemId === 'string' && detail.itemId ? { itemId: detail.itemId } : {}), sequence: ++sequence } });
});
window.addEventListener('aexus:locate-page', event => {
  const detail = object((event as CustomEvent<unknown>).detail);
  if (typeof detail.pageId !== 'string' || !detail.pageId || typeof detail.blockId !== 'string' || !detail.blockId) return;
  publish({ ...handoff, page: { pageId: detail.pageId, blockId: detail.blockId, sequence: ++sequence } });
});
onWorkspaceReplacement(() => publish({ database: null, page: null }));
