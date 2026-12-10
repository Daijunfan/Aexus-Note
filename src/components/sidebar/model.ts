export type TreeKind = 'notes' | 'notion';
export type SidebarItemKind = TreeKind | 'folder';
export type NoteScope = 'tree' | 'all' | 'quick' | 'locked';
export interface PageReference { kind: TreeKind; id: string }
export interface TreeEntry {
  id: string;
  kind: TreeKind;
  title: string;
  icon: string;
  folderId: string | null;
  parent: PageReference | null;
  sortOrder: number;
  isDeleted: boolean;
  isLocked: boolean;
}
export interface SidebarFolder {
  id: string;
  name: string;
  parentId: string | null;
  icon: string;
  colorHex: string | null;
  sortOrder: number;
}
export interface SidebarNote {
  id: string;
  title: string;
  snippet: string;
  folderId: string | null;
  isPinned: boolean;
  isLocked: boolean;
  isQuickNote: boolean;
  isDeleted: boolean;
  tags: string[];
}
export interface SidebarTag { tag: string; count: number }
export interface SidebarSmartFolder { id: string; name: string; icon: string; matchCount: number | null; matchMode: 'all' | 'any'; rules: Record<string, unknown>[] }
export interface LibraryData {
  entries: TreeEntry[];
  folders: SidebarFolder[];
  notes: SidebarNote[];
  defaultFolderId: string | null;
}
export interface TreeRow {
  key: string;
  id: string;
  kind: SidebarItemKind;
  title: string;
  icon: string;
  depth: number;
  parentKey: string | null;
  hasChildren: boolean;
  isLocked: boolean;
}
export type TreeDestination = { folderId: string | null } | { parent: PageReference };
export type DropPlacement = 'before' | 'inside' | 'after';
export interface DropTarget { key: string; placement: DropPlacement }

export function itemKey(kind: SidebarItemKind, id: string): string {
  return kind + ':' + id;
}

export function parentKey(entry: TreeEntry): string | null {
  return entry.parent ? itemKey(entry.parent.kind, entry.parent.id) : entry.folderId ? itemKey('folder', entry.folderId) : null;
}

export function projectTree(data: LibraryData, expanded: ReadonlySet<string>, query: string): TreeRow[] {
  const needle = query.trim().toLocaleLowerCase();
  const folders = data.folders.filter(folder => folder.id !== data.defaultFolderId);
  const folderById = new Map(folders.map(folder => [folder.id, folder]));
  const pageByKey = new Map(data.entries.map(entry => [itemKey(entry.kind, entry.id), entry]));
  const children = new Map<string | null, TreeEntry[]>();
  for (const entry of data.entries) {
    if (entry.isDeleted) continue;
    const key = entry.parent && pageByKey.has(itemKey(entry.parent.kind, entry.parent.id))
      ? itemKey(entry.parent.kind, entry.parent.id)
      : entry.folderId && folderById.has(entry.folderId) ? itemKey('folder', entry.folderId) : null;
    const group = children.get(key) ?? [];
    group.push(entry);
    children.set(key, group);
  }
  const folderChildren = new Map<string | null, SidebarFolder[]>();
  for (const folder of folders) {
    const key = folder.parentId && folderById.has(folder.parentId) ? itemKey('folder', folder.parentId) : null;
    const group = folderChildren.get(key) ?? [];
    group.push(folder);
    folderChildren.set(key, group);
  }
  const compare = (a: { sortOrder: number }, b: { sortOrder: number }) => a.sortOrder - b.sortOrder;
  children.forEach(group => group.sort(compare));
  folderChildren.forEach(group => group.sort(compare));
  const visible = new Set<string>();
  if (needle) {
    const addAncestors = (key: string) => {
      const visited = new Set<string>();
      let current: string | null = key;
      while (current && !visited.has(current)) {
        visible.add(current);
        visited.add(current);
        if (current.startsWith('folder:')) {
          const folder = folderById.get(current.slice(7));
          current = folder?.parentId ? itemKey('folder', folder.parentId) : null;
        } else {
          const entry = pageByKey.get(current);
          current = entry ? parentKey(entry) : null;
        }
      }
    };
    for (const folder of folders) if (folder.name.toLocaleLowerCase().includes(needle)) addAncestors(itemKey('folder', folder.id));
    for (const entry of data.entries) if (!entry.isDeleted && entry.title.toLocaleLowerCase().includes(needle)) addAncestors(itemKey(entry.kind, entry.id));
  }
  const result: TreeRow[] = [];
  const visited = new Set<string>();
  const appendChildren = (parent: string | null, depth: number) => {
    for (const folder of folderChildren.get(parent) ?? []) {
      const key = itemKey('folder', folder.id);
      if (visited.has(key) || (needle && !visible.has(key))) continue;
      visited.add(key);
      const hasChildren = (folderChildren.get(key)?.length ?? 0) + (children.get(key)?.length ?? 0) > 0;
      result.push({ key, id: folder.id, kind: 'folder', title: folder.name, icon: folder.icon, depth, parentKey: parent, hasChildren, isLocked: false });
      if (expanded.has(key) || needle) appendChildren(key, depth + 1);
    }
    for (const entry of children.get(parent) ?? []) {
      const key = itemKey(entry.kind, entry.id);
      if (visited.has(key) || (needle && !visible.has(key))) continue;
      visited.add(key);
      const hasChildren = (children.get(key)?.length ?? 0) > 0;
      result.push({ key, id: entry.id, kind: entry.kind, title: entry.title, icon: entry.icon, depth, parentKey: parent, hasChildren, isLocked: entry.isLocked });
      if (expanded.has(key) || needle) appendChildren(key, depth + 1);
    }
  };
  appendChildren(null, 0);
  return result;
}

export function canDrop(data: LibraryData, source: TreeRow, target: TreeRow | null): boolean {
  if (!target) return true;
  if (source.key === target.key || (source.kind === 'folder' && target.kind !== 'folder')) return false;
  const seen = new Set<string>();
  let key: string | null = target.key;
  while (key && !seen.has(key)) {
    if (key === source.key) return false;
    seen.add(key);
    if (key.startsWith('folder:')) {
      const folder = data.folders.find(item => itemKey('folder', item.id) === key);
      key = folder?.parentId ? itemKey('folder', folder.parentId) : null;
    } else {
      const entry = data.entries.find(item => itemKey(item.kind, item.id) === key);
      key = entry ? parentKey(entry) : null;
    }
  }
  return true;
}
