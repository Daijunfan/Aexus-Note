import { padRequest as request } from './padStore';
import type { PadBinding, PadDiagram, PadNoteSummary, PadSnapshot } from './types';

export const padApi = {
  list: () => request<PadDiagram[]>('canvas.list'),
  get: (id: string) => request<PadDiagram>('canvas.get', { id }),
  // Core supplies DrawioDiagram.blankXML and the native square.on.circle identity.
  create: (title: string, padFolderId?: string | null, folderId?: string | null, parentDiagramId?: string | null) =>
    request<PadDiagram>('canvas.create', {
      title, padFolderId, folderId,
      ...(parentDiagramId ? { parentDiagramId } : {}),
      autoBindNewNodes: false, syncEdgesToNoteLinks: false,
    }),
  createCodeDiagram: (
    title: string,
    diagramType: string,
    codeSource: string,
    padFolderId?: string | null,
    parentDiagramId?: string | null,
  ) =>
    request<PadDiagram>('canvas.create', {
      title,
      padFolderId,
      ...(parentDiagramId ? { parentDiagramId } : {}),
      padKind: 'code',
      diagramType,
      codeSource,
      autoBindNewNodes: false,
      syncEdgesToNoteLinks: false,
    }),
  reorder: (orderedIds: string[]) => request<PadDiagram[]>('canvas.reorder', { orderedIds }),
  update: (id: string, patch: Partial<PadDiagram>, expectedUpdatedAt: number) => request<PadDiagram>('canvas.update', { ...patch, id, expectedUpdatedAt }),
  remove: (id: string, expectedUpdatedAt: number) => request<{deleted: boolean; id: string}>('canvas.delete', { id, expectedUpdatedAt }),
  saveSnapshot: (snapshot: PadSnapshot, expectedUpdatedAt: number) => request<PadDiagram>('canvas.update', { ...snapshot, id: snapshot.diagramId, expectedUpdatedAt }),
  bindings: (id: string) => request<PadBinding[]>('canvas.binding.list', { diagramId: id }),
  notes: (includeDeleted = false) => request<PadNoteSummary[]>('note.list', { includeDeleted, projection: 'sidebar' }),
  note: (id: string) => request<PadNoteSummary>('note.get', { id }),
  createNote: (id: string, title: string, text = '', folderId?: string | null) => request<PadNoteSummary>('note.create', { id, title, text, folderId: folderId ?? null }),
  renameNote: (id: string, title: string, expectedUpdatedAt: number) => request<PadNoteSummary>('note.update', { id, title, expectedUpdatedAt }),
  restoreNote: (id: string, expectedUpdatedAt: number) => request<PadNoteSummary>('note.restore', { id, expectedUpdatedAt }),
  trashNote: (id: string, expectedUpdatedAt: number) => request<unknown>('note.delete', { id, expectedUpdatedAt }),
  detachedNotes: (diagramId: string) => request<PadNoteSummary[]>('canvas.detached.list', { diagramId }),
  detachedNote: (id: string) => request<PadNoteSummary>('canvas.detached.get', { id }),
  createDetachedNote: (diagramId: string, title: string) => request<PadNoteSummary>('canvas.detached.create', { diagramId, title }),
  updateDetachedNote: (id: string, patch: Record<string, unknown>, expectedUpdatedAt: number) => request<PadNoteSummary>('canvas.detached.update', { ...patch, id, expectedUpdatedAt }),
  removeDetachedNote: (id: string, expectedUpdatedAt: number) =>
    request<{deleted: boolean}>('canvas.detached.delete', { id, expectedUpdatedAt, ifUnreferenced: true }),
};
