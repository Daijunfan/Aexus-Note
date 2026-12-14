import { countSheetTopics } from './mindmapTypes';
import type { MapDocument, MapSummary } from './types';

const listeners = new Set<(summary: MapSummary, previousVersion: number) => void>();
export function publishMapSummary(map: MapDocument, previousVersion: number): void {
  const nodeCount = map.mapKind === 'mindmap' ? countSheetTopics(map.mindmap).topics : map.nodes.length;
  const summary: MapSummary = {
    id: map.id, title: map.title, folderId: map.folderId, parentMapId: map.parentMapId ?? null,
    mapKind: map.mapKind ?? 'topology', sortOrder: map.sortOrder,
    createdAt: map.createdAt, updatedAt: map.updatedAt, nodeCount, edgeCount: map.edges.length,
  };
  listeners.forEach(listener => listener(summary, previousVersion));
}
export function subscribeMapSummaries(listener: (summary: MapSummary, previousVersion: number) => void): () => void {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}
export function mergeMapSummaries(current: MapSummary[], received: MapSummary[]): MapSummary[] {
  const known = new Map(current.map(map => [map.id, map]));
  return received.map(map => {
    const previous = known.get(map.id);
    return previous && previous.updatedAt > map.updatedAt ? previous : map;
  });
}
