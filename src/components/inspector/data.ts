import { request } from '../../api';
import { array, cssColor, folderColor, number, object, string } from './models';
import type { FolderInfo, NoteRelations, NoteVersion, PadBinding, RelatedNote, StudioLink } from './models';

function list(value: unknown, label: string): unknown[] {
  if (!Array.isArray(value)) throw new Error(`${label}返回的数据格式不正确`);
  return value;
}

export async function loadFolders(): Promise<FolderInfo[]> {
  return list(await request<unknown>('folder.list'), '文件夹').map((value) => {
    const folder = object(value);
    return { id: string(folder.id), name: string(folder.name), colorHex: folderColor(string(folder.id), folder.colorHex) };
  }).filter((folder) => folder.id);
}

export async function loadVersions(noteId: string): Promise<NoteVersion[]> {
  return list(await request<unknown>('note.history', { id: noteId }), '版本历史').map((value) => {
    const version = object(value);
    return {
      id: string(version.id), title: string(version.title), plainText: string(version.plainText),
      reason: string(version.reason), createdAt: number(version.createdAt),
    };
  }).filter((version) => version.id).sort((a, b) => b.createdAt - a.createdAt);
}

/** The note response already includes the visible endpoints of both link sets. */
export function relatedNotes(outgoing: unknown, incoming: unknown, folders: FolderInfo[]): NoteRelations {
  const colors = new Map(folders.map(folder => [folder.id, folder.colorHex]));
  const neighbors = (links: unknown, key: 'targetNoteId' | 'sourceNoteId') => {
    const notes = new Map<string, RelatedNote>();
    for (const value of array(links)) {
      const link = object(value);
      const id = string(link[key]), folderId = string(link.relatedFolderId);
      if (id) notes.set(id, { id, folderId, title: string(link.relatedTitle), contextSnippet: string(link.contextSnippet),
        colorHex: colors.get(folderId) ?? folderColor(folderId) });
    }
    return [...notes.values()];
  };
  return { outgoing: neighbors(outgoing, 'targetNoteId'), backlinks: neighbors(incoming, 'sourceNoteId') };
}

const endpointOperations: Record<string, string> = {
  note: 'note.get', notes: 'note.get', blockPage: 'pages.get', notion: 'pages.get', page: 'pages.get',
  workspaceDatabase: 'workspace.database.get', database: 'workspace.database.get',
  workspaceItem: 'workspace.item.get', item: 'workspace.item.get',
  drawioDiagram: 'canvas.get', drawio: 'canvas.get', canvas: 'canvas.get',
  topologyMap: 'topology.get', topology: 'topology.get', map: 'topology.get',
};
const kindNames: Record<string, string> = {
  note: '笔记', blockPage: '块页面', workspaceDatabase: '数据库', workspaceItem: '数据库条目',
  mindMap: '思维导图', mindMapNode: '导图主题', drawioDiagram: 'Pad 节点流图', topology: 'Map 图谱',
};

export async function loadStudios(noteId: string): Promise<StudioLink[]> {
  const raw = list(await request<unknown>('cross-link.list', { entityKind: 'note', entityId: noteId }), '关联工作区');
  const resolved = await Promise.all(raw.map(async (value): Promise<StudioLink | null> => {
    const link = object(value);
    const sourceIsNote = string(link.sourceId) === noteId && ['note', 'notes'].includes(string(link.sourceKind));
    const targetIsNote = string(link.targetId) === noteId && ['note', 'notes'].includes(string(link.targetKind));
    if (!sourceIsNote && !targetIsNote) return null;
    const kind = string(sourceIsNote ? link.targetKind : link.sourceKind);
    const entityId = string(sourceIsNote ? link.targetId : link.sourceId);
    if (!entityId) return null;
    const operation = endpointOperations[kind];
    const entity = operation ? object(await request<unknown>(operation, { id: entityId })) : {};
    if (entity.isDeleted === true || entity.isLocked === true) return null;
    return {
      id: string(link.id, `${kind}:${entityId}`), kind, entityId,
      subId: string(sourceIsNote ? link.targetSubId : link.sourceSubId) || undefined,
      containerId: string(entity.databaseId) || undefined,
      title: string(entity.title) || string(link.title) || string(link.label) || kindNames[kind] || '关联内容',
    };
  }));
  return resolved.filter((link): link is StudioLink => link !== null);
}

export async function loadPadBindings(noteId: string): Promise<PadBinding[]> {
  const raw = list(await request<unknown>('canvas.binding.list', { noteId }), 'Pad 关联');
  return raw.flatMap((value): PadBinding[] => {
    const binding = object(value);
    const diagramId = string(binding.diagramId);
    if (string(binding.noteId) !== noteId || !diagramId) return [];
    const pageId = string(binding.pageId);
    const cellId = string(binding.cellId);
    return [{ id: `${diagramId}:${pageId}:${cellId}`, diagramId, pageId, cellId,
      cellLabel: string(binding.cellLabel), diagramTitle: string(binding.diagramTitle, '无标题节点流图'),
      accentHex: cssColor(binding.diagramAccentHex) }];
  });
}

export function normalizeTagsResult(value: unknown): string[] {
  return array(object(value).tags).filter((tag): tag is string => typeof tag === 'string');
}
