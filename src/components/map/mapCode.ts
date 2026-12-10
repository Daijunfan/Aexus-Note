import { errorText, mapApi } from './mapApi';
import type { DetachedNote, MapDocument, ParsedTopology } from './types';
import { assertMapStoreCurrent, mapStoreGeneration } from './storeLifetime';

export async function materializeCodeNotes(map: MapDocument, parsed: ParsedTopology, onCreated?: (note: DetachedNote) => void): Promise<MapDocument> {
  const generation = mapStoreGeneration();
  const nodes = [...parsed.nodes];
  const created: DetachedNote[] = [];
  try {
    for (const nodeId of new Set(parsed.nodeIdsNeedingDetachedNote)) {
      const index = nodes.findIndex(node => node.id === nodeId);
      const node = nodes[index];
      if (!node) continue;
      const detached = await mapApi.createDetached(map.id, node.title);
      created.push(detached);
      nodes[index] = { ...node, noteBinding: { kind: 'detachedMapNote', mapNoteId: detached.id } };
    }
  } catch (cause) {
    assertMapStoreCurrent(generation);
    const failures: string[] = [];
    for (const note of created) {
      assertMapStoreCurrent(generation);
      try { await mapApi.removeDetached(note.id, note.updatedAt); }
      catch (cleanup) { failures.push(note.id + ': ' + errorText(cleanup)); }
    }
    if (failures.length) throw new Error(errorText(cause) + '\n' + failures.join('\n'));
    throw cause;
  }
  created.forEach(note => onCreated?.(note));
  return { ...map, title: parsed.title?.trim() || map.title, nodes, edges: parsed.edges };
}

export async function createMapFromCode(parsed: ParsedTopology, folderId: string | null, fallbackTitle: string): Promise<MapDocument> {
  const generation = mapStoreGeneration();
  const created = await mapApi.create(parsed.title?.trim() || fallbackTitle, folderId);
  try {
    const next = await materializeCodeNotes(created, parsed);
    return await mapApi.patch(created.id, { title: next.title, nodes: next.nodes, edges: next.edges }, created.updatedAt);
  } catch (cause) {
    assertMapStoreCurrent(generation);
    try { await mapApi.remove(created.id, created.updatedAt); }
    catch (cleanup) {
      throw new Error(errorText(cause) + '\nA partially created map was retained (' + created.id + '): ' + errorText(cleanup));
    }
    throw cause;
  }
}
