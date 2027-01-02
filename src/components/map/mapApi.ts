import { loadLibrary } from '../sidebar/sidebarApi';
import { indexTree, itemKey } from '../sidebar/model';
import { isEnglishDocument } from '../common/useLanguage';
import { mapRequest as request, subscribeMapStore } from './storeLifetime';
import { publishMapSummary } from './metadata';
import type { DetachedNote, MapDocument, MapFolder, MapKind, MapNode, MapSummary, NoteBinding, NoteSummary, ParsedTopology } from './types';
import { getTopicBinding, walkTopics } from './mindmapTypes';
import type { MindSheet, MindSheetLayout } from './mindmapTypes';

export type MapPatch = Partial<Pick<MapDocument, 'title' | 'folderId' | 'parentMapId' | 'mapKind' | 'nodes' | 'edges' | 'mindmap' | 'sortOrder'>>;
export function requireEntityToken(updatedAt: unknown): number {
  if (typeof updatedAt !== 'number' || !Number.isFinite(updatedAt)) {
    throw new Error(isEnglishDocument()
      ? 'Reload the entity before editing: its version token is unavailable.'
      : '请先重新载入实体再编辑：缺少有效版本标记。');
  }
  return updatedAt;
}
function normalizeBinding(binding: NoteBinding | { kind: 'note'; noteId: string } | undefined): NoteBinding {
  // Topology documents can use either spelling for a workspace note.
  if (binding?.kind === 'note' && binding.noteId) return { kind: 'linkedNote', noteId: binding.noteId };
  if (binding?.kind === 'linkedNote' && binding.noteId) return binding;
  if (binding?.kind === 'detachedMapNote' && binding.mapNoteId) return binding;
  return { kind: 'none' };
}
function normalizeMap(document: MapDocument): MapDocument {
  return {
    ...document,
    folderId: document.folderId ?? null,
    parentMapId: document.parentMapId ?? null,
    mapKind: document.mapKind === 'mindmap' ? 'mindmap' : 'topology',
    mindmap: document.mindmap ?? null,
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
export const detachedIds = (map: MapDocument): Set<string> => {
  const ids = new Set(map.nodes.flatMap(node =>
    node.noteBinding.kind === 'detachedMapNote' ? [node.noteBinding.mapNoteId.toUpperCase()] : []));
  const collect = (topic: Parameters<typeof getTopicBinding>[0]) => {
    const b = getTopicBinding(topic);
    if (b.kind === 'detachedMapNote') ids.add(b.mapNoteId.toUpperCase());
  };
  if (map.mindmap?.root) walkTopics(map.mindmap.root, collect);
  for (const floating of map.mindmap?.floating ?? []) walkTopics(floating, collect);
  return ids;
};
// Sidebar renames and moves also use topology.update. Keep the editor's
// retention list on those writes until the owning history is released.
const retainedByMap = new Map<string, string[]>();
subscribeMapStore(() => retainedByMap.clear());

function unsupportedHistoryOperation(error: unknown) {
  return /unknown detached note operation|(?:unknown|unsupported).*topology\.detached\.(?:restore|prune)/i.test(errorText(error));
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
  create: async (
    title: string,
    folderId: string | null = null,
    options?: { parentMapId?: string | null; mapKind?: MapKind; mindmap?: MindSheet | null },
  ): Promise<MapDocument> =>
    normalizeMap(await request<MapDocument>('topology.create', {
      title,
      folderId,
      ...(options?.parentMapId ? { parentMapId: options.parentMapId } : {}),
      mapKind: options?.mapKind ?? 'topology',
      ...(options?.mindmap ? { mindmap: options.mindmap } : {}),
      nodes: [],
      edges: [],
    })),
  reorder: (orderedIds: string[]): Promise<unknown> => request('topology.reorder', { orderedIds }),
  patch: async (id: string, patch: MapPatch, expectedUpdatedAt: number, retainDetachedIds = retainedByMap.get(id)): Promise<MapDocument> => {
    const saved = normalizeMap(await request<MapDocument>('topology.update', {
      id, ...patch, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt), retainDetachedIds,
    }));
    if (retainDetachedIds?.length) retainedByMap.set(id, retainDetachedIds);
    else retainedByMap.delete(id);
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
  reorderFolder: (id: string, parentId: string | null, sortOrder: number, expectedUpdatedAt: number): Promise<MapFolder> =>
    request('topology.folder.update', { id, parentId, sortOrder, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  removeFolder: (id: string, expectedUpdatedAt: number): Promise<unknown> =>
    request('topology.folder.delete', { id, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  notes: async (): Promise<NoteSummary[]> => {
    const library = await loadLibrary();
    const tree = indexTree(library);
    const names = new Map(library.folders.map(f => [itemKey('folder', f.id), f.name]));
    for (const [key, entry] of tree.entries) names.set(key, entry.isLocked ? '🔒' : entry.title);
    return library.notes.map(note => {
      const { id, title, isLocked, isDeleted } = note;
      const isUnlocked = Boolean((note as { isUnlocked?: unknown }).isUnlocked);
      const path = [...tree.ancestorsOf(itemKey('notes', id))].reverse().map(key => names.get(key)).filter(Boolean).join(' / ');
      return { id, title, isLocked, ...(isUnlocked ? { isUnlocked } : {}), isDeleted, path };
    });
  },
  createNote: (title: string): Promise<NoteSummary> => request('note.create', { title, text: title }),
  detachedNotes: (mapId?: string): Promise<DetachedNote[]> => request('topology.detached.list', mapId ? { mapId } : {}),
  detachedNote: (id: string): Promise<DetachedNote> => request('topology.detached.get', { id }),
  referencedDetached: async (map: MapDocument): Promise<DetachedNote[]> => {
    const ids = detachedIds(map);
    if (!ids.size) return [];
    const listed = await request<DetachedNote[]>('topology.detached.list', { mapId: map.id });
    const byId = new Map<string, DetachedNote>();
    for (const note of listed) {
      const upper = note.id.toUpperCase();
      if (ids.has(upper)) byId.set(upper, note);
    }
    // Preserve original casing from map bindings when fetching any un-listed detached notes.
    const rawIdsByUpper = new Map<string, string>();
    for (const node of map.nodes) {
      if (node.noteBinding.kind === 'detachedMapNote') rawIdsByUpper.set(node.noteBinding.mapNoteId.toUpperCase(), node.noteBinding.mapNoteId);
    }
    const collectRaw = (topic: Parameters<typeof getTopicBinding>[0]) => {
      const b = getTopicBinding(topic);
      if (b.kind === 'detachedMapNote') rawIdsByUpper.set(b.mapNoteId.toUpperCase(), b.mapNoteId);
    };
    if (map.mindmap?.root) walkTopics(map.mindmap.root, collectRaw);
    for (const floating of map.mindmap?.floating ?? []) walkTopics(floating, collectRaw);
    const missing = [...ids].filter(upper => !byId.has(upper));
    if (missing.length) {
      const settled = await Promise.allSettled(
        missing.map(upper => request<DetachedNote>('topology.detached.get', { id: rawIdsByUpper.get(upper) ?? upper })),
      );
      for (const result of settled) {
        if (result.status === 'fulfilled') byId.set(result.value.id.toUpperCase(), result.value);
      }
    }
    return [...ids].map(upper => byId.get(upper)).filter((note): note is DetachedNote => Boolean(note));
  },
  promoteDetachedToNote: async (params: { mapId: string; nodeId?: string; detachedId?: string; folderId?: string | null }): Promise<{ note: NoteSummary; map: MapDocument }> => {
    const result = await request<{ note: NoteSummary; map: MapDocument }>('topology.detached.promoteToNote', params);
    return { note: result.note, map: normalizeMap(result.map) };
  },
  createDetached: (mapId: string, title: string, document?: unknown, id?: string): Promise<DetachedNote> =>
    request('topology.detached.create', { mapId, title, ...(document === undefined ? {} : { document }), ...(id ? { id } : {}) }),
  restoreDetached: async (id: string): Promise<DetachedNote | null> => {
    try { return await request<DetachedNote>('topology.detached.restore', { id }); }
    catch (error) {
      if (unsupportedHistoryOperation(error)) return null;
      throw error;
    }
  },
  pruneDetached: async (mapId: string): Promise<void> => {
    retainedByMap.delete(mapId);
    try { await request('topology.detached.prune', { mapId }); }
    catch (error) { if (!unsupportedHistoryOperation(error)) throw error; }
  },
  saveDetached: (id: string, document: unknown, expectedUpdatedAt: number): Promise<DetachedNote> =>
    request('topology.detached.update', { id, document, expectedUpdatedAt: requireEntityToken(expectedUpdatedAt) }),
  removeDetached: (id: string, expectedUpdatedAt: number): Promise<{ deleted: boolean }> =>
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
  mindLayout: (sheet: MindSheet, options?: { dark?: boolean; hostPaper?: string; hostInk?: string }): Promise<MindSheetLayout> =>
    request('mind.layout', { sheet, ...options }),
  mindExportSvg: (sheet: MindSheet, dark = false): Promise<{ svg: string }> =>
    request('mind.svg', { sheet, dark }),
  mindExportXmind: (sheet: MindSheet): Promise<{ base64: string }> =>
    request('mind.xmind.export', { sheet }),
  mindImportXmind: (base64: string): Promise<{ workbook: { sheets: MindSheet[] } }> =>
    request('mind.xmind.import', { base64 }),
  mindSerializeCode: (sheet: MindSheet, format: 'markdown' | 'mermaid' = 'markdown'): Promise<{ text: string }> =>
    request('mind.livecode.serialize', { sheet, format }),
  mindParseCode: (text: string, format: 'markdown' | 'mermaid' = 'markdown', existingSheet?: MindSheet): Promise<{ sheet: MindSheet }> =>
    request('mind.livecode.parse', { text, format, ...(existingSheet ? { existingSheet } : {}) }),
};
export function errorText(error: unknown): string {
  return error instanceof Error ? error.message : typeof error === 'string' ? error : (JSON.stringify(error) ?? String(error));
}
