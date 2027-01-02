import { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { ArrowUpToLine, Blocks, Braces, ChevronDown, Fish, ListTree, Network, Orbit, TreePine, Waypoints, Copy, FolderInput, MoreHorizontal, Pencil, Plus, Search, Trash2, X } from 'lucide-react';
import { isMac } from '../common/models';
import { formatForDisplay } from '../common/formulaDisplay';
import {
  anchorAt, DisclosureChevronSymbol, EllipsisSymbol, FolderBadgePlusSymbol, FolderSymbol,
  SidebarMenu, SquareAndArrowDownSymbol,
} from '../sidebar/ui';
import type { MenuAnchor, SidebarMenuItem } from '../sidebar/ui';
import {
  buildLibraryTree, canDropLibraryRow, handleLibraryTreeKeyDown, useFastDoubleClick, usePointerTreeDrag, useRestoreDeleteFocus,
} from '../sidebar/libraryTree';
import type { LibraryTreeRow } from '../sidebar/libraryTree';
import { afterWorkspaceInert, isTextEditingTarget, registerWorkspaceCommand, registerWorkspaceFlush, useWorkspaceStore } from '../../store';
import { flushWorkspaceChanges, withWorkspaceWriteBarrier } from '../../store/transitions';
import { MapConfirmDialog } from './MapDialog';
import { MindMapSymbol, TopologySymbol } from './MapSymbols';
import { errorText, mapApi, requireEntityToken } from './mapApi';
import { mergeMapSummaries, subscribeMapSummaries } from './metadata';
import { createDefaultMindSheet, MIND_STARTERS } from './mindmapTypes';
import { useMapLanguage } from './platform';
import { useMapStoreGeneration, useMapStoreLease } from './storeLifetime';
import type { MapFolder, MapKind, MapSummary, MapWorkspaceProps } from './types';
import './map.css';

const skeletonIcons = {
  mindmap: Orbit, logic: ListTree, block: Blocks, fishboneRight: Fish,
  tree: TreePine, organization: Network, timelineHorizontal: Waypoints, bracket: Braces,
};

interface Row extends LibraryTreeRow {
  kind: 'folder' | 'map';
  mapKind: MapKind;
  name: string;
  folderId: string | null;
  parentMapId: string | null;
  expectedUpdatedAt: number;
}
interface RenameDraft { row: Row; value: string }
interface OpenMenu {
  anchor: MenuAnchor;
  row: Row | null;
  mode: 'skeletons' | 'header' | 'row' | 'quickAdd' | 'rootArea';
}

const folderKey = (id: string) => `folder:${id}`;
const mapKey = (id: string) => `map:${id}`;

export function MapLibrary(props: MapWorkspaceProps = {}) {
  const generation = useMapStoreGeneration();
  return <MapLibraryOwner key={generation} {...props} />;
}

function MapLibraryOwner({ selectedId, onSelect }: MapWorkspaceProps) {
  const store = useMapStoreLease();
  const treeId = useId();
  const flush = useCallback(async () => { store.assert(); await flushWorkspaceChanges(); store.assert(); }, [store]);
  const sharedId = useWorkspaceStore(state => state.selectedBySection.map);
  const revision = useWorkspaceStore(state => state.revision);
  const selected = selectedId === undefined ? sharedId : selectedId;
  const t = useMapLanguage();
  const isChinese = t('中文', 'EN') === '中文';

  const [maps, setMaps] = useState<MapSummary[]>([]);
  const [folders, setFolders] = useState<MapFolder[]>([]);
  const mapsRef = useRef<MapSummary[]>([]);
  const treeRef = useRef<HTMLDivElement>(null);
  const searchInput = useRef<HTMLInputElement>(null);
  const xmindFileInput = useRef<HTMLInputElement>(null);
  const pendingDeleteFocusId = useRef<string | null | undefined>(undefined);
  const ownedVersions = useRef(new Map<string, Map<number, number>>());

  const [expanded, setExpanded] = useState<Set<string>>(() => new Set());
  const [focusedKey, setFocusedKey] = useState<string | null>(null);
  const [menu, setMenu] = useState<OpenMenu | null>(null);
  const [renaming, setRenaming] = useState<RenameDraft | null>(null);
  const [deleting, setDeleting] = useState<Row | null>(null);
  const [showSearch, setShowSearch] = useState(false);
  const [query, setQuery] = useState('');
  const [kindFilter, setKindFilter] = useState<'all' | MapKind>('all');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const closeMenu = useCallback(() => setMenu(null), []);
  const focusRename = useCallback((field: HTMLInputElement | null) => {
    if (field) afterWorkspaceInert(() => { if (field.isConnected) { field.focus(); field.select(); } });
  }, []);

  const receiveMaps = useCallback((received: MapSummary[]) => {
    const merged = mergeMapSummaries(mapsRef.current, received);
    mapsRef.current = merged; setMaps(merged);
  }, []);

  const mutationToken = (id: string, initial: unknown): number => {
    let token = requireEntityToken(initial);
    const seen = new Set<number>(), versions = ownedVersions.current.get(id);
    while (versions?.has(token) && !seen.has(token)) { seen.add(token); token = versions.get(token) ?? token; }
    return token;
  };

  const select = useCallback((id: string | null) => {
    store.assert();
    if (onSelect) onSelect(id); else useWorkspaceStore.getState().navigateTo('map', id);
    if (id) setFocusedKey(mapKey(id));
  }, [onSelect, store]);

  const selectSeqRef = useRef(0);
  const activateMap = useCallback((id: string) => {
    const seq = ++selectSeqRef.current;
    void withWorkspaceWriteBarrier(() => {
      store.assert();
      if (seq !== selectSeqRef.current) return;
      select(id);
    }).catch((cause: unknown) => {
      if (store.current() && seq === selectSeqRef.current) setError(errorText(cause));
    });
  }, [select, store]);

  const reload = useCallback(async () => {
    store.assert();
    const [nextMaps, nextFolders] = await Promise.all([mapApi.list(), mapApi.folders()]);
    receiveMaps(nextMaps); setFolders(nextFolders);
  }, [receiveMaps, store]);

  const isMapActive = useWorkspaceStore(state => state.section === 'map');
  const dirtyRef = useRef(true);
  const lastRevisionRef = useRef<number | null>(null);
  const skipRevisionRef = useRef<number | null>(null);
  useEffect(() => { if (!isMapActive) setMenu(null); }, [isMapActive]);
  useEffect(() => {
    if (lastRevisionRef.current !== revision) {
      lastRevisionRef.current = revision;
      if (skipRevisionRef.current !== null && revision === skipRevisionRef.current) {
        skipRevisionRef.current = null;
      } else {
        skipRevisionRef.current = null;
        dirtyRef.current = true;
      }
    }
    if (!isMapActive || !dirtyRef.current) return;
    let active = true;
    void Promise.all([mapApi.list(), mapApi.folders()]).then(([nextMaps, nextFolders]) => {
      if (active) { dirtyRef.current = false; receiveMaps(nextMaps); setFolders(nextFolders); setError(null); }
    }).catch((cause: unknown) => { if (active) setError(errorText(cause)); });
    return () => { active = false; };
  }, [revision, isMapActive, receiveMaps]);

  // Auto-expand ancestor folders & parent maps only when selected map changes (preserving user collapses on autosave)
  const lastRevealedSelectedRef = useRef<string | null>(null);
  useEffect(() => {
    if (!selected) { lastRevealedSelectedRef.current = null; return; }
    if (lastRevealedSelectedRef.current === selected) return;
    const mapById = new Map(maps.map(m => [m.id, m]));
    const folderById = new Map(folders.map(f => [f.id, f]));
    const target = mapById.get(selected);
    if (!target) return;
    lastRevealedSelectedRef.current = selected;
    const parents = new Set<string>();
    let pMap = target.parentMapId ?? null;
    while (pMap && !parents.has(mapKey(pMap))) {
      parents.add(mapKey(pMap));
      pMap = mapById.get(pMap)?.parentMapId ?? null;
    }
    let pFolder = target.folderId ?? null;
    while (pFolder && !parents.has(folderKey(pFolder))) {
      parents.add(folderKey(pFolder));
      pFolder = folderById.get(pFolder)?.parentId ?? null;
    }
    if (parents.size > 0) {
      setExpanded(current => {
        for (const key of parents) {
          if (!current.has(key)) return new Set([...current, ...parents]);
        }
        return current;
      });
    }
  }, [selected, maps, folders]);

  useEffect(() => subscribeMapSummaries((summary, previousVersion) => {
    if (!store.current()) return;
    const versions = ownedVersions.current.get(summary.id) ?? new Map<number, number>();
    versions.set(previousVersion, summary.updatedAt); ownedVersions.current.set(summary.id, versions);
    const current = mapsRef.current;
    const next = current.some(map => map.id === summary.id) ? current.map(map => map.id === summary.id ? summary : map) : [...current, summary];
    mapsRef.current = next; setMaps(next);
  }), [store]);

  const { rows, allRowsByKey, ancestorsOf } = useMemo(() => {
    const needle = showSearch ? query.trim().toLocaleLowerCase() : '';
    return buildLibraryTree<MapFolder, MapSummary & { parentItemId?: string | null }, Row>({
      folders,
      items: maps.map(m => ({ ...m, parentItemId: m.parentMapId ?? null })),
      expanded,
      folderKey,
      itemKey: mapKey,
      makeFolderRow: (folder, depth, parentKey, hasChildren) => ({
        key: folderKey(folder.id), isFolder: true, kind: 'folder', mapKind: 'topology',
        id: folder.id, name: folder.name, depth, parentKey,
        folderId: folder.parentId ?? null, parentMapId: null, hasChildren, expectedUpdatedAt: folder.updatedAt,
      }),
      makeItemRow: (map, depth, parentKey, hasChildren) => ({
        key: mapKey(map.id), isFolder: false, kind: 'map',
        mapKind: map.mapKind === 'mindmap' ? 'mindmap' : 'topology',
        id: map.id, name: map.title, depth, parentKey,
        folderId: map.folderId ?? null, parentMapId: map.parentMapId ?? null, hasChildren, expectedUpdatedAt: map.updatedAt,
      }),
      filterActive: Boolean(needle || kindFilter !== 'all'),
      matchesRow: row => row.kind === 'map'
        ? (kindFilter === 'all' || row.mapKind === kindFilter) && (!needle || row.name.toLocaleLowerCase().includes(needle) || formatForDisplay(row.name).toLocaleLowerCase().includes(needle))
        : Boolean(needle && kindFilter === 'all' && (row.name.toLocaleLowerCase().includes(needle) || formatForDisplay(row.name).toLocaleLowerCase().includes(needle))),
    });
  }, [maps, folders, expanded, query, showSearch, kindFilter]);

  // Use the full tree, including collapsed and filtered descendants.
  const containsMap = useMemo(() => {
    const keys = new Set<string>();
    for (const row of allRowsByKey.values()) {
      if (row.isFolder || row.mapKind !== 'topology') continue;
      keys.add(row.key);
      for (const key of ancestorsOf(row.key)) keys.add(key);
    }
    return keys;
  }, [allRowsByKey, ancestorsOf]);
  const restricted = (row: Row | undefined | null) => Boolean(row && (
    row.mapKind === 'mindmap' || [...ancestorsOf(row.key)].some(key => allRowsByKey.get(key)?.mapKind === 'mindmap')
  ));
  const canDrop = (source: Row, target: Row | null, placement: 'inside' | 'before' | 'after' = 'inside') =>
    canDropLibraryRow(source, target, ancestorsOf) && (!containsMap.has(source.key) ||
      !restricted(placement === 'inside' ? target : allRowsByKey.get(target?.parentKey ?? '')));

  const { checkDoubleClick, resetDoubleClick } = useFastDoubleClick();

  const expandBranch = (key: string) => {
    const parents = ancestorsOf(key);
    setExpanded(current => new Set([...current, ...parents, key]));
  };
  const toggle = (key: string) => setExpanded(current => {
    const next = new Set(current);
    if (next.has(key)) next.delete(key); else next.add(key);
    return next;
  });

  const performChainRef = useRef<Promise<void>>(Promise.resolve());
  const perform = (action: () => Promise<void>, afterSettled?: () => void): Promise<void> => {
    const task = performChainRef.current.catch(() => undefined).then(async () => {
      setBusy(true); setError(null);
      try {
        await flush();
        await action();
        await reload();
        useWorkspaceStore.getState().refresh();
        skipRevisionRef.current = useWorkspaceStore.getState().revision;
        if (store.current()) afterSettled?.();
      } catch (cause) {
        if (store.current()) setError(errorText(cause));
      } finally {
        if (store.current()) setBusy(false);
      }
    });
    performChainRef.current = task.catch(() => undefined);
    return task;
  };

  const creationDestination = (row?: Row | null, inside = false): { folderId: string | null; parentMapId: string | null } => {
    const target = row ?? (focusedKey ? allRowsByKey.get(focusedKey) : undefined) ?? (selected ? allRowsByKey.get(mapKey(selected)) : undefined);
    if (!target) return { folderId: null, parentMapId: null };
    if (target.kind === 'folder') return { folderId: target.id, parentMapId: null };
    if (inside) return { folderId: target.folderId, parentMapId: target.id };
    return { folderId: target.folderId, parentMapId: target.parentMapId };
  };

  const createFolder = (parentId: string | null = null) => {
    setMenu(null);
    if (query) setQuery('');
    if (kindFilter !== 'all') setKindFilter('all');
    let nextRenaming: { row: Row; value: string } | null = null;
    void perform(async () => {
      if (parentId) expandBranch(folderKey(parentId));
      const created = await mapApi.createFolder(t('未命名文件夹', 'Untitled Folder'), parentId);
      const key = folderKey(created.id);
      setFocusedKey(key);
      expandBranch(key);
      nextRenaming = {
        row: {
          key, isFolder: true, kind: 'folder', mapKind: 'topology', id: created.id, name: created.name, depth: 0,
          parentKey: parentId ? folderKey(parentId) : null, folderId: parentId, parentMapId: null,
          hasChildren: false, expectedUpdatedAt: created.updatedAt,
        },
        value: created.name,
      };
    }, () => { if (nextRenaming) updateRenaming(nextRenaming); });
  };

  const resolveLeftDestination = (dest: { folderId: string | null; parentMapId: string | null }): { folderId: string | null; parentMapId: string | null } => {
    let curId = dest.parentMapId;
    let folderId = dest.folderId;
    const seen = new Set<string>();
    while (curId && !seen.has(curId)) {
      seen.add(curId);
      const ancestor = allRowsByKey.get(mapKey(curId));
      if (!ancestor) { curId = null; break; }
      if (!restricted(ancestor)) return { folderId: ancestor.folderId, parentMapId: ancestor.id };
      folderId = ancestor.folderId;
      curId = ancestor.parentMapId;
    }
    return { folderId, parentMapId: null };
  };

  const createMap = (mapKind: MapKind, dest = creationDestination(), preset: typeof MIND_STARTERS[number] = MIND_STARTERS[0]) => {
    if (mapKind === 'topology' && dest.parentMapId && restricted(allRowsByKey.get(mapKey(dest.parentMapId)))) {
      dest = resolveLeftDestination(dest);
    }
    setMenu(null);
    if (query) setQuery('');
    if (kindFilter !== 'all' && kindFilter !== mapKind) setKindFilter('all');
    let nextRenaming: { row: Row; value: string } | null = null;
    void perform(async () => {
      if (dest.parentMapId) expandBranch(mapKey(dest.parentMapId));
      else if (dest.folderId) expandBranch(folderKey(dest.folderId));
      const title = mapKind === 'mindmap' ? t('未命名' + preset.zh, 'Untitled ' + preset.en) : t('未命名图谱', 'Untitled Map');
      const mindmap = mapKind === 'mindmap' ? createDefaultMindSheet(title, isChinese, preset.key) : null;
      const created = await mapApi.create(title, dest.folderId, {
        parentMapId: dest.parentMapId,
        mapKind,
        mindmap,
      });
      select(created.id);
      nextRenaming = {
        row: {
          key: mapKey(created.id), isFolder: false, kind: 'map', mapKind: created.mapKind, id: created.id, name: created.title, depth: 0,
          parentKey: dest.parentMapId ? mapKey(dest.parentMapId) : dest.folderId ? folderKey(dest.folderId) : null,
          folderId: created.folderId, parentMapId: created.parentMapId, hasChildren: false, expectedUpdatedAt: created.updatedAt,
        },
        value: created.title,
      };
    }, () => { if (nextRenaming) updateRenaming(nextRenaming); });
  };

  const importXmindFile = async (file: File) => {
    const dest = creationDestination();
    await perform(async () => {
      const buf = await file.arrayBuffer();
      const bytes = new Uint8Array(buf);
      let binary = '';
      for (let i = 0; i < bytes.length; i += 0x8000) {
        binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
      }
      const base64 = btoa(binary);
      const imported = await mapApi.mindImportXmind(base64);
      const sheet = imported.workbook?.sheets?.[0];
      if (!sheet) throw new Error(t('未在 .xmind 文件中找到有效画布。', 'No valid sheet found in .xmind file.'));
      const baseName = file.name.replace(/\.xmind$/i, '').trim() || sheet.title || t('导入脑图', 'Imported Mind Map');
      const created = await mapApi.create(baseName, dest.folderId, {
        parentMapId: dest.parentMapId,
        mapKind: 'mindmap',
        mindmap: { ...sheet, title: baseName },
      });
      select(created.id);
    });
  };

  const renamingRef = useRef<RenameDraft | null>(null);
  const updateRenaming = (next: RenameDraft | null) => {
    renamingRef.current = next;
    setRenaming(next);
  };
  const pendingRenameRef = useRef<Promise<void> | null>(null);

  const saveRename = (): Promise<void> => {
    const active = renamingRef.current;
    if (!active) return pendingRenameRef.current ?? Promise.resolve();
    const { row, value } = active;
    const trimmed = value.trim();
    updateRenaming(null);
    if (!trimmed || trimmed === row.name) return pendingRenameRef.current ?? Promise.resolve();
    const prev = pendingRenameRef.current;
    const task = (async () => {
      if (prev) await prev.catch(() => undefined);
      try {
        store.assert();
        setError(null);
        if (row.kind === 'map') {
          if (row.mapKind === 'mindmap') {
            const full = await mapApi.get(row.id);
            const nextSheet = full.mindmap && full.mindmap.root
              ? {
                ...full.mindmap,
                title: trimmed,
                root: full.mindmap.root.title === full.title || full.mindmap.root.title === 'Untitled Mind Map' || full.mindmap.root.title === '未命名脑图'
                  ? { ...full.mindmap.root, title: trimmed }
                  : full.mindmap.root,
              }
              : full.mindmap;
            await mapApi.patch(row.id, { title: trimmed, ...(nextSheet ? { mindmap: nextSheet } : {}) }, mutationToken(row.id, full.updatedAt));
          } else {
            await mapApi.patch(row.id, { title: trimmed }, mutationToken(row.id, row.expectedUpdatedAt));
          }
        } else {
          await mapApi.renameFolder(row.id, trimmed, row.expectedUpdatedAt);
        }
        await reload();
        if (store.current()) {
          useWorkspaceStore.getState().refresh();
          skipRevisionRef.current = useWorkspaceStore.getState().revision;
        }
      } catch (cause) {
        if (store.current()) {
          setError(errorText(cause));
          if (!renamingRef.current) updateRenaming({ row, value: trimmed });
        }
      }
    })();
    const tracked = task.finally(() => {
      if (pendingRenameRef.current === tracked) pendingRenameRef.current = null;
    });
    pendingRenameRef.current = tracked;
    return tracked;
  };
  const commitRename = (): Promise<void> => saveRename();
  const saveRenameRef = useRef(saveRename);
  saveRenameRef.current = saveRename;
  useEffect(() => registerWorkspaceFlush(() => {
    if (renamingRef.current || pendingRenameRef.current) return saveRenameRef.current();
  }, { priority: 100 }), []);

  const duplicate = async (id: string) => {
    const title = mapsRef.current.find(map => map.id === id)?.title;
    const created = await mapApi.duplicate(id, title ? title + t(' 副本', ' Copy') : undefined);
    select(created.id);
  };

  const moveRow = (source: Row, target: Row | null, placement: 'before' | 'after' | 'inside' = 'inside') => {
    if (!canDrop(source, target, placement)) return;
    void perform(async () => {
      if (source.kind === 'folder') {
        if (target && target.kind === 'folder' && placement !== 'inside') {
          const nextParentId = target.folderId ?? null;
          const siblings = folders
            .filter(f => (f.parentId ?? null) === nextParentId && f.id !== source.id)
            .sort((a, b) => (a.sortOrder ?? 0) - (b.sortOrder ?? 0) || a.name.localeCompare(b.name));
          const targetIdx = siblings.findIndex(f => f.id === target.id);
          const srcFolder = folders.find(f => f.id === source.id);
          if (!srcFolder) return;
          const insertAt = targetIdx < 0 ? siblings.length : (placement === 'before' ? targetIdx : targetIdx + 1);
          siblings.splice(insertAt, 0, { ...srcFolder, parentId: nextParentId });
          for (let i = 0; i < siblings.length; i += 1) {
            const folder = siblings[i];
            const parentChanged = folder.id === source.id && (srcFolder.parentId ?? null) !== nextParentId;
            if (parentChanged || (folder.sortOrder ?? 0) !== i) {
              await mapApi.reorderFolder(folder.id, nextParentId, i, folder.updatedAt);
            }
          }
        } else {
          const nextParentId = target && target.kind === 'folder' ? target.id : null;
          if (source.folderId === nextParentId) return;
          await mapApi.moveFolder(source.id, nextParentId, source.expectedUpdatedAt);
          if (nextParentId) expandBranch(folderKey(nextParentId));
        }
      } else if (target && placement !== 'inside' && target.kind === 'map') {
        const sameParent = source.parentMapId === target.parentMapId && source.folderId === target.folderId;
        if (!sameParent) {
          await mapApi.patch(
            source.id,
            target.parentMapId
              ? { parentMapId: target.parentMapId, folderId: target.folderId }
              : { parentMapId: null, folderId: target.folderId },
            mutationToken(source.id, source.expectedUpdatedAt),
          );
        }
        const sortedMaps = [...mapsRef.current].sort((a, b) => (a.sortOrder - b.sortOrder) || (b.updatedAt - a.updatedAt));
        const ids = sortedMaps.map(m => m.id).filter(id => id !== source.id);
        const idx = ids.indexOf(target.id);
        if (idx >= 0) {
          ids.splice(placement === 'before' ? idx : idx + 1, 0, source.id);
          await mapApi.reorder(ids);
        }
      } else {
        const patch = !target
          ? { folderId: null, parentMapId: null }
          : target.kind === 'folder'
            ? { folderId: target.id, parentMapId: null }
            : { folderId: target.folderId, parentMapId: target.id };
        await mapApi.patch(source.id, patch, mutationToken(source.id, source.expectedUpdatedAt));
        if (target) expandBranch(target.key);
      }
    });
  };

  const drag = usePointerTreeDrag<Row>({
    treeRef,
    rows,
    canDrop: (source, target, placement) => canDrop(source, target, placement),
    expanded,
    onExpand: expandBranch,
    onDrop: (source, target, placement) => moveRow(source, target, placement),
    getLabel: row => formatForDisplay(row.name.trim()) || (row.kind === 'folder' ? t('未命名文件夹', 'Untitled Folder') : row.mapKind === 'mindmap' ? t('未命名脑图', 'Untitled Mind Map') : t('未命名图谱', 'Untitled Map')),
    formatHint: active => {
      if (active.rootDrop) return t('移至顶层', 'Move to Top');
      if (!active.target) return '';
      if (!active.placement) return active.target.key === active.source.key ? '' : t('不允许此嵌套', 'Cannot nest here');
      if (active.placement === 'before') return t('移到上方', 'Move Before');
      if (active.placement === 'after') return t('移到下方', 'Move After');
      return active.target.kind === 'folder' ? t('放入文件夹', 'Into Folder') : t('嵌套为子项', 'Nest Inside');
    },
    disabled: busy || Boolean(renaming) || Boolean(query.trim()) || kindFilter !== 'all',
  });

  const rowsRef = useRef<Row[]>(rows);
  rowsRef.current = rows;
  useEffect(() => registerWorkspaceCommand('file.delete', () => {
    const focused = document.activeElement?.closest<HTMLElement>('[role="treeitem"][data-map-key]');
    const key = focused?.dataset.mapKey ?? focusedKey ?? (selected ? mapKey(selected) : null);
    const match = rowsRef.current.find(item => item.key === key);
    if (!match) return false;
    setDeleting(match);
    return true;
  }, {
    priority: 90,
    when: () => useWorkspaceStore.getState().section === 'map' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing && !isTextEditingTarget(document.activeElement),
  }), [focusedKey, selected]);

  const inFlightDeleteIds = useRef(new Set<string>());
  const removeRef = useRef<(target: Row) => Promise<void>>(async () => {});
  const remove = async (explicit?: Row) => {
    const target = explicit ?? deleting;
    if (!target || inFlightDeleteIds.current.has(target.id)) return;
    inFlightDeleteIds.current.add(target.id);
    const before = rowsRef.current;
    // SQLite ON DELETE SET NULL promotes child maps to top level rather than deleting them.
    const isRemovedSubtree = (item: Row) => target.kind === 'folder'
      ? (item.key === target.key || ancestorsOf(item.key).has(target.key))
      : item.key === target.key;
    const idx = before.findIndex(item => item.key === target.key);
    const nextSibling = before.slice(idx + 1).find(item => !isRemovedSubtree(item))
      ?? before.slice(0, Math.max(0, idx)).reverse().find(item => !isRemovedSubtree(item)) ?? null;
    try {
      await perform(async () => {
        if (target.kind === 'map') {
          await mapApi.remove(target.id, mutationToken(target.id, target.expectedUpdatedAt));
          useWorkspaceStore.getState().forgetEntity(target.id, 'map');
          if (selected === target.id) {
            const remainingMaps = before.filter(item => item.kind === 'map' && !isRemovedSubtree(item));
            const fallbackAfter = before.slice(idx + 1).find(item => item.kind === 'map' && !isRemovedSubtree(item));
            select(fallbackAfter?.id ?? remainingMaps.at(-1)?.id ?? null);
          }
          setFocusedKey(nextSibling?.key ?? null);
        } else {
          await mapApi.removeFolder(target.id, target.expectedUpdatedAt);
          setFocusedKey(nextSibling?.key ?? null);
          if (nextSibling?.kind === 'map') select(nextSibling.id);
        }
        pendingDeleteFocusId.current = nextSibling?.id ?? null;
        window.dispatchEvent(new CustomEvent('aexus:toast', {
          detail: { message: target.kind === 'folder' ? t('已删除文件夹', 'Folder deleted') : t('已删除', 'Deleted') },
        }));
      });
    } finally {
      inFlightDeleteIds.current.delete(target.id);
      if (store.current()) setDeleting(null);
    }
  };
  removeRef.current = remove;

  useRestoreDeleteFocus({
    section: 'map',
    deleting,
    pendingTargetIdRef: pendingDeleteFocusId,
    treeRef,
    isAlive: () => store.current(),
    itemSelector: id => `[role="treeitem"][data-map-id="${CSS.escape(id)}"]`,
    deps: [maps, folders],
  });

  const menuItems = (): SidebarMenuItem[] => {
    if (!menu) return [];
    const skeletons = (dest = creationDestination()): SidebarMenuItem[] => MIND_STARTERS.map(item => {
      const Icon = skeletonIcons[item.key];
      return { label: t(item.zh, item.en), icon: <Icon size={14} />, onSelect: () => createMap('mindmap', dest, item) };
    });
    if (menu.mode === 'skeletons') return skeletons();
    if (menu.mode === 'rootArea') {
      return [
        { label: t('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={14} />, onSelect: () => createFolder(null) },
        { label: t('新建图谱', 'New Map'), icon: <TopologySymbol size={14} />, onSelect: () => createMap('topology', { folderId: null, parentMapId: null }) },
        { label: t('新建脑图', 'New Mind Map'), icon: <MindMapSymbol size={14} />, children: skeletons({ folderId: null, parentMapId: null }) },
      ];
    }
    if (menu.mode === 'header') {
      const focusedRow = focusedKey ? allRowsByKey.get(focusedKey) : null;
      const focusedFolderRow = focusedRow?.kind === 'folder' ? focusedRow : null;
      const focusedFolderLabel = focusedFolderRow ? formatForDisplay(focusedFolderRow.name) : '';
      const items: SidebarMenuItem[] = focusedFolderRow ? [
        { label: t(`在“${focusedFolderLabel}”中新建子文件夹`, `New Subfolder in “${focusedFolderLabel}”`), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(focusedFolderRow.id) },
        { label: t('新建顶层文件夹', 'New Top-Level Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(null) },
      ] : [
        { label: t('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(null) },
      ];
      items.push(
        { type: 'separator' },
        { type: 'label', label: t('视图筛选', 'Filter') },
        { label: t('全部', 'All'), selected: kindFilter === 'all', onSelect: () => setKindFilter('all') },
        { label: t('仅图谱', 'Maps Only'), icon: <TopologySymbol size={14} />, selected: kindFilter === 'topology', onSelect: () => setKindFilter('topology') },
        { label: t('仅脑图', 'Mind Maps Only'), icon: <MindMapSymbol size={14} />, selected: kindFilter === 'mindmap', onSelect: () => setKindFilter('mindmap') },
        { type: 'separator' },
        { label: t('搜索图谱与脑图…', 'Filter Maps…'), icon: <Search size={14} />, onSelect: () => { setShowSearch(true); requestAnimationFrame(() => searchInput.current?.focus()); } },
        { label: t('导入 .xmind 文件…', 'Import .xmind…'), icon: <SquareAndArrowDownSymbol size={14} />, onSelect: () => xmindFileInput.current?.click() },
      );
      return items;
    }
    const row = menu.row!;
    const childDest = row.kind === 'folder'
      ? { folderId: row.id, parentMapId: null }
      : { folderId: row.folderId, parentMapId: row.id };
    const additions: SidebarMenuItem[] = restricted(row)
      ? [{ label: t('新建子脑图', 'New Sub-Mind Map'), icon: <MindMapSymbol size={14} />, children: skeletons(childDest) }]
      : [
        { label: row.kind === 'folder' ? t('新建图谱', 'New Map') : t('新建子图谱', 'New Sub-Map'), icon: <TopologySymbol size={14} />, onSelect: () => { expandBranch(row.key); createMap('topology', childDest); } },
        { label: row.kind === 'folder' ? t('新建脑图', 'New Mind Map') : t('新建子脑图', 'New Sub-Mind Map'), icon: <MindMapSymbol size={14} />, children: skeletons(childDest) },
      ];
    if (menu.mode === 'quickAdd') {
      return row.kind === 'folder'
        ? [...additions, { type: 'separator' }, { label: t('新建子文件夹', 'New Subfolder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(row.id) }]
        : additions;
    }
    const items: SidebarMenuItem[] = [
      { label: t('重命名', 'Rename'), icon: <Pencil size={15} />, onSelect: () => updateRenaming({ row, value: row.name }) },
    ];
    if (row.kind === 'folder') {
      const folderMoveTargets: SidebarMenuItem[] = [];
      if (row.parentKey !== null) {
        folderMoveTargets.push({ label: t('顶层', 'Top Level'), icon: <ArrowUpToLine size={15} />, onSelect: () => moveRow(row, null, 'inside') });
      }
      for (const folder of folders) {
        const target = allRowsByKey.get(folderKey(folder.id));
        if (target && canDrop(row, target) && row.parentKey !== target.key) {
          folderMoveTargets.push({ label: formatForDisplay(folder.name), icon: <FolderSymbol className="ax-sidebar-menu-folder" />, onSelect: () => moveRow(row, target, 'inside') });
        }
      }
      if (folderMoveTargets.length) {
        items.push({
          label: t('移动到', 'Move to'),
          icon: <FolderInput size={15} />,
          submenuWidth: 226,
          children: folderMoveTargets,
        });
      }
      items.push(
        { type: 'separator' },
        ...additions,
        { type: 'separator' },
        { label: t('新建子文件夹', 'New Subfolder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(row.id) },
      );
    } else {
      const moveTargets: SidebarMenuItem[] = [
        { label: t('顶层', 'Top Level'), icon: <ArrowUpToLine size={15} />, onSelect: () => moveRow(row, null, 'inside') },
      ];
      for (const folder of folders) {
        const target = allRowsByKey.get(folderKey(folder.id));
        if (target && canDrop(row, target)) {
          moveTargets.push({ label: formatForDisplay(folder.name), icon: <FolderSymbol className="ax-sidebar-menu-folder" />, onSelect: () => moveRow(row, target, 'inside') });
        }
      }
      items.push(
        { type: 'separator' },
        ...additions,
        { label: t('创建副本', 'Duplicate'), icon: <Copy size={15} />, onSelect: () => { void perform(() => duplicate(row.id)); } },
        { type: 'separator' },
        {
          label: t('移动到', 'Move to'),
          icon: <FolderInput size={15} />,
          submenuWidth: 226,
          children: moveTargets,
        },
      );
      const nestCandidates: SidebarMenuItem[] = [...allRowsByKey.values()]
        .filter(c => c.kind === 'map' && canDrop(row, c))
        .map(target => ({
          label: formatForDisplay(target.name) || t('未命名图谱', 'Untitled Map'),
          icon: target.mapKind === 'mindmap' ? <MindMapSymbol size={14} /> : <TopologySymbol size={14} />,
          onSelect: () => moveRow(row, target, 'inside'),
        }));
      if (nestCandidates.length) {
        items.push({
          label: t('放入图谱 / 脑图', 'Nest inside Map'),
          icon: <MindMapSymbol size={14} />,
          submenuWidth: 230,
          children: nestCandidates,
        });
      }
    }
    items.push(
      { type: 'separator' },
      { label: row.kind === 'folder' ? t('删除文件夹', 'Delete Folder') : (row.mapKind === 'mindmap' ? t('删除脑图', 'Delete Mind Map') : t('删除图谱', 'Delete Map')), icon: <Trash2 size={15} />, destructive: true, onSelect: () => setDeleting(row) },
    );
    return items;
  };

  return <section className="ax-sidebar-panel ax-tree-sidebar aexus-map-theme" data-sidebar-section="map" data-workspace-focus="tree" aria-label={t('图谱与脑图', 'Maps & Mind Maps')}>
    <input ref={xmindFileInput} type="file" accept=".xmind" hidden onChange={event => {
      const file = event.currentTarget.files?.[0];
      event.currentTarget.value = '';
      if (file) void importXmindFile(file);
    }} />
    <header className="ax-sidebar-header" data-tree-root-drop={drag.showRootDropZone ? 'true' : undefined}>
      <h2>{t('图谱 / 脑图', 'Maps & Mind Maps')}</h2>
      <div className="ax-sidebar-header-actions">
        <button type="button" className="ax-sidebar-icon-button" disabled={busy} title={t('新建文件夹', 'New Folder')} aria-label={t('新建文件夹', 'New Folder')}
          onClick={() => createFolder(focusedKey?.startsWith('folder:') ? focusedKey.slice(7) : null)}><FolderBadgePlusSymbol className="ax-hdr-folder-plus" /></button>
        <button type="button" className="ax-sidebar-icon-button" disabled={busy} title={t('导入 .xmind 文件', 'Import .xmind')} aria-label={t('导入 .xmind 文件', 'Import .xmind')}
          onClick={() => xmindFileInput.current?.click()}><SquareAndArrowDownSymbol className="ax-hdr-home" /></button>
        <button type="button" className="ax-sidebar-icon-button" disabled={busy} title={t('图谱选项', 'Map Options')} aria-label={t('图谱选项', 'Map Options')} aria-haspopup="menu"
          onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null, mode: 'header' }); }}><EllipsisSymbol className="ax-hdr-ellipsis" /></button>
      </div>
    </header>
    <div className="ax-sidebar-create-row">
      <button type="button" disabled={busy} title={t('新建知识图谱', 'New Knowledge Map')} onClick={() => createMap('topology')}>
        <Plus className="ax-create-plus" strokeWidth={2.4} /><span>{t('新建图谱', 'New Map')}</span>
      </button>
      <button type="button" disabled={busy} title={t('新建脑图', 'New Mind Map')} aria-haspopup="menu"
        onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null, mode: 'skeletons' }); }}>
        <Plus className="ax-create-plus" strokeWidth={2.4} /><span>{t('新建脑图', 'Mind Map')}</span><ChevronDown size={11} />
      </button>
    </div>
    <div className="ax-sidebar-hairline" />
    {showSearch && <label className="ax-sidebar-search"><Search size={13} aria-hidden="true" />
      <input ref={searchInput} autoFocus value={query} placeholder={t('筛选图谱与脑图', 'Filter Maps & Mind Maps')} aria-label={t('筛选图谱与脑图', 'Filter Maps & Mind Maps')}
        onChange={event => setQuery(event.currentTarget.value)}
        onKeyDown={event => {
          if (event.nativeEvent.isComposing || event.keyCode === 229) return;
          if (event.key === 'Escape') { setQuery(''); setShowSearch(false); treeRef.current?.focus(); }
        }} />
      <button type="button" aria-label={t('清除搜索', 'Clear Search')} onClick={() => { setQuery(''); setShowSearch(false); }}><X size={12} /></button>
    </label>}
    {error && <div className="ax-sidebar-error" role="alert"><span>{error}</span><button type="button" onClick={() => { void reload().then(() => setError(null)).catch((cause: unknown) => setError(errorText(cause))); }}>{t('重试', 'Retry')}</button></div>}
    <div ref={treeRef} className="ax-sidebar-tree" role="tree" tabIndex={0} aria-label={t('图谱与脑图目录', 'Maps and Mind Maps Tree')}
      aria-activedescendant={focusedKey && rows.some(r => r.key === focusedKey) ? treeId + focusedKey : undefined}
      onContextMenu={event => {
        if ((event.target as HTMLElement).closest('.ax-tree-row')) return;
        event.preventDefault(); event.stopPropagation();
        setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, mode: 'rootArea' });
      }}
      onKeyDown={event => handleLibraryTreeKeyDown({
        event, rows, focusedKey, expanded, isMac: isMac(), renaming: Boolean(renaming),
        onOpenSearch: () => { setShowSearch(true); requestAnimationFrame(() => searchInput.current?.select()); },
        onFocusKey: key => { setFocusedKey(key); if (key) document.getElementById(treeId + key)?.scrollIntoView({ block: 'nearest' }); },
        onToggle: toggle,
        onActivate: row => {
          if (row.kind === 'folder') toggle(row.key);
          else activateMap(row.id);
        },
        onRename: row => updateRenaming({ row, value: row.name }),
        onDelete: row => { if (!busy) setDeleting(row); },
      })}>
      {drag.showRootDropZone && (
        <div className={'ax-tree-root-dropzone' + (drag.rootDropTopActive ? ' is-active' : '')} data-tree-root-drop="true">
          <ArrowUpToLine size={12} aria-hidden="true" />
          <span>{t('拖放至此移出到顶层', 'Drop here to move to top level')}</span>
        </div>
      )}
      {rows.map(row => {
        const isSelected = renaming ? renaming.row.key === row.key : focusedKey?.startsWith('folder:') ? focusedKey === row.key : row.kind === 'map' && row.id === selected;
        const target = drag.dropTarget?.key === row.key ? drag.dropTarget.placement : null;
        const title = formatForDisplay(row.name.trim()) || (row.kind === 'folder' ? t('未命名文件夹', 'Untitled Folder') : row.mapKind === 'mindmap' ? t('未命名脑图', 'Untitled Mind Map') : t('未命名图谱', 'Untitled Map'));
        const iconNode = <span className="ax-sidebar-row-icon-box" aria-hidden="true">
          {row.kind === 'folder'
            ? <FolderSymbol />
            : row.mapKind === 'mindmap'
              ? <MindMapSymbol className={'ax-sidebar-row-icon is-symbol' + (isSelected ? ' is-note' : '')} strokeWidth={1.65} />
              : <TopologySymbol className="ax-sidebar-row-icon is-note" strokeWidth={1.75} />}
        </span>;
        return <div id={treeId + row.key} key={row.key} data-tree-row-key={row.key} role="treeitem" data-map-id={row.id} data-map-key={row.key} data-map-kind={row.kind === 'folder' ? 'folder' : row.mapKind}
          aria-level={row.depth + 1} aria-selected={isSelected} aria-expanded={row.hasChildren ? expanded.has(row.key) : undefined}
          className={'ax-tree-row' + (isSelected ? ' is-selected' : '') + (focusedKey === row.key ? ' is-focused' : '') + (drag.draggingKey === row.key ? ' is-dragging' : '') + (target ? ' drop-' + target : '') + (menu?.row?.key === row.key ? ' is-menu-open' : '')}
          style={{ '--ax-tree-depth': Math.min(row.depth, 8) } as CSSProperties}
          onPointerDown={event => drag.onRowPointerDown(event, row)}
          onContextMenu={event => { event.preventDefault(); event.stopPropagation(); setFocusedKey(row.key); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row, mode: 'row' }); }}>
          <span className="ax-tree-indent" />
          {row.hasChildren
            ? <button type="button" className="ax-tree-chevron" aria-label={(expanded.has(row.key) ? t('折叠 ', 'Collapse ') : t('展开 ', 'Expand ')) + title}
              onClick={() => { resetDoubleClick(); toggle(row.key); treeRef.current?.focus({ preventScroll: true }); }}><DisclosureChevronSymbol expanded={expanded.has(row.key)} /></button>
            : <span className="ax-tree-chevron-placeholder" />}
          {renaming?.row.key === row.key
            ? <div className="ax-tree-rename">{iconNode}<input ref={focusRename} aria-label={t('名称', 'Name')} value={renaming.value}
              onChange={event => updateRenaming({ row, value: event.currentTarget.value })}
              onBlur={commitRename}
              onKeyDown={event => { event.stopPropagation(); if (event.nativeEvent.isComposing || event.keyCode === 229) return; if (event.key === 'Enter') { event.preventDefault(); commitRename(); } else if (event.key === 'Escape') { event.preventDefault(); updateRenaming(null); treeRef.current?.focus(); } }} /></div>
            : <button type="button" className="ax-tree-label"
              onClick={event => {
                if (drag.consumeSuppressedClick()) return;
                if (checkDoubleClick(row.key, event)) {
                  event.stopPropagation();
                  if (row.kind === 'folder') toggle(row.key);
                  if (!busy) updateRenaming({ row, value: row.name });
                  return;
                }
                setFocusedKey(row.key);
                treeRef.current?.focus({ preventScroll: true });
                useWorkspaceStore.getState().setFocusContext('tree');
                if (row.kind === 'folder') toggle(row.key);
                else activateMap(row.id);
              }}
              title={row.kind === 'folder' && row.hasChildren ? title + t('（点击展开/折叠）', ' (Click to expand/collapse)') : title}>{iconNode}<span>{title}</span></button>}
          {!renaming && <span className="ax-tree-actions">
            <button type="button" aria-label={t('更多操作：', 'More actions: ') + title} onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row, mode: 'row' }); }}><MoreHorizontal size={12} /></button>
            <button type="button" aria-label={(row.kind === 'folder' ? t('添加到文件夹：', 'Add to folder: ') : t('添加子项：', 'Add child: ')) + title} onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row, mode: 'quickAdd' }); }}><Plus size={12} /></button>
          </span>}
        </div>;
      })}
      {rows.length === 0 && <div className="ax-sidebar-empty">
        <strong>{showSearch && query.trim() ? t('没有匹配的图谱或脑图', 'No Matching Maps') : t('从一张空白图谱或脑图开始', 'Start with a blank map')}</strong>
        <span>{t('新建知识图谱或思维导图，支持无限嵌套。', 'Create a Knowledge Map or Mind Map with infinite nesting.')}</span>
      </div>}
      <div className={'ax-sidebar-tree-bottom' + (drag.rootDropBottomActive ? ' is-root-drop-active' : '')} data-tree-root-drop="true"
        onClick={() => { setFocusedKey(null); treeRef.current?.focus(); }}
        onContextMenu={event => { event.preventDefault(); event.stopPropagation(); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, mode: 'rootArea' }); }} />
    </div>
    {menu && <SidebarMenu anchor={menu.anchor} items={menuItems()} onClose={closeMenu} width={menu.mode === 'rootArea' ? 188 : menu.mode === 'quickAdd' ? 210 : 244} />}
    {deleting && <MapConfirmDialog title={t('确认删除？', 'Confirm Delete?')} message={deleting.kind === 'map'
      ? t('确定永久删除「', 'Permanently delete “') + deleting.name + t('」及其独立笔记吗？', '” and its detached notes?')
      : t('确定删除文件夹「', 'Delete folder “') + deleting.name + t('」吗？其中的项目将移至上一级。', '”? Items inside will be moved up.')}
      confirmLabel={t('删除', 'Delete')} translate={t} busy={busy} onConfirm={() => { void remove(); }} onClose={() => setDeleting(null)} />}
    {drag.dragGhost}
  </section>;
}
