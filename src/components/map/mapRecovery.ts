import { mapApi } from './mapApi';
import { getTopicBinding, walkTopics } from './mindmapTypes';
import type { DetachedNote, MapDocument } from './types';

export interface MapSnapshot { map: MapDocument; notes: DetachedNote[] }
export const snapshotMap = (map: MapDocument, notes: DetachedNote[]): MapSnapshot => {
  const referenced = new Set<string>();
  for (const node of map.nodes) {
    if (node.noteBinding.kind === 'detachedMapNote') referenced.add(node.noteBinding.mapNoteId.toUpperCase());
  }
  const collectTopic = (topic: Parameters<typeof getTopicBinding>[0]) => {
    const binding = getTopicBinding(topic);
    if (binding.kind === 'detachedMapNote') referenced.add(binding.mapNoteId.toUpperCase());
  };
  if (map.mindmap?.root) walkTopics(map.mindmap.root, collectTopic);
  for (const floating of map.mindmap?.floating ?? []) walkTopics(floating, collectTopic);
  return structuredClone({ map, notes: notes.filter(note => referenced.has(note.id.toUpperCase())) });
};

/** Core copies the graph and real owned assets in one SQL/file transaction. */
export const copyMapDraft = (draft: MapSnapshot, title: string): Promise<MapDocument> =>
  mapApi.copyDraft(draft.map, draft.notes, title);
