import { formatForDisplay } from '../common/formulaDisplay';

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
  updatedAt?: number;
}
export interface SidebarFolder {
  id: string;
  name: string;
  parentId: string | null;
  icon: string;
  colorHex: string | null;
  sortOrder: number;
  updatedAt?: number;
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
  updatedAt?: number;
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
  updatedAt?: number;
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

/** Build the ordered sibling lists once per snapshot. Toggling a branch and
 * filtering reuse the same parent links as reveal and drag/drop. */
export function indexTree(data: LibraryData) {
  const folders = new Map(data.folders.filter(f => f.id !== data.defaultFolderId).map(f => [f.id, f]));
  const entries = new Map(data.entries.filter(e => !e.isDeleted).map(e => [itemKey(e.kind, e.id), e]));
  const children = new Map<string | null, TreeRow[]>();
  const parents = new Map<string, string>();
  const add = (row: TreeRow) => {
    const group = children.get(row.parentKey);
    if (group) group.push(row);
    else children.set(row.parentKey, [row]);
    if (row.parentKey) parents.set(row.key, row.parentKey);
  };
  const folderKey = (id: string | null) => id && folders.has(id) ? itemKey('folder', id) : null;
  const byOrder = (a: { sortOrder: number }, b: { sortOrder: number }) => a.sortOrder - b.sortOrder;
  for (const folder of [...folders.values()].sort(byOrder)) {
    add({ key: itemKey('folder', folder.id), id: folder.id, kind: 'folder', title: folder.name,
      icon: folder.icon, parentKey: folderKey(folder.parentId), isLocked: false, depth: 0, hasChildren: false, updatedAt: folder.updatedAt });
  }
  for (const entry of [...entries.values()].sort(byOrder)) {
    const { id, kind, title, icon, isLocked, parent, updatedAt } = entry;
    const key = parent && itemKey(parent.kind, parent.id);
    add({ key: itemKey(kind, id), id, kind, title, icon, isLocked, depth: 0, hasChildren: false, updatedAt,
      parentKey: key && entries.has(key) ? key : folderKey(entry.folderId) });
  }
  const ancestorsOf = (key: string) => {
    const result = new Set<string>();
    for (let id = parents.get(key); id && id !== key && !result.has(id); id = parents.get(id)) result.add(id);
    return result;
  };
  // A row has one parent. Cycles have no root, so traversal cannot enter them.
  const ordered: TreeRow[] = [];
  function visit(parent: string | null, depth: number) {
    for (const row of children.get(parent) ?? []) {
      row.depth = depth;
      row.hasChildren = children.has(row.key);
      ordered.push(row);
      if (row.hasChildren) visit(row.key, depth + 1);
    }
  }
  visit(null, 0);
  function project(expanded: ReadonlySet<string>, query: string) {
    const needle = query.trim().toLocaleLowerCase();
    if (needle) {
      const visible = new Set<string>();
      for (const row of ordered) {
        if (!row.title.toLocaleLowerCase().includes(needle) && !formatForDisplay(row.title).toLocaleLowerCase().includes(needle)) continue;
        visible.add(row.key);
        for (const key of ancestorsOf(row.key)) visible.add(key);
      }
      return ordered.filter(row => visible.has(row.key));
    }
    if (!parents.size) return ordered;
    let depth = 0;
    return ordered.filter(row => {
      if (row.depth > depth) return false;
      depth = row.depth + Number(row.hasChildren && expanded.has(row.key));
      return true;
    });
  }
  // Include collapsed descendants and legacy Pages that already contain Notes.
  const containsNotes = new Set<string>();
  for (let i = ordered.length - 1; i >= 0; i--) {
    const row = ordered[i];
    if (row.kind === 'notes') containsNotes.add(row.key);
    if (row.parentKey && containsNotes.has(row.key)) containsNotes.add(row.parentKey);
  }
  function noteDestination(destination: TreeDestination): TreeDestination {
    if ('folderId' in destination) return destination;
    const key = itemKey(destination.parent.kind, destination.parent.id);
    const chain = [key, ...ancestorsOf(key)];
    const page = chain.map(id => entries.get(id)?.kind).lastIndexOf('notion');
    if (page < 0) return destination;
    const parent = entries.get(chain[page + 1]);
    return parent ? { parent: { id: parent.id, kind: parent.kind } } : { folderId: entries.get(key)?.folderId ?? data.defaultFolderId };
  }
  function canDrop(source: TreeRow, target: TreeRow | null, placement: DropPlacement = 'inside') {
    if (!target) return true;
    const parent = placement === 'inside' ? target.key : target.parentKey;
    if (parent && containsNotes.has(source.key) && (entries.get(parent)?.kind === 'notion'
      || [...ancestorsOf(parent)].some(key => entries.get(key)?.kind === 'notion'))) return false;
    return source.key !== target.key && (source.kind !== 'folder' || target.kind === 'folder')
      && !ancestorsOf(target.key).has(source.key);
  }
  return { entries, folders, ancestorsOf, canDrop, noteDestination, ordered, hasChildren: (key: string) => children.has(key), project };
}
