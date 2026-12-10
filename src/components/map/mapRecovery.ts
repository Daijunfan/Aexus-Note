import { mapApi } from './mapApi';
import type { DetachedNote, MapDocument } from './types';

export interface MapSnapshot { map: MapDocument; notes: DetachedNote[] }
export const snapshotMap = (map: MapDocument, notes: DetachedNote[]): MapSnapshot => {
  const referenced = new Set(map.nodes.flatMap(node => node.noteBinding.kind === 'detachedMapNote' ? [node.noteBinding.mapNoteId] : []));
  return structuredClone({ map, notes: notes.filter(note => referenced.has(note.id)) });
};

/** Core copies the graph and real owned assets in one SQL/file transaction. */
export const copyMapDraft = (draft: MapSnapshot, title: string): Promise<MapDocument> =>
  mapApi.copyDraft(draft.map, draft.notes, title);
