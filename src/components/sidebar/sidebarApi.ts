import { request } from '../../api';
import { isEnglishDocument } from '../common/useLanguage';
import type { LibraryData, PageReference, SidebarFolder, SidebarNote, SidebarSmartFolder, SidebarTag, TreeDestination, TreeEntry, TreeKind, TreeRow } from './model';

const errMsg = (zh: string, en: string) => isEnglishDocument() ? en : zh;

type RecordValue = Record<string, unknown>;
function record(value: unknown): RecordValue {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as RecordValue : {};
}
function text(value: unknown, fallback = ''): string { return typeof value === 'string' ? value : fallback; }
function nullableText(value: unknown): string | null { return typeof value === 'string' && value.length > 0 ? value : null; }
function flag(value: unknown): boolean { return value === true || value === 1; }
function number(value: unknown): number { return typeof value === 'number' && Number.isFinite(value) ? value : 0; }
function list(value: unknown, keys: string[] = []): unknown[] {
  if (Array.isArray(value)) return value;
  const object = record(value);
  for (const key of keys) if (Array.isArray(object[key])) return object[key] as unknown[];
  throw new Error(errMsg('侧边栏收到了无效的列表响应。', 'The sidebar received an invalid list response.'));
}
function reference(value: unknown): PageReference | null {
  const object = record(value);
  const id = nullableText(object.id);
  return id && (object.kind === 'notes' || object.kind === 'notion') ? { id, kind: object.kind } : null;
}
function optionalNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}
export function normalizeNote(value: unknown): SidebarNote {
  const object = record(value);
  const id = nullableText(object.id);
  if (!id) throw new Error(errMsg('笔记摘要缺少标识符。', 'A note summary is missing its identifier.'));
  return {
    id, title: text(object.title), snippet: flag(object.isLocked) ? '' : text(object.snippet, text(object.preview)),
    folderId: nullableText(object.folderId), isPinned: flag(object.isPinned), isLocked: flag(object.isLocked),
    isQuickNote: flag(object.isQuickNote), isDeleted: flag(object.isDeleted),
    tags: !flag(object.isLocked) && Array.isArray(object.tags) ? object.tags.filter((tag): tag is string => typeof tag === 'string') : [],
    updatedAt: optionalNumber(object.updatedAt),
  };
}
function normalizeFolder(value: unknown): SidebarFolder {
  const object = record(value);
  const id = nullableText(object.id);
  if (!id) throw new Error(errMsg('文件夹缺少标识符。', 'A folder is missing its identifier.'));
  return { id, name: text(object.name), parentId: nullableText(object.parentId), icon: text(object.icon, 'folder'), colorHex: nullableText(object.colorHex), sortOrder: number(object.sortOrder), updatedAt: optionalNumber(object.updatedAt) };
}
function normalizeEntry(value: unknown): TreeEntry {
  const object = record(value);
  const ref = reference(object.reference) ?? reference(object);
  if (!ref) throw new Error(errMsg('目录条目缺少有效的页面引用。', 'A tree entry is missing a supported page reference.'));
  const parent = reference(object.parent)
    ?? (nullableText(object.parentNoteId) ? { kind: 'notes' as const, id: text(object.parentNoteId) } : null)
    ?? (nullableText(object.parentPageId) ? { kind: 'notion' as const, id: text(object.parentPageId) } : null);
  return { id: ref.id, kind: ref.kind, title: text(object.title), icon: text(object.icon),
    folderId: nullableText(object.folderId), parent, sortOrder: number(object.sortOrder), isDeleted: flag(object.isDeleted), isLocked: flag(object.isLocked), updatedAt: optionalNumber(object.updatedAt) };
}

export async function loadLibrary(sortOptions: RecordValue = {}): Promise<LibraryData> {
  const [tree, snapshot] = await Promise.all([
    request<unknown>('tree.list', { projection: 'sidebar' }),
    request<unknown>('catalog.snapshot', { ...sortOptions, projection: 'sidebar' }),
  ]);
  const catalog = record(snapshot);
  const { folders, notes } = catalog;
  const defaultFolderId = nullableText(catalog.defaultFolderId) ?? nullableText(record(catalog.defaultFolder).id);
  return { entries: list(tree, ['entries', 'items']).map(normalizeEntry),
    folders: list(folders, ['folders', 'items']).map(normalizeFolder),
    notes: list(notes, ['notes', 'items']).map(normalizeNote), defaultFolderId };
}
export async function loadNotes(payload: RecordValue = {}): Promise<SidebarNote[]> {
  return list(await request<unknown>('note.list', payload), ['notes', 'items']).map(normalizeNote);
}
export async function loadTags(): Promise<SidebarTag[]> {
  return list(await request<unknown>('tag.list'), ['tags', 'items']).map(value => {
    if (typeof value === 'string') return { tag: value, count: 0 };
    const object = record(value);
    return { tag: text(object.tag, text(object.name)), count: number(object.count) };
  }).filter(tag => tag.tag.length > 0);
}
export async function loadSmartFolders(): Promise<SidebarSmartFolder[]> {
  return list(await request<unknown>('smart-folder.list'), ['smartFolders', 'items']).map(value => {
    const object = record(value);
    const id = nullableText(object.id);
    if (!id) throw new Error(errMsg('智能文件夹缺少标识符。', 'A smart folder is missing its identifier.'));
    return { id, name: text(object.name), icon: text(object.icon), matchCount: typeof object.matchCount === 'number' ? object.matchCount : null,
      matchMode: object.matchMode === 'any' ? 'any' : 'all', rules: Array.isArray(object.rules) ? object.rules.map(record) : [] };
  });
}
export async function evaluateSmartFolder(id: string): Promise<SidebarNote[]> {
  return list(await request<unknown>('smart-folder.evaluate', { id }), ['notes', 'items', 'matches']).map(normalizeNote);
}
export async function createPage(
  kind: TreeKind,
  destination: TreeDestination,
  title = '',
  document?: unknown,
  extras?: Record<string, unknown>,
): Promise<PageReference> {
  const result = record(await request<unknown>('tree.create', {
    kind,
    title,
    ...destination,
    ...(document === undefined ? {} : { document }),
    ...(extras ?? {}),
  }));
  const ref = reference(result.reference) ?? reference(result) ?? (nullableText(result.id) ? { kind, id: text(result.id) } : null);
  if (!ref) throw new Error(errMsg('新建页面未返回有效标识符。', 'The created page did not include an identifier.'));
  return ref;
}
export async function createFolder(name: string, parentId: string | null): Promise<SidebarFolder> {
  return normalizeFolder(await request<unknown>('folder.create', { name, parentId }));
}
export async function loadRenameRevision(row: TreeRow): Promise<number> {
  const current = record(await request(row.kind === 'notes' ? 'note.get' : 'pages.get', { id: row.id }));
  const revision = current.updatedAt;
  if (typeof revision !== 'number' || !Number.isFinite(revision)) throw new Error(errMsg('当前页面版本不可用，请重新加载后重试。', 'The current page revision is unavailable. Reload and try again.'));
  return revision;
}
export async function renameItem(row: TreeRow, title: string, expectedUpdatedAt?: number): Promise<number | undefined> {
  if (row.kind === 'folder') { await request('folder.update', { id: row.id, name: title }); return undefined; }
  const revision = expectedUpdatedAt ?? await loadRenameRevision(row);
  const saved = record(await request(row.kind === 'notes' ? 'note.update' : 'pages.update', { id: row.id, title, expectedUpdatedAt: revision }));
  const nextRevision = saved.updatedAt;
  if (typeof nextRevision !== 'number' || !Number.isFinite(nextRevision)) throw new Error(errMsg('已保存的页面未返回版本号，请重新加载后再试。', 'The saved page did not include its revision. Reload before continuing.'));
  if (row.kind === 'notion') {
    const [{ normalizePage }, { acknowledgeSideEffect, hasPendingOrFailedWrite }] = await Promise.all([
      import('../workspace/domain'),
      import('../workspace/persistence'),
    ]);
    if (!hasPendingOrFailedWrite('page', row.id)) {
      acknowledgeSideEffect('page', normalizePage(saved));
    }
  }
  return nextRevision;
}
export async function deleteItem(row: TreeRow): Promise<void> {
  const expected = typeof row.updatedAt === 'number' && Number.isFinite(row.updatedAt)
    ? { expectedUpdatedAt: row.updatedAt }
    : {};
  await request(row.kind === 'folder' ? 'folder.delete' : 'tree.delete', { id: row.id, kind: row.kind, ...expected });
}
export async function duplicateItem(row: TreeRow): Promise<PageReference> {
  const result = record(await request<unknown>('tree.duplicate', { id: row.id, kind: row.kind }));
  const ref = reference(result.reference) ?? reference(result)
    ?? (nullableText(result.id) && row.kind !== 'folder' ? { kind: row.kind, id: text(result.id) } : null);
  if (!ref) throw new Error(errMsg('复制的页面未返回有效标识符。', 'The duplicated page did not include an identifier.'));
  return ref;
}
export async function moveItem(source: TreeRow, destination: TreeDestination): Promise<void> {
  if (source.kind === 'folder') {
    if (!('folderId' in destination)) throw new Error(errMsg('文件夹只能移动到其他文件夹中。', 'Folders can only be moved into folders.'));
    await request('folder.move', { id: source.id, parentId: destination.folderId });
  } else await request('tree.move', { id: source.id, kind: source.kind, ...('folderId' in destination ? { parent: null } : {}), ...destination });
}
export async function reorderItem(data: LibraryData, source: TreeRow, sibling: TreeRow, position: 'before' | 'after'): Promise<void> {
  const origin = data.entries.find(entry => entry.id === source.id && entry.kind === source.kind);
  const target = data.entries.find(entry => entry.id === sibling.id && entry.kind === sibling.kind);
  if (!origin || !target) throw new Error(errMsg('只能将页面排序到另一页面旁边。', 'Only pages can be reordered beside another page.'));
  const placement = ({ kind, id, parent, folderId, sortOrder }: TreeEntry) => ({ kind, id, parent, folderId, sortOrder });
  // Resolve the sibling list inside the write transaction, after pending edits have flushed.
  await request('tree.reorder', { source: placement(origin), sibling: placement(target), position });
}
export async function reorderFolder(data: LibraryData, source: TreeRow, sibling: TreeRow, position: 'before' | 'after'): Promise<void> {
  const origin = data.folders.find(folder => folder.id === source.id);
  const target = data.folders.find(folder => folder.id === sibling.id);
  if (!origin || !target) throw new Error(errMsg('只能将文件夹排序到另一文件夹旁边。', 'Only folders can be reordered beside another folder.'));
  const nextParentId = target.parentId ?? null;
  const siblings = data.folders
    .filter(folder => folder.id !== data.defaultFolderId && (folder.parentId ?? null) === nextParentId && folder.id !== origin.id)
    .sort((a, b) => a.sortOrder - b.sortOrder);
  const targetIdx = siblings.findIndex(folder => folder.id === target.id);
  const insertAt = targetIdx < 0 ? siblings.length : (position === 'before' ? targetIdx : targetIdx + 1);
  siblings.splice(insertAt, 0, { ...origin, parentId: nextParentId });
  for (let i = 0; i < siblings.length; i += 1) {
    const folder = siblings[i];
    const parentChanged = folder.id === origin.id && (origin.parentId ?? null) !== nextParentId;
    if (parentChanged || folder.sortOrder !== i) {
      await request('folder.update', { id: folder.id, parentId: nextParentId, sortOrder: i });
    }
  }
}
export async function renameTag(oldTag: string, newTag: string): Promise<void> { await request('tag.rename', { oldName: oldTag, newName: newTag }); }
export async function deleteTag(tag: string): Promise<void> { await request('tag.delete', { name: tag }); }
export async function createSmartFolder(name: string, tag: string): Promise<void> {
  await request('smart-folder.create', { name, matchMode: 'all', rules: [{ tag: { _0: tag } }] });
}
export async function deleteSmartFolder(id: string): Promise<void> { await request('smart-folder.delete', { id }); }
export async function pinNote(id: string, isPinned: boolean): Promise<void> { await request('note.pin', { id, isPinned }); }
export function errorMessage(error: unknown): string { return error instanceof Error ? error.message : String(error); }
