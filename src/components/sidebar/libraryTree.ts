import { useCallback, useEffect, useRef, useState } from 'react';
import type { DragEvent, KeyboardEvent, RefObject } from 'react';
import { afterWorkspaceInert, useWorkspaceStore } from '../../store';

export interface LibraryTreeRow {
  key: string;
  id: string;
  isFolder: boolean;
  depth: number;
  parentKey: string | null;
  hasChildren: boolean;
}

export interface LibraryDropTarget {
  key: string;
  placement: 'before' | 'after' | 'inside';
}

export interface LibraryFolderInput {
  id: string;
  name: string;
  parentId?: string | null;
  sortOrder?: number;
}

export interface LibraryItemInput {
  id: string;
  title: string;
  folderId?: string | null;
  parentItemId?: string | null;
  sortOrder?: number;
  updatedAt?: number;
}

export interface BuiltLibraryTree<R extends LibraryTreeRow> {
  rows: R[];
  allRowsByKey: Map<string, R>;
  ancestorsOf: (key: string) => Set<string>;
}

/**
 * Shared nested folder + infinitely-nested item tree builder used by MapLibrary and PadLibrary.
 * Produces depth-first rows, cycle-safe ancestor lookup, and expanded/filtered visibility.
 */
export function buildLibraryTree<F extends LibraryFolderInput, I extends LibraryItemInput, R extends LibraryTreeRow>(params: {
  folders: F[];
  items: I[];
  expanded: ReadonlySet<string>;
  folderKey: (id: string) => string;
  itemKey: (id: string) => string;
  makeFolderRow: (folder: F, depth: number, parentKey: string | null, hasChildren: boolean) => R;
  makeItemRow: (item: I, depth: number, parentKey: string | null, hasChildren: boolean) => R;
  filterActive: boolean;
  matchesRow: (row: R) => boolean;
}): BuiltLibraryTree<R> {
  const { folders, items, expanded, folderKey, itemKey, makeFolderRow, makeItemRow, filterActive, matchesRow } = params;
  const folderIds = new Set(folders.map(f => f.id));
  const itemIds = new Set(items.map(i => i.id));
  const childFolders = new Map<string | null, F[]>();
  const childItems = new Map<string | null, I[]>();

  const sortedFolders = [...folders].sort((a, b) => (a.sortOrder ?? 0) - (b.sortOrder ?? 0) || a.name.localeCompare(b.name));
  const sortedItems = [...items].sort((a, b) => (a.sortOrder ?? 0) - (b.sortOrder ?? 0) || (b.updatedAt ?? 0) - (a.updatedAt ?? 0));

  for (const folder of sortedFolders) {
    const pKey = folder.parentId && folder.parentId !== folder.id && folderIds.has(folder.parentId)
      ? folderKey(folder.parentId)
      : null;
    const bucket = childFolders.get(pKey);
    if (bucket) bucket.push(folder); else childFolders.set(pKey, [folder]);
  }
  for (const item of sortedItems) {
    let pKey: string | null = null;
    if (item.parentItemId && itemIds.has(item.parentItemId) && item.parentItemId !== item.id) {
      pKey = itemKey(item.parentItemId);
    } else if (item.folderId && folderIds.has(item.folderId)) {
      pKey = folderKey(item.folderId);
    }
    const bucket = childItems.get(pKey);
    if (bucket) bucket.push(item); else childItems.set(pKey, [item]);
  }

  const parentMap = new Map<string, string | null>();
  const allByKey = new Map<string, R>();
  const ordered: R[] = [];
  const visited = new Set<string>();

  const visit = (pKey: string | null, depth: number) => {
    for (const folder of childFolders.get(pKey) ?? []) {
      const key = folderKey(folder.id);
      if (visited.has(key)) continue;
      visited.add(key);
      const hasChildren = (childFolders.get(key)?.length ?? 0) > 0 || (childItems.get(key)?.length ?? 0) > 0;
      const row = makeFolderRow(folder, depth, pKey, hasChildren);
      parentMap.set(key, pKey);
      allByKey.set(key, row);
      ordered.push(row);
      visit(key, depth + 1);
    }
    for (const item of childItems.get(pKey) ?? []) {
      const key = itemKey(item.id);
      if (visited.has(key)) continue;
      visited.add(key);
      const hasChildren = (childItems.get(key)?.length ?? 0) > 0;
      const row = makeItemRow(item, depth, pKey, hasChildren);
      parentMap.set(key, pKey);
      allByKey.set(key, row);
      ordered.push(row);
      visit(key, depth + 1);
    }
  };
  visit(null, 0);
  // Rescue pass: if corrupt/cyclic parent pointers left any folders or items unvisited, surface them at root depth
  for (const folder of sortedFolders) {
    const key = folderKey(folder.id);
    if (visited.has(key)) continue;
    visited.add(key);
    const hasChildren = (childFolders.get(key)?.length ?? 0) > 0 || (childItems.get(key)?.length ?? 0) > 0;
    const row = makeFolderRow(folder, 0, null, hasChildren);
    parentMap.set(key, null);
    allByKey.set(key, row);
    ordered.push(row);
    visit(key, 1);
  }
  for (const item of sortedItems) {
    const key = itemKey(item.id);
    if (visited.has(key)) continue;
    visited.add(key);
    const hasChildren = (childItems.get(key)?.length ?? 0) > 0;
    const row = makeItemRow(item, 0, null, hasChildren);
    parentMap.set(key, null);
    allByKey.set(key, row);
    ordered.push(row);
    visit(key, 1);
  }

  const ancestorsOf = (key: string): Set<string> => {
    const set = new Set<string>();
    let cursor = parentMap.get(key) ?? null;
    while (cursor && !set.has(cursor)) {
      set.add(cursor);
      cursor = parentMap.get(cursor) ?? null;
    }
    return set;
  };

  let visible: R[];
  if (filterActive) {
    const keep = new Set<string>();
    for (const row of ordered) {
      if (matchesRow(row)) {
        keep.add(row.key);
        for (const anc of ancestorsOf(row.key)) keep.add(anc);
      }
    }
    visible = ordered.filter(row => keep.has(row.key));
  } else {
    visible = [];
    for (const row of ordered) {
      let hidden = false;
      let cursor = row.parentKey;
      const seen = new Set<string>();
      while (cursor && !seen.has(cursor)) {
        seen.add(cursor);
        if (!expanded.has(cursor)) { hidden = true; break; }
        cursor = parentMap.get(cursor) ?? null;
      }
      if (!hidden) visible.push(row);
    }
  }

  return { rows: visible, allRowsByKey: allByKey, ancestorsOf };
}

export function canDropLibraryRow<R extends LibraryTreeRow>(
  source: R,
  target: R | null,
  ancestorsOf: (key: string) => Set<string>,
): boolean {
  if (!target) return true;
  if (source.key === target.key) return false;
  if (source.isFolder && !target.isFolder) return false;
  if (ancestorsOf(target.key).has(source.key)) return false;
  return true;
}

/** Shared drag-drop state with 450ms hover auto-expand for library trees. */
export function useLibraryDrag<R extends LibraryTreeRow>(
  canDrop: (source: R, target: R | null) => boolean,
  expanded: ReadonlySet<string>,
  setExpanded: (updater: (current: Set<string>) => Set<string>) => void,
) {
  const dragSource = useRef<R | null>(null);
  const expandTimer = useRef<number | null>(null);
  const [dropTarget, setDropTarget] = useState<LibraryDropTarget | null>(null);

  const clearExpandTimer = useCallback(() => {
    if (expandTimer.current !== null) window.clearTimeout(expandTimer.current);
    expandTimer.current = null;
  }, []);

  const clearDrag = useCallback(() => {
    clearExpandTimer();
    dragSource.current = null;
    setDropTarget(null);
  }, [clearExpandTimer]);

  useEffect(() => () => {
    if (expandTimer.current !== null) window.clearTimeout(expandTimer.current);
  }, []);

  const hoverDrop = useCallback((event: DragEvent, row: R, disabled = false) => {
    const source = dragSource.current;
    if (!source || !canDrop(source, row) || disabled) return;
    event.preventDefault();
    event.stopPropagation();
    event.dataTransfer.dropEffect = 'move';
    const rect = event.currentTarget.getBoundingClientRect();
    const ratio = (event.clientY - rect.top) / Math.max(1, rect.height);
    const placement: LibraryDropTarget['placement'] =
      source.isFolder || row.isFolder ? 'inside' : ratio < 0.25 ? 'before' : ratio > 0.75 ? 'after' : 'inside';
    setDropTarget(current => {
      if (current?.key === row.key && current.placement === placement) return current;
      clearExpandTimer();
      if (placement === 'inside' && row.hasChildren && !expanded.has(row.key)) {
        expandTimer.current = window.setTimeout(() => {
          setExpanded(prev => new Set([...prev, row.key]));
        }, 450);
      }
      return { key: row.key, placement };
    });
  }, [canDrop, clearExpandTimer, expanded, setExpanded]);

  const leaveDrop = useCallback((event: DragEvent) => {
    if (!event.currentTarget.contains(event.relatedTarget as Node | null)) {
      clearExpandTimer();
      setDropTarget(null);
    }
  }, [clearExpandTimer]);

  return { dragSource, dropTarget, setDropTarget, clearDrag, hoverDrop, leaveDrop };
}

/** Shared tree keyboard navigation for Cmd/Ctrl+F, Arrow keys, Enter, F2, and Delete. */
export function handleLibraryTreeKeyDown<R extends LibraryTreeRow>(params: {
  event: KeyboardEvent<HTMLElement>;
  rows: R[];
  focusedKey: string | null;
  expanded: ReadonlySet<string>;
  isMac: boolean;
  renaming: boolean;
  onOpenSearch: () => void;
  onFocusKey: (key: string) => void;
  onToggle: (key: string) => void;
  onActivate: (row: R) => void;
  onRename: (row: R) => void;
  onDelete: (row: R) => void;
}) {
  const {
    event, rows, focusedKey, expanded, isMac, renaming,
    onOpenSearch, onFocusKey, onToggle, onActivate, onRename, onDelete,
  } = params;
  if (event.nativeEvent.isComposing || event.keyCode === 229 || event.target instanceof HTMLInputElement || renaming) return;
  const idx = rows.findIndex(r => r.key === focusedKey);
  const row = rows[idx];
  if ((isMac ? event.metaKey : event.ctrlKey) && event.key.toLowerCase() === 'f') {
    event.preventDefault();
    onOpenSearch();
    return;
  }
  if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
    event.preventDefault();
    const next = idx < 0
      ? (event.key === 'ArrowDown' ? 0 : rows.length - 1)
      : Math.max(0, Math.min(rows.length - 1, idx + (event.key === 'ArrowDown' ? 1 : -1)));
    const nextRow = rows[next];
    if (nextRow) onFocusKey(nextRow.key);
  } else if (row && event.key === 'ArrowRight' && row.hasChildren) {
    event.preventDefault();
    if (expanded.has(row.key)) {
      if (rows[idx + 1]) onFocusKey(rows[idx + 1].key);
    } else {
      onToggle(row.key);
    }
  } else if (row && event.key === 'ArrowLeft') {
    event.preventDefault();
    if (row.hasChildren && expanded.has(row.key)) onToggle(row.key);
    else if (row.parentKey) onFocusKey(row.parentKey);
  } else if (row && event.key === 'Enter') {
    event.preventDefault();
    onActivate(row);
  } else if (row && event.key === 'F2') {
    event.preventDefault();
    onRename(row);
  } else if (row && (((isMac ? event.metaKey : event.ctrlKey) && (event.key === 'Backspace' || event.key === 'Delete'))
    || (!isMac && event.key === 'Delete' && !event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey))) {
    event.preventDefault();
    event.stopPropagation();
    onDelete(row);
  }
}

/** Restores keyboard focus onto the surviving sibling or tree container after delete confirmation closes. */
export function useRestoreDeleteFocus(params: {
  section: 'map' | 'pad';
  deleting: unknown;
  pendingTargetIdRef: RefObject<string | null | undefined>;
  treeRef: RefObject<HTMLElement | null>;
  isAlive: () => boolean;
  itemSelector: (id: string) => string;
  deps: readonly unknown[];
}) {
  const { section, deleting, pendingTargetIdRef, treeRef, isAlive, itemSelector, deps } = params;
  useEffect(() => {
    if (deleting !== null || pendingTargetIdRef.current === undefined) return;
    const targetId = pendingTargetIdRef.current;
    pendingTargetIdRef.current = undefined;
    const applyFocus = () => afterWorkspaceInert(() => {
      const container = treeRef.current;
      if (!isAlive() || !container || container.closest('[hidden], [inert]') || useWorkspaceStore.getState().section !== section) return;
      const targetEl = targetId
        ? container.querySelector<HTMLElement>(itemSelector(targetId))
        : container.querySelector<HTMLElement>('[role="treeitem"]');
      targetEl?.scrollIntoView({ block: 'nearest' });
      container.focus({ preventScroll: true });
      useWorkspaceStore.getState().setFocusContext('tree');
    });
    applyFocus();
    const raf = requestAnimationFrame(applyFocus);
    return () => cancelAnimationFrame(raf);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [deleting, ...deps]);
}
