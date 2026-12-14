import { padRequest as request } from './padStore';
import type { PadBinding, PadCodeDiagnostic, PadDiagram, PadNoteSummary, PadSnapshot, PadTemplate } from './types';
import { record, stringValue } from './types';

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
  validate: (source: string) => request<{diagnostics?: PadCodeDiagnostic[]; valid?: boolean}>('canvas.dsl.validate', { source }),
  compile: (source: string, existingXml: string) => request<unknown>('canvas.dsl.compile', { source, existingXml, xmlContent: existingXml }),
  toDSL: async (xmlContent: string, title?: string, isCurrent?: () => boolean): Promise<string> => {
    const result = await request<unknown>('canvas.xml.decode', { xml: xmlContent });
    if (isCurrent?.() === false) return '';
    const decoded = record(result);
    const source = stringValue(decoded.source, stringValue(decoded.dsl));
    if (source && !title) return source;
    // Draw.io stores page names in the XML. The Pad title belongs to its catalog entry.
    const document = record(decoded.document ?? result);
    const formatted = await request<unknown>('canvas.dsl.format', { document: title ? { ...document, title } : document });
    const text = typeof formatted === 'string' ? formatted : stringValue(record(formatted).source, stringValue(record(formatted).dsl));
    if (!text) throw new Error('The canvas service did not return formatted DSL.');
    return text;
  },
  templates: async (): Promise<PadTemplate[]> => {
    const result = await request<unknown>('canvas.dsl.template');
    const items = Array.isArray(result) ? result : record(result).templates;
    if (!Array.isArray(items)) throw new Error('The canvas service did not return a template list.');
    return items.map((item: unknown) => {
      const value = record(item);
      const id = stringValue(value.id, stringValue(value.name, stringValue(value.rawValue)));
      return { id, name: stringValue(value.name, id), kind: stringValue(value.kind), source: stringValue(value.dsl) || undefined };
    }).filter((item) => item.id && item.kind === 'diagram');
  },
  template: (name: string) => request<unknown>('canvas.dsl.template', { name }),
  svg: (source: string) => request<unknown>('canvas.dsl.svg', { source }),
};
