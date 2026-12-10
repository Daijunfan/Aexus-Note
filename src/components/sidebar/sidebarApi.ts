import { request } from '../../api';
import type { LibraryData, PageReference, SidebarFolder, SidebarNote, SidebarSmartFolder, SidebarTag, TreeDestination, TreeEntry, TreeKind, TreeRow } from './model';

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
  throw new Error('The sidebar received an invalid list response.');
}
function reference(value: unknown): PageReference | null {
  const object = record(value);
  const id = nullableText(object.id);
  return id && (object.kind === 'notes' || object.kind === 'notion') ? { id, kind: object.kind } : null;
}
export function normalizeNote(value: unknown): SidebarNote {
  const object = record(value);
  const id = nullableText(object.id);
  if (!id) throw new Error('A note summary is missing its identifier.');
  return {
    id, title: text(object.title), snippet: flag(object.isLocked) ? '' : text(object.snippet, text(object.preview)),
    folderId: nullableText(object.folderId), isPinned: flag(object.isPinned), isLocked: flag(object.isLocked),
    isQuickNote: flag(object.isQuickNote), isDeleted: flag(object.isDeleted),
    tags: !flag(object.isLocked) && Array.isArray(object.tags) ? object.tags.filter((tag): tag is string => typeof tag === 'string') : [],
  };
}
function normalizeFolder(value: unknown): SidebarFolder {
  const object = record(value);
  const id = nullableText(object.id);
  if (!id) throw new Error('A folder is missing its identifier.');
  return { id, name: text(object.name), parentId: nullableText(object.parentId), icon: text(object.icon, 'folder'), colorHex: nullableText(object.colorHex), sortOrder: number(object.sortOrder) };
}
function normalizeEntry(value: unknown): TreeEntry {
  const object = record(value);
  const ref = reference(object.reference) ?? reference(object);
  if (!ref) throw new Error('A tree entry is missing a supported page reference.');
  const parent = reference(object.parent)
    ?? (nullableText(object.parentNoteId) ? { kind: 'notes' as const, id: text(object.parentNoteId) } : null)
    ?? (nullableText(object.parentPageId) ? { kind: 'notion' as const, id: text(object.parentPageId) } : null);
  return { id: ref.id, kind: ref.kind, title: text(object.title), icon: text(object.icon),
    folderId: nullableText(object.folderId), parent, sortOrder: number(object.sortOrder), isDeleted: flag(object.isDeleted), isLocked: flag(object.isLocked) };
}

export async function loadLibrary(sortOptions: RecordValue = {}): Promise<LibraryData> {
  const [tree, folders, notes, snapshot] = await Promise.all([
    request<unknown>('tree.list'), request<unknown>('folder.list'),
    request<unknown>('note.list', sortOptions), request<unknown>('catalog.snapshot'),
  ]);
  const normalizedNotes = list(notes, ['notes', 'items']).map(normalizeNote);
  const noteById = new Map(normalizedNotes.map(note => [note.id, note]));
  const catalog = record(snapshot);
  const defaultFolderId = nullableText(catalog.defaultFolderId) ?? nullableText(record(catalog.defaultFolder).id);
  return { entries: list(tree, ['entries', 'items']).map(normalizeEntry).map(entry => ({
    ...entry, isLocked: entry.kind === 'notes' ? noteById.get(entry.id)?.isLocked ?? entry.isLocked : false,
  })), folders: list(folders, ['folders', 'items']).map(normalizeFolder), notes: normalizedNotes, defaultFolderId };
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
    if (!id) throw new Error('A smart folder is missing its identifier.');
    return { id, name: text(object.name), icon: text(object.icon), matchCount: typeof object.matchCount === 'number' ? object.matchCount : null,
      matchMode: object.matchMode === 'any' ? 'any' : 'all', rules: Array.isArray(object.rules) ? object.rules.map(record) : [] };
  });
}
export async function evaluateSmartFolder(id: string): Promise<SidebarNote[]> {
  return list(await request<unknown>('smart-folder.evaluate', { id }), ['notes', 'items', 'matches']).map(normalizeNote);
}
export async function createPage(kind: TreeKind, destination: TreeDestination, title = '', document?: unknown): Promise<PageReference> {
  const result = record(await request<unknown>('tree.create', { kind, title, ...destination, ...(document === undefined ? {} : { document }) }));
  const ref = reference(result.reference) ?? reference(result) ?? (nullableText(result.id) ? { kind, id: text(result.id) } : null);
  if (!ref) throw new Error('The created page did not include an identifier.');
  return ref;
}
export async function createFolder(name: string, parentId: string | null): Promise<SidebarFolder> {
  return normalizeFolder(await request<unknown>('folder.create', { name, parentId }));
}
export async function loadRenameRevision(row: TreeRow): Promise<number> {
  const current = record(await request(row.kind === 'notes' ? 'note.get' : 'pages.get', { id: row.id }));
  const revision = current.updatedAt;
  if (typeof revision !== 'number' || !Number.isFinite(revision)) throw new Error('The current page revision is unavailable. Reload and try again.');
  return revision;
}
export async function renameItem(row: TreeRow, title: string, expectedUpdatedAt?: number): Promise<number | undefined> {
  if (row.kind === 'folder') { await request('folder.update', { id: row.id, name: title }); return undefined; }
  const revision = expectedUpdatedAt ?? await loadRenameRevision(row);
  const saved = record(await request(row.kind === 'notes' ? 'note.update' : 'pages.update', { id: row.id, title, expectedUpdatedAt: revision }));
  const nextRevision = saved.updatedAt;
  if (typeof nextRevision !== 'number' || !Number.isFinite(nextRevision)) throw new Error('The saved page did not include its revision. Reload before continuing.');
  return nextRevision;
}
export async function deleteItem(row: TreeRow): Promise<void> {
  await request(row.kind === 'folder' ? 'folder.delete' : 'tree.delete', { id: row.id, kind: row.kind });
}
export async function duplicateItem(row: TreeRow): Promise<PageReference> {
  const result = record(await request<unknown>('tree.duplicate', { id: row.id, kind: row.kind }));
  const ref = reference(result.reference) ?? reference(result)
    ?? (nullableText(result.id) && row.kind !== 'folder' ? { kind: row.kind, id: text(result.id) } : null);
  if (!ref) throw new Error('The duplicated page did not include an identifier.');
  return ref;
}
export async function moveItem(source: TreeRow, destination: TreeDestination): Promise<void> {
  if (source.kind === 'folder') {
    if (!('folderId' in destination)) throw new Error('Folders can only be moved into folders.');
    await request('folder.move', { id: source.id, parentId: destination.folderId });
  } else await request('tree.move', { id: source.id, kind: source.kind, ...('folderId' in destination ? { parent: null } : {}), ...destination });
}
export async function reorderItem(data: LibraryData, source: TreeRow, sibling: TreeRow, position: 'before' | 'after'): Promise<void> {
  const target = data.entries.find(entry => entry.id === sibling.id && entry.kind === sibling.kind);
  if (!target || source.kind === 'folder') throw new Error('Only pages can be reordered beside another page.');
  const sameParent = (entry: TreeEntry) => entry.parent?.id === target.parent?.id && entry.parent?.kind === target.parent?.kind && entry.folderId === target.folderId;
  const siblings = data.entries.filter(entry => !entry.isDeleted && sameParent(entry) && !(entry.id === source.id && entry.kind === source.kind)).sort((a, b) => a.sortOrder - b.sortOrder);
  const index = siblings.findIndex(entry => entry.id === target.id && entry.kind === target.kind);
  const nodes: PageReference[] = siblings.map(entry => ({ id: entry.id, kind: entry.kind }));
  nodes.splice(index + (position === 'after' ? 1 : 0), 0, { id: source.id, kind: source.kind });
  // The core reorder operation moves every reference and assigns order in one transaction.
  await request('tree.reorder', { nodes, parent: target.parent, folderId: target.folderId });
}
export async function renameTag(oldTag: string, newTag: string): Promise<void> { await request('tag.rename', { oldName: oldTag, newName: newTag }); }
export async function deleteTag(tag: string): Promise<void> { await request('tag.delete', { name: tag }); }
export async function createSmartFolder(name: string, tag: string): Promise<void> {
  await request('smart-folder.create', { name, matchMode: 'all', rules: [{ tag: { _0: tag } }] });
}
export async function deleteSmartFolder(id: string): Promise<void> { await request('smart-folder.delete', { id }); }
export async function pinNote(id: string, isPinned: boolean): Promise<void> { await request('note.pin', { id, isPinned }); }
export function errorMessage(error: unknown): string { return error instanceof Error ? error.message : String(error); }
