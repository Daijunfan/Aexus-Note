import { useCallback, useEffect, useRef, useState } from 'react';
import type { DragEvent, KeyboardEvent, MouseEvent as ReactMouseEvent, PointerEvent as ReactPointerEvent, RefObject } from 'react';
import { createPortal } from 'react-dom';
import { createElement } from 'react';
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

export interface PointerTreeDragRow {
  key: string;
  isFolder: boolean;
  parentKey: string | null;
  hasChildren: boolean;
}

export interface ActiveTreeDrag<R extends PointerTreeDragRow> {
  source: R;
  x: number;
  y: number;
  target: R | null;
  placement: LibraryDropTarget['placement'] | null;
  rootDrop: 'top' | 'bottom' | null;
}

/**
 * Reliable pointer-based drag-and-drop for sidebar trees (works identically in macOS WKWebView,
 * Windows WebView2, and Chromium without HTML5 DnD quirks). Supports reordering items & folders,
 * nesting into folders/items, and pulling nested items/folders back out to top level.
 */
export function usePointerTreeDrag<R extends PointerTreeDragRow>(params: {
  treeRef: RefObject<HTMLElement | null>;
  rows: readonly R[];
  canDrop: (source: R, target: R | null, placement: LibraryDropTarget['placement']) => boolean;
  expanded: ReadonlySet<string>;
  onExpand: (key: string) => void;
  onDrop: (source: R, target: R | null, placement: LibraryDropTarget['placement']) => void;
  getLabel: (row: R) => string;
  formatHint?: (active: ActiveTreeDrag<R>) => string;
  disabled?: boolean;
}) {
  const { treeRef, rows, canDrop, expanded, onExpand, onDrop, getLabel, formatHint, disabled = false } = params;
  const rowsRef = useRef(rows);
  rowsRef.current = rows;
  const canDropRef = useRef(canDrop);
  canDropRef.current = canDrop;
  const expandedRef = useRef(expanded);
  expandedRef.current = expanded;
  const onExpandRef = useRef(onExpand);
  onExpandRef.current = onExpand;
  const onDropRef = useRef(onDrop);
  onDropRef.current = onDrop;
  const getLabelRef = useRef(getLabel);
  getLabelRef.current = getLabel;
  const disabledRef = useRef(disabled);
  disabledRef.current = disabled;

  const [activeDrag, setActiveDrag] = useState<ActiveTreeDrag<R> | null>(null);
  const activeDragRef = useRef<ActiveTreeDrag<R> | null>(null);
  const pendingRef = useRef<{ source: R; startX: number; startY: number; pointerId: number } | null>(null);
  const expandTimerRef = useRef<number | null>(null);
  const expandKeyRef = useRef<string | null>(null);
  const suppressClickUntilRef = useRef(0);
  const scrollRafRef = useRef<number | null>(null);
  const lastPointerRef = useRef<{ x: number; y: number }>({ x: 0, y: 0 });

  const clearExpandTimer = useCallback(() => {
    if (expandTimerRef.current !== null) window.clearTimeout(expandTimerRef.current);
    expandTimerRef.current = null;
    expandKeyRef.current = null;
  }, []);

  const stopAutoScroll = useCallback(() => {
    if (scrollRafRef.current !== null) cancelAnimationFrame(scrollRafRef.current);
    scrollRafRef.current = null;
  }, []);

  const cancelDrag = useCallback(() => {
    clearExpandTimer();
    stopAutoScroll();
    pendingRef.current = null;
    if (activeDragRef.current) {
      activeDragRef.current = null;
      setActiveDrag(null);
      document.body.classList.remove('ax-is-tree-dragging');
    }
  }, [clearExpandTimer, stopAutoScroll]);

  useEffect(() => () => {
    if (expandTimerRef.current !== null) window.clearTimeout(expandTimerRef.current);
    if (scrollRafRef.current !== null) cancelAnimationFrame(scrollRafRef.current);
    document.body.classList.remove('ax-is-tree-dragging');
  }, []);

  const hitTest = useCallback((source: R, clientX: number, clientY: number): {
    target: R | null;
    placement: LibraryDropTarget['placement'] | null;
    rootDrop: 'top' | 'bottom' | null;
  } => {
    const el = document.elementFromPoint(clientX, clientY) as HTMLElement | null;
    if (!el) return { target: null, placement: null, rootDrop: null };
    const rootZone = el.closest<HTMLElement>('.ax-tree-root-dropzone, .ax-sidebar-tree-bottom, [data-tree-root-drop]');
    if (rootZone) {
      const container = treeRef.current;
      const panel = container?.closest('.ax-sidebar-panel');
      if (!panel || panel.contains(rootZone)) {
        const zoneKind = rootZone.classList.contains('ax-sidebar-tree-bottom') ? 'bottom' : 'top';
        return { target: null, placement: 'inside', rootDrop: zoneKind };
      }
    }
    const rowEl = el.closest<HTMLElement>('[data-tree-row-key]');
    if (!rowEl || (treeRef.current && !treeRef.current.contains(rowEl))) {
      return { target: null, placement: null, rootDrop: null };
    }
    const targetKey = rowEl.dataset.treeRowKey;
    const targetRow = targetKey ? rowsRef.current.find(r => r.key === targetKey) ?? null : null;
    if (!targetRow) {
      return { target: null, placement: null, rootDrop: null };
    }
    const rect = rowEl.getBoundingClientRect();
    const ratio = (clientY - rect.top) / Math.max(1, rect.height);
    let placement: LibraryDropTarget['placement'];
    if (source.isFolder) {
      // Folders can be reordered before/after sibling folders OR nested inside another folder.
      placement = ratio < 0.28 ? 'before' : ratio > 0.72 ? 'after' : 'inside';
    } else if (targetRow.isFolder) {
      placement = 'inside';
    } else {
      placement = ratio < 0.26 ? 'before' : ratio > 0.74 ? 'after' : 'inside';
    }
    if (!canDropRef.current(source, targetRow, placement)) {
      return { target: targetRow, placement: null, rootDrop: null };
    }
    return { target: targetRow, placement, rootDrop: null };
  }, [treeRef]);

  const updatePointer = useCallback((clientX: number, clientY: number) => {
    lastPointerRef.current = { x: clientX, y: clientY };
    const current = activeDragRef.current;
    if (!current) return;
    const hit = hitTest(current.source, clientX, clientY);
    if (hit.target && hit.placement === 'inside' && hit.target.hasChildren && !expandedRef.current.has(hit.target.key)) {
      if (expandKeyRef.current !== hit.target.key) {
        clearExpandTimer();
        const keyToExpand = hit.target.key;
        expandKeyRef.current = keyToExpand;
        expandTimerRef.current = window.setTimeout(() => {
          expandTimerRef.current = null;
          expandKeyRef.current = null;
          onExpandRef.current(keyToExpand);
        }, 450);
      }
    } else {
      clearExpandTimer();
    }
    const next: ActiveTreeDrag<R> = {
      source: current.source,
      x: clientX,
      y: clientY,
      target: hit.target,
      placement: hit.placement,
      rootDrop: hit.rootDrop,
    };
    activeDragRef.current = next;
    setActiveDrag(next);
  }, [clearExpandTimer, hitTest]);

  const startAutoScroll = useCallback(() => {
    if (scrollRafRef.current !== null) return;
    const tick = () => {
      const active = activeDragRef.current;
      const container = treeRef.current;
      if (!active || !container) {
        scrollRafRef.current = null;
        return;
      }
      const rect = container.getBoundingClientRect();
      const { x, y } = lastPointerRef.current;
      const edge = 34;
      let delta = 0;
      if (x >= rect.left && x <= rect.right) {
        if (y > rect.top && y < rect.top + edge) delta = -Math.ceil(((rect.top + edge - y) / edge) * 9);
        else if (y < rect.bottom && y > rect.bottom - edge) delta = Math.ceil(((y - (rect.bottom - edge)) / edge) * 9);
      }
      if (delta !== 0) {
        const before = container.scrollTop;
        container.scrollTop += delta;
        if (container.scrollTop !== before) {
          updatePointer(x, y);
        }
      }
      scrollRafRef.current = requestAnimationFrame(tick);
    };
    scrollRafRef.current = requestAnimationFrame(tick);
  }, [treeRef, updatePointer]);

  useEffect(() => {
    const onPointerMove = (event: PointerEvent) => {
      if (activeDragRef.current) {
        event.preventDefault();
        updatePointer(event.clientX, event.clientY);
        return;
      }
      const pending = pendingRef.current;
      if (!pending || event.pointerId !== pending.pointerId) return;
      if ((event.buttons & 1) === 0) {
        pendingRef.current = null;
        return;
      }
      if (disabledRef.current) {
        pendingRef.current = null;
        return;
      }
      const dist = Math.hypot(event.clientX - pending.startX, event.clientY - pending.startY);
      if (dist < 5) return;
      pendingRef.current = null;
      document.body.classList.add('ax-is-tree-dragging');
      const initial: ActiveTreeDrag<R> = {
        source: pending.source,
        x: event.clientX,
        y: event.clientY,
        target: null,
        placement: null,
        rootDrop: null,
      };
      activeDragRef.current = initial;
      updatePointer(event.clientX, event.clientY);
      startAutoScroll();
    };

    const onPointerUp = (event: PointerEvent) => {
      if (pendingRef.current && event.pointerId === pendingRef.current.pointerId) {
        pendingRef.current = null;
      }
      const current = activeDragRef.current;
      if (!current) return;
      const hit = hitTest(current.source, event.clientX, event.clientY);
      suppressClickUntilRef.current = performance.now() + 220;
      cancelDrag();
      if (hit.rootDrop) {
        onDropRef.current(current.source, null, 'inside');
      } else if (hit.target && hit.placement) {
        onDropRef.current(current.source, hit.target, hit.placement);
      }
    };

    const onKeyDown = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape' && (activeDragRef.current || pendingRef.current)) {
        event.preventDefault();
        suppressClickUntilRef.current = performance.now() + 180;
        cancelDrag();
      }
    };

    const onWindowBlur = () => {
      if (activeDragRef.current || pendingRef.current) cancelDrag();
    };

    window.addEventListener('pointermove', onPointerMove, { passive: false });
    window.addEventListener('pointerup', onPointerUp, true);
    window.addEventListener('pointercancel', onWindowBlur, true);
    window.addEventListener('keydown', onKeyDown, true);
    window.addEventListener('blur', onWindowBlur);
    return () => {
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('pointerup', onPointerUp, true);
      window.removeEventListener('pointercancel', onWindowBlur, true);
      window.removeEventListener('keydown', onKeyDown, true);
      window.removeEventListener('blur', onWindowBlur);
    };
  }, [cancelDrag, hitTest, startAutoScroll, updatePointer]);

  const onRowPointerDown = useCallback((event: ReactPointerEvent, row: R) => {
    if (disabledRef.current || event.button !== 0 || !event.isPrimary) return;
    const target = event.target as HTMLElement | null;
    if (target?.closest('input, textarea, .ax-tree-actions, .ax-tree-chevron')) return;
    pendingRef.current = {
      source: row,
      startX: event.clientX,
      startY: event.clientY,
      pointerId: event.pointerId,
    };
  }, []);

  const consumeSuppressedClick = useCallback(() => performance.now() < suppressClickUntilRef.current, []);

  const dropTarget: LibraryDropTarget | null = activeDrag?.target && activeDrag.placement
    ? { key: activeDrag.target.key, placement: activeDrag.placement }
    : null;

  const hintText = activeDrag && formatHint ? formatHint(activeDrag) : '';
  const dragGhost = activeDrag && typeof document !== 'undefined'
    ? createPortal(
      createElement(
        'div',
        {
          className: 'ax-tree-drag-ghost',
          'aria-hidden': 'true',
          style: { transform: `translate3d(${Math.round(activeDrag.x + 14)}px, ${Math.round(activeDrag.y + 12)}px, 0)` },
        },
        createElement('span', { className: 'ax-tree-drag-ghost-title' }, getLabelRef.current(activeDrag.source)),
        hintText ? createElement('span', { className: 'ax-tree-drag-ghost-hint' }, hintText) : null,
      ),
      document.body,
    )
    : null;

  return {
    activeDrag,
    draggingKey: activeDrag?.source.key ?? null,
    dropTarget,
    rootDropTopActive: activeDrag?.rootDrop === 'top',
    rootDropBottomActive: activeDrag?.rootDrop === 'bottom',
    showRootDropZone: Boolean(activeDrag && activeDrag.source.parentKey !== null),
    onRowPointerDown,
    consumeSuppressedClick,
    cancelDrag,
    dragGhost,
  };
}

/**
 * Tight double-click detector (<= 190ms, <= 6px pointer movement) so clicking a folder/parent
 * to expand and clicking again 250-500ms later to collapse NEVER accidentally triggers inline rename.
 */
export function useFastDoubleClick(thresholdMs = 190) {
  const lastClickRef = useRef<{ key: string; time: number; x: number; y: number } | null>(null);

  const checkDoubleClick = useCallback((key: string, event: ReactMouseEvent): boolean => {
    const now = performance.now();
    const prev = lastClickRef.current;
    if (
      prev
      && prev.key === key
      && now - prev.time <= thresholdMs
      && Math.hypot(event.clientX - prev.x, event.clientY - prev.y) <= 6
    ) {
      lastClickRef.current = null;
      return true;
    }
    lastClickRef.current = { key, time: now, x: event.clientX, y: event.clientY };
    return false;
  }, [thresholdMs]);

  const resetDoubleClick = useCallback(() => {
    lastClickRef.current = null;
  }, []);

  return { checkDoubleClick, resetDoubleClick };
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
