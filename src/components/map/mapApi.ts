import { isEnglishDocument } from '../common/useLanguage';
import { mapRequest as request } from './storeLifetime';
import { publishMapSummary } from './metadata';
import type { DetachedNote, MapDocument, MapFolder, MapNode, MapSummary, NoteBinding, NoteSummary, ParsedTopology } from './types';

export type MapPatch = Partial<Pick<MapDocument, 'title' | 'folderId' | 'nodes' | 'edges' | 'sortOrder'>>;
export function requireEntityToken(updatedAt: unknown): number {
  if (typeof updatedAt !== 'number' || !Number.isFinite(updatedAt)) {
    throw new Error(isEnglishDocument()
      ? 'Reload the entity before editing: its version token is unavailable.'
      : '请先重新载入实体再编辑：缺少有效版本标记。');
  }
  return updatedAt;
}
function normalizeBinding(binding: NoteBinding | undefined): NoteBinding {
  if (binding?.kind === 'linkedNote' && binding.noteId) return binding;
  if (binding?.kind === 'detachedMapNote' && binding.mapNoteId) return binding;
  return { kind: 'none' };
}
function normalizeMap(document: MapDocument): MapDocument {
  return {
    ...document, folderId: document.folderId ?? null,
    nodes: (document.nodes ?? []).map(node => ({
      ...node, x: Number.isFinite(node.x) ? node.x : 0, y: Number.isFinite(node.y) ? node.y : 0,
      colorHex: node.colorHex ?? null, noteBinding: normalizeBinding(node.noteBinding),
    })),
    edges: (document.edges ?? []).map(edge => ({
      ...edge, label: edge.label ?? '', style: edge.style ?? 'solid',
      arrowStyle: edge.arrowStyle ?? 'directed', colorHex: edge.colorHex ?? null,
    })),
  };
}
export const mapApi = {
  list: (): Promise<MapSummary[]> => request('topology.list'),
  allDocuments: async (): Promise<MapDocument[]> => {
    const summaries = await request<MapSummary[]>('topology.list');
    return Promise.all(summaries.map(async summary => normalizeMap(await request<MapDocument>('topology.get', { id: summary.id }))));
  },
  get: async (id: string): Promise<MapDocument> => normalizeMap(await request<MapDocument>('topology.get', { id })),
  findByNote: async (noteId: string): Promise<MapDocument | null> => {
    const raw = await request<MapDocument | null>('topology.findByNote', { noteId });
    return raw ? normalizeMap(raw) : null;
  },
  create: async (title: string, folderId: string | null = null): Promise<MapDocument> =>
    normalizeMap(await request<MapDocument>('topology.create', { title, folderId, nodes: [], edges: [] })),
  patch: async (id: string, patch: MapPatch, expectedUpdatedAt: number): Promise<MapDocument> => {
    const saved = normalizeMap(await request<MapDocument>('topology.update', { id, ...patch, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }));
    publishMapSummary(saved, expectedUpdatedAt); return saved;
  },
  copyDraft: async (map: MapDocument, notes: DetachedNote[], title: string): Promise<MapDocument> =>
    normalizeMap(await request<MapDocument>('topology.copyDraft', { map, notes, title })),
  duplicate: async (id: string, title?: string): Promise<MapDocument> =>
    normalizeMap(await request<MapDocument>('topology.duplicate', { id, ...(title ? { title } : {}) })),
  remove: (id: string, expectedUpdatedAt: number): Promise<unknown> =>
    request('topology.delete', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  folders: (): Promise<MapFolder[]> => request('topology.folder.list'),
  createFolder: (name: string, parentId: string | null): Promise<MapFolder> => request('topology.folder.create', { name, parentId }),
  renameFolder: (id: string, name: string, expectedUpdatedAt: number): Promise<MapFolder> =>
    request('topology.folder.update', { id, name, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  moveFolder: (id: string, parentId: string | null, expectedUpdatedAt: number): Promise<MapFolder> =>
    request('topology.folder.update', { id, parentId, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  removeFolder: (id: string, expectedUpdatedAt: number): Promise<unknown> =>
    request('topology.folder.delete', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  notes: (): Promise<NoteSummary[]> => request('note.list', { projection: 'sidebar' }),
  createNote: (title: string): Promise<NoteSummary> => request('note.create', { title, text: title }),
  detachedNotes: (mapId?: string): Promise<DetachedNote[]> => request('topology.detached.list', mapId ? { mapId } : {}),
  detachedNote: (id: string): Promise<DetachedNote> => request('topology.detached.get', { id }),
  referencedDetached: async (map: MapDocument): Promise<DetachedNote[]> => {
    const ids = new Set(map.nodes.flatMap(node => node.noteBinding.kind === 'detachedMapNote' ? [node.noteBinding.mapNoteId] : []));
    if (!ids.size) return [];
    const listed = await request<DetachedNote[]>('topology.detached.list', { mapId: map.id });
    const byId = new Map<string, DetachedNote>();
    for (const note of listed) {
      if (ids.has(note.id)) byId.set(note.id, note);
    }
    const missing = [...ids].filter(id => !byId.has(id));
    if (missing.length) {
      const settled = await Promise.allSettled(missing.map(id => request<DetachedNote>('topology.detached.get', { id })));
      for (const result of settled) {
        if (result.status === 'fulfilled') byId.set(result.value.id, result.value);
      }
    }
    return [...ids].map(id => byId.get(id)).filter((note): note is DetachedNote => Boolean(note));
  },
  createDetached: (mapId: string, title: string, document?: unknown, id?: string): Promise<DetachedNote> =>
    request('topology.detached.create', { mapId, title, ...(document === undefined ? {} : { document }), ...(id ? { id } : {}) }),
  saveDetached: (id: string, document: unknown, expectedUpdatedAt: number): Promise<DetachedNote> =>
    request('topology.detached.update', { id, document, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  restoreDetached: (id: string, expectedUpdatedAt: number): Promise<DetachedNote> =>
    request('topology.detached.restore', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  retainDetached: (id: string, expectedUpdatedAt: number): Promise<unknown> =>
    request('topology.detached.delete', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt), ifUnreferenced: true, preserveForUndo: true }),
  removeDetached: (id: string, expectedUpdatedAt: number): Promise<unknown> =>
    request('topology.detached.delete', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt), ifUnreferenced: true }),
  parseCode: (source: string, existingMap: MapDocument | null, notes: NoteSummary[]): Promise<ParsedTopology> =>
    request('topology.dsl.parse', { source, existingMap, noteIdsByTitle: Object.fromEntries(notes.map(note => [note.title, note.id])) }),
  serializeCode: (map: MapDocument, notes: NoteSummary[]): Promise<{ code: string }> =>
    // A masked label is not a note name. The serializer falls back to note-id
    // so a real note named "Locked Note" cannot take over this binding.
    request('topology.dsl.serialize', { map, noteTitlesById: Object.fromEntries(notes
      .filter(note => !note.isRedacted && !note.isDeleted && !note.isLocked)
      .map(note => [note.id, note.title])) }),
  layout: (document: MapDocument): Promise<{ nodes: MapNode[] }> =>
    request('graph.layout', { mode: 'topology', nodes: document.nodes, edges: document.edges }),
};
export function errorText(error: unknown): string {
  return error instanceof Error ? error.message : typeof error === 'string' ? error : (JSON.stringify(error) ?? String(error));
}
