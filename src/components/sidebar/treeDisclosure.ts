import { itemKey, parentKey } from './model';
import type { LibraryData } from './model';

/** Page and folder UUIDs have separate namespaces. Walking a bad ancestry
 * cycle must never reopen the selected row through its own parent chain. */
export function indexBranches(data: LibraryData) {
  const parents = new Map<string, string>();
  const root = data.defaultFolderId && itemKey('folder', data.defaultFolderId);
  for (const folder of data.folders) {
    if (folder.id !== data.defaultFolderId && folder.parentId && folder.parentId !== data.defaultFolderId) {
      parents.set(itemKey('folder', folder.id), itemKey('folder', folder.parentId));
    }
  }
  for (const entry of data.entries) {
    if (entry.isDeleted) continue;
    const parent = parentKey(entry);
    if (parent && parent !== root) parents.set(itemKey(entry.kind, entry.id), parent);
  }
  const branches = new Set(parents.values());
  return {
    hasChildren: (key: string) => branches.has(key),
    ancestorsOf(key: string): Set<string> {
      const result = new Set<string>();
      for (let id = parents.get(key); id && id !== key && !result.has(id); id = parents.get(id)) result.add(id);
      return result;
    },
  };
}
