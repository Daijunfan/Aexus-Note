import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ArrowUpToLine, ChevronRight, Copy, Pencil, Plus, Trash2 } from 'lucide-react';
import { isMac } from '../common/models';
import { FolderBadgePlusSymbol, FolderSymbol } from '../sidebar/ui';
import type { DragEvent as ReactDragEvent, ReactNode } from 'react';
import { afterWorkspaceInert, isTextEditingTarget, registerWorkspaceCommand, useWorkspaceStore } from '../../store';
import { flushWorkspaceChanges } from '../../store/transitions';
import { MapConfirmDialog } from './MapDialog';
import { MapInlineField } from './MapObjects';
import { TopologySymbol } from './MapSymbols';
import { MapPopover } from './MapPopover';
import { errorText, mapApi, requireEntityToken } from './mapApi';
import { mergeMapSummaries, subscribeMapSummaries } from './metadata';
import { useMapLanguage } from './platform';
import { useMapStoreGeneration, useMapStoreLease } from './storeLifetime';
import type { MapFolder, MapSummary, MapWorkspaceProps, Point } from './types';
import './map.css';

interface LibraryItem { draft?: string; kind: 'map' | 'folder'; id: string; name: string; parentId: string | null; expectedUpdatedAt: number }
interface ItemMenu { point: Point; item: LibraryItem | null }
const asMap = (map: MapSummary): LibraryItem => ({ kind: 'map', id: map.id, name: map.title, parentId: map.folderId, expectedUpdatedAt: map.updatedAt });
const asFolder = (folder: MapFolder): LibraryItem => ({ kind: 'folder', id: folder.id, name: folder.name, parentId: folder.parentId, expectedUpdatedAt: folder.updatedAt });
const dragType = 'application/x-aexus-map';
const folderDragType = 'application/x-aexus-map-folder';
export function MapLibrary(props: MapWorkspaceProps = {}) {
  const generation = useMapStoreGeneration();
  return <MapLibraryOwner key={generation} {...props} />;
}
function MapLibraryOwner({ selectedId, onSelect }: MapWorkspaceProps) {
  const store = useMapStoreLease();
  const flush = useCallback(async () => { store.assert(); await flushWorkspaceChanges(); store.assert(); }, [store]);
  const sharedId = useWorkspaceStore(state => state.selectedId);
  const revision = useWorkspaceStore(state => state.revision);
  const selected = selectedId === undefined ? sharedId : selectedId;
  const t = useMapLanguage();
  const [maps, setMaps] = useState<MapSummary[]>([]);
  const [folders, setFolders] = useState<MapFolder[]>([]);
  const mapsRef = useRef<MapSummary[]>([]);
  const treeRef = useRef<HTMLDivElement>(null);
  const pendingDeleteFocusId = useRef<string | null | undefined>(undefined);
  const ownedVersions = useRef(new Map<string, Map<number, number>>());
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
  const [expanded, setExpanded] = useState(new Set<string>());
  const [focusedFolder, setFocusedFolder] = useState<string | null>(null);
  const [dropTarget, setDropTarget] = useState<string | null>(null);
  const [menu, setMenu] = useState<ItemMenu | null>(null);
  const [renaming, setRenaming] = useState<LibraryItem | null>(null);
  const [deleting, setDeleting] = useState<LibraryItem | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const select = useCallback((id: string | null) => {
    store.assert();
    if (onSelect) onSelect(id); else useWorkspaceStore.getState().navigateTo('map', id);
    setFocusedFolder(null);
  }, [onSelect]);
  const reload = useCallback(async () => {
    store.assert();
    const [nextMaps, nextFolders] = await Promise.all([mapApi.list(), mapApi.folders()]);
    receiveMaps(nextMaps); setFolders(nextFolders);
  }, []);
  const isMapActive = useWorkspaceStore(state => state.section === 'map');
  const dirtyRef = useRef(true);
  const lastRevisionRef = useRef<number | null>(null);
  useEffect(() => { if (!isMapActive) setMenu(null); }, [isMapActive]);
  useEffect(() => {
    if (lastRevisionRef.current !== revision) {
      lastRevisionRef.current = revision;
      dirtyRef.current = true;
    }
    if (!isMapActive || !dirtyRef.current) return;
    let active = true;
    void Promise.all([mapApi.list(), mapApi.folders()]).then(([nextMaps, nextFolders]) => {
      if (active) { dirtyRef.current = false; receiveMaps(nextMaps); setFolders(nextFolders); setError(null); }
    }).catch((cause: unknown) => { if (active) setError(errorText(cause)); });
    return () => { active = false; };
  }, [revision, isMapActive, receiveMaps]);
  useEffect(() => {
    const folderById = new Map(folders.map(folder => [folder.id, folder]));
    setFocusedFolder(current => current && folderById.has(current) ? current : null);
    const parents = new Set<string>();
    let parentId = maps.find(map => map.id === selected)?.folderId;
    while (parentId && !parents.has(parentId)) {
      parents.add(parentId); parentId = folderById.get(parentId)?.parentId;
    }
    if (parents.size > 0) setExpanded(current => new Set([...current, ...parents]));
  }, [selected, maps, folders]);
  useEffect(() => subscribeMapSummaries((summary, previousVersion) => {
    if (!store.current()) return;
    const versions = ownedVersions.current.get(summary.id) ?? new Map<number, number>();
    versions.set(previousVersion, summary.updatedAt); ownedVersions.current.set(summary.id, versions);
    const current = mapsRef.current;
    const next = current.some(map => map.id === summary.id) ? current.map(map => map.id === summary.id ? summary : map) : [...current, summary];
    mapsRef.current = next; setMaps(next);
  }), []);
  const perform = async (action: () => Promise<void>) => {
    setBusy(true); setError(null);
    try { await flush(); await action(); await reload(); useWorkspaceStore.getState().refresh(); }
    catch (cause) { if (store.current()) setError(errorText(cause)); }
    finally { if (store.current()) setBusy(false); }
  };
  const create = (kind: LibraryItem['kind'], parentId: string | null) => {
    setMenu(null);
    void perform(async () => {
      if (parentId) setExpanded(current => new Set([...current, parentId]));
      if (kind === 'map') {
        const created = await mapApi.create(t('未命名图谱', 'Untitled Map'), parentId);
        select(created.id);
        setRenaming(asMap({ ...created, nodeCount: created.nodes.length, edgeCount: created.edges.length }));
      } else {
        const created = await mapApi.createFolder(t('新建文件夹', 'New Folder'), parentId);
        setFocusedFolder(created.id); setExpanded(current => new Set([...current, created.id]));
        setRenaming(asFolder(created));
      }
    });
  };
  const saveName = (item: LibraryItem, name: string) => {
    setRenaming(null);
    if (!name || name === item.name) return;
    void perform(async () => {
      try {
        if (item.kind === 'map') await mapApi.patch(item.id, { title: name }, mutationToken(item.id, item.expectedUpdatedAt));
        else await mapApi.renameFolder(item.id, name, item.expectedUpdatedAt);
      } catch (cause) {
        // Keep the rejected text and the original version. Never rebase a rename silently.
        if (store.current()) setRenaming({ ...item, draft: name });
        throw cause;
      }
    });
  };
  const duplicate = async (id: string) => {
    const title = mapsRef.current.find(map => map.id === id)?.title;
    const created = await mapApi.duplicate(id, title ? title + t(' 副本', ' Copy') : undefined);
    select(created.id);
  };
  const { foldersByParent, mapsByParent, flatItems } = useMemo(() => {
    const sm = [...maps].sort((a, b) => a.sortOrder - b.sortOrder || b.updatedAt - a.updatedAt);
    const sf = [...folders].sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));
    const fIds = new Set(folders.map(folder => folder.id));
    const foldersMap = new Map<string | null, MapFolder[]>();
    const mapsMap = new Map<string | null, MapSummary[]>();
    for (const folder of sf) {
      const parent = folder.parentId && fIds.has(folder.parentId) ? folder.parentId : null;
      const bucket = foldersMap.get(parent);
      if (bucket) bucket.push(folder); else foldersMap.set(parent, [folder]);
    }
    for (const map of sm) {
      const parent = map.folderId && fIds.has(map.folderId) ? map.folderId : null;
      const bucket = mapsMap.get(parent);
      if (bucket) bucket.push(map); else mapsMap.set(parent, [map]);
    }
    const list: LibraryItem[] = [];
    const visit = (parentId: string | null) => {
      for (const folder of foldersMap.get(parentId) ?? []) {
        list.push(asFolder(folder));
        if (expanded.has(folder.id)) visit(folder.id);
      }
      for (const map of mapsMap.get(parentId) ?? []) list.push(asMap(map));
    };
    visit(null);
    return { foldersByParent: foldersMap, mapsByParent: mapsMap, flatItems: list };
  }, [maps, folders, expanded]);
  const flatItemsRef = useRef<LibraryItem[]>(flatItems);
  flatItemsRef.current = flatItems;
  useEffect(() => registerWorkspaceCommand('file.delete', () => {
    const focused = document.activeElement?.closest<HTMLElement>('[role="treeitem"][data-map-id]');
    const id = focused?.dataset.mapId ?? focusedFolder ?? selected;
    const kind = focused?.dataset.mapKind ?? (focusedFolder ? 'folder' : 'map');
    const match = flatItemsRef.current.find(item => item.id === id && item.kind === kind);
    if (!match) return false;
    setDeleting(match);
    return true;
  }, {
    priority: 90,
    when: () => useWorkspaceStore.getState().section === 'map' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing && !isTextEditingTarget(document.activeElement),
  }), [focusedFolder, selected]);
  const remove = async () => {
    if (!deleting) return;
    const target = deleting;
    const before = flatItemsRef.current;
    const idx = before.findIndex(item => item.id === target.id && item.kind === target.kind);
    const nextSibling = before.slice(idx + 1).find(item => !(item.id === target.id && item.kind === target.kind))
      ?? before.slice(0, Math.max(0, idx)).reverse().find(item => !(item.id === target.id && item.kind === target.kind))
      ?? null;
    await perform(async () => {
      if (target.kind === 'map') {
        const current = mapsRef.current.find(map => map.id === target.id);
        if (!current) throw new Error(t('图谱已不存在，请刷新。', 'The map no longer exists. Reload the library.'));
        await mapApi.remove(target.id, mutationToken(target.id, target.expectedUpdatedAt));
        useWorkspaceStore.getState().forgetEntity(target.id, 'map');
        if (selected === target.id) {
          const visibleMaps = before.filter(item => item.kind === 'map');
          const mIdx = visibleMaps.findIndex(item => item.id === target.id);
          select(visibleMaps[mIdx + 1]?.id ?? visibleMaps[mIdx - 1]?.id ?? null);
        }
        if (nextSibling?.kind === 'folder') setFocusedFolder(nextSibling.id);
      } else {
        const current = folders.find(folder => folder.id === target.id);
        if (!current) throw new Error(t('文件夹已不存在，请刷新。', 'The folder no longer exists. Reload the library.'));
        await mapApi.removeFolder(target.id, target.expectedUpdatedAt);
        if (focusedFolder === target.id) {
          if (nextSibling?.kind === 'folder') setFocusedFolder(nextSibling.id);
          else { setFocusedFolder(null); if (nextSibling) select(nextSibling.id); }
        }
      }
      pendingDeleteFocusId.current = nextSibling?.id ?? null;
      setDeleting(null);
    });
  };
  useEffect(() => {
    if (deleting !== null || pendingDeleteFocusId.current === undefined) return;
    const targetId = pendingDeleteFocusId.current;
    pendingDeleteFocusId.current = undefined;
    const applyFocus = () => afterWorkspaceInert(() => {
      if (!treeRef.current || treeRef.current.closest('[hidden], [inert]') || useWorkspaceStore.getState().section !== 'map') return;
      const el = targetId
        ? treeRef.current?.querySelector<HTMLElement>(`[role="treeitem"][data-map-id="${CSS.escape(targetId)}"]`)
        : treeRef.current?.querySelector<HTMLElement>('[role="treeitem"]');
      (el ?? treeRef.current)?.focus({ preventScroll: true });
      useWorkspaceStore.getState().setFocusContext('tree');
    });
    applyFocus();
    const raf = requestAnimationFrame(applyFocus);
    return () => cancelAnimationFrame(raf);
  }, [deleting, maps, folders]);
  const toggle = (id: string) => setExpanded(current => {
    const next = new Set(current);
    if (next.has(id)) next.delete(id); else next.add(id);
    return next;
  });
  const move = (item: LibraryItem, folderId: string | null) => {
    setDropTarget(null);
    if (folderId === item.parentId || item.id === folderId) return;
    void perform(async () => {
      if (item.kind === 'folder') await mapApi.moveFolder(item.id, folderId, item.expectedUpdatedAt);
      else await mapApi.patch(item.id, { folderId }, mutationToken(item.id, item.expectedUpdatedAt));
      if (folderId) setExpanded(current => new Set([...current, folderId]));
    });
  };
  const dragOver = (event: ReactDragEvent, folderId: string | null) => {
    const types = event.dataTransfer.types;
    if (!types.includes(dragType) && !types.includes(folderDragType)) return;
    event.preventDefault(); event.stopPropagation(); setDropTarget(folderId || 'root');
  };
  const drop = (event: ReactDragEvent, folderId: string | null) => {
    event.preventDefault(); event.stopPropagation(); setDropTarget(null);
    const mapId = event.dataTransfer.getData(dragType), draggedFolderId = event.dataTransfer.getData(folderDragType);
    const map = maps.find(item => item.id === mapId), folder = folders.find(item => item.id === draggedFolderId);
    if (map) move(asMap(map), folderId);
    else if (folder) move(asFolder(folder), folderId);
  };
  const row = (item: LibraryItem, depth: number) => {
    const isFolder = item.kind === 'folder', active = !isFolder && item.id === selected;
    const selectedRow = isFolder ? item.id === focusedFolder : active && !focusedFolder;
    const open = isFolder && expanded.has(item.id), target = isFolder ? item.id : item.parentId;
    const edit = renaming?.id === item.id && renaming.kind === item.kind ? renaming : null;
    const classes = ['map-library-row', selectedRow ? 'is-selected' : active ? 'is-active' : '',
      isFolder && dropTarget === item.id ? 'is-drop' : ''].join(' ');
    const choose = () => {
      if (edit) return;
      if (isFolder) { setFocusedFolder(item.id); toggle(item.id); }
      else void flush().then(() => select(item.id)).catch((cause: unknown) => setError(errorText(cause)));
    };
    return <div key={item.id} role="treeitem" data-map-id={item.id} data-map-kind={item.kind} aria-level={depth + 1} aria-selected={selectedRow} aria-expanded={isFolder ? open : undefined}
      tabIndex={edit ? -1 : 0} className={classes} aria-current={active ? 'page' : undefined} style={{ paddingLeft: 6 + depth * 14 }}
      draggable={!edit} onDragStart={event => {
        event.dataTransfer.setData(isFolder ? folderDragType : dragType, item.id);
        event.dataTransfer.effectAllowed = 'move';
      }}
      onDragEnd={() => setDropTarget(null)} onDragOver={event => dragOver(event, target)} onDrop={event => drop(event, target)}
      onClick={event => {
        event.currentTarget.focus({ preventScroll: true });
        useWorkspaceStore.getState().setFocusContext('tree');
        choose();
      }} onDoubleClick={() => { if (!edit) setRenaming(item); }}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229 || edit) return;
        if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
          event.preventDefault();
          const els = Array.from(treeRef.current?.querySelectorAll<HTMLElement>('[role="treeitem"]') ?? []);
          const pos = els.indexOf(event.currentTarget);
          els[Math.max(0, Math.min(els.length - 1, pos + (event.key === 'ArrowDown' ? 1 : -1)))]?.focus();
          return;
        }
        if (isFolder && (event.key === 'ArrowRight' || event.key === 'ArrowLeft')) {
          event.preventDefault();
          if ((event.key === 'ArrowRight') !== open) toggle(item.id);
          return;
        }
        if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); choose(); }
        if (event.key === 'F2') { event.preventDefault(); setRenaming(item); }
        if (((isMac() ? event.metaKey : event.ctrlKey) && (event.key === 'Backspace' || event.key === 'Delete'))
          || (!isMac() && event.key === 'Delete' && !event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey)) {
          event.preventDefault(); event.stopPropagation(); setDeleting(item);
        }
      }}
      onContextMenu={event => {
        event.stopPropagation();
        if (edit) return;
        event.preventDefault(); setMenu({ point: { x: event.clientX, y: event.clientY }, item });
      }}>
      {isFolder ? <>
        <button className="map-library-disclosure" aria-label={open ? t('折叠', 'Collapse') : t('展开', 'Expand')} aria-expanded={open}
          onKeyDown={event => event.stopPropagation()} onClick={event => { event.stopPropagation(); toggle(item.id); }}>
          <ChevronRight size={10} strokeWidth={2.5} />
        </button>
        <FolderSymbol className="map-library-folder-icon" filled={open} />
      </> : <><span className="map-library-indent" /><TopologySymbol className="map-library-topo-icon" strokeWidth={active ? 2.1 : 1.75} /></>}
      {edit ? <MapInlineField value={edit.draft ?? edit.name} label={isFolder ? t('文件夹名称', 'Folder Name') : t('图谱名称', 'Map Name')}
        onCommit={name => saveName(edit, name)} onCancel={() => setRenaming(null)} /> : <span className="map-library-title">{item.name}</span>}
    </div>;
  };
  const tree = (parentId: string | null, depth: number): ReactNode => <>
    {(foldersByParent.get(parentId) ?? []).map(folder => <div className="map-library-branch" key={folder.id}>
      {row(asFolder(folder), depth)}
      {expanded.has(folder.id) && <div className="map-library-group" role="group">{tree(folder.id, depth + 1)}</div>}
    </div>)}
    {(mapsByParent.get(parentId) ?? []).map(map => row(asMap(map), depth))}
  </>;
  const target = menu?.item;
  return <nav className="aexus-map-theme map-library" data-workspace-focus="tree" aria-label={t('图谱资料库', 'Map Library')}>
    <header onDragOver={event => dragOver(event, null)} onDrop={event => drop(event, null)}>
      <strong>{t('图谱', 'Maps')}</strong><span />
      <button className="map-icon-button" disabled={busy} title={t('新建文件夹', 'New Folder')} aria-label={t('新建文件夹', 'New Folder')}
        onClick={() => create('folder', focusedFolder)}><FolderBadgePlusSymbol className="map-hdr-folder-plus" /></button>
    </header>
    <button className="map-library-new" disabled={busy} title={t('新建图谱', 'Create New Map')}
      onClick={() => create('map', focusedFolder)}><Plus className="map-create-plus" strokeWidth={2.4} /><span>{t('新建图谱', 'New Map')}</span></button>
    {error && <div className="map-error" role="alert"><span>{error}</span><button onClick={() => {
      void reload().then(() => setError(null)).catch((cause: unknown) => setError(errorText(cause)));
    }}>{t('重新载入', 'Reload')}</button></div>}
    <div ref={treeRef} className="map-library-tree" role="tree" tabIndex={-1} aria-label={t('图谱', 'Maps')} onDragOver={event => dragOver(event, null)}
      onDrop={event => drop(event, null)} onDragLeave={event => { if (!(event.relatedTarget instanceof Node) || !event.currentTarget.contains(event.relatedTarget)) setDropTarget(null); }}
      onClick={event => { if (event.target instanceof Element && !event.target.closest('.map-library-row')) setFocusedFolder(null); }}
      onContextMenu={event => { event.preventDefault(); setMenu({ point: { x: event.clientX, y: event.clientY }, item: null }); }}>
      {tree(null, 0)}
      {!maps.length && !folders.length && <div className="map-library-empty">
        <strong>{t('从一张空白图谱开始', 'Start with a blank map')}</strong>
        <span>{t('新建图谱或文件夹来组织拓扑关系。', 'Create a map or folder to organize topologies.')}</span>
      </div>}
      {dropTarget === 'root' && <div className="map-library-drop"><ArrowUpToLine size={13} />{t('拖放到此处移至顶层', 'Drop here to move to top level')}</div>}
    </div>
    {menu && <MapPopover anchor={menu.point} onClose={() => setMenu(null)} label={t('图谱资料库操作', 'Map Library Actions')}>
      {(!target || target.kind === 'folder') && <>
        <button className="map-menu-row" onClick={() => create('map', target?.id ?? null)}><Plus size={14} /><span>{target ? t('在此文件夹新建图谱', 'New Map Here') : t('新建图谱', 'New Map')}</span></button>
        <button className="map-menu-row" onClick={() => create('folder', target?.id ?? null)}><FolderBadgePlusSymbol size={15} /><span>{target ? t('新建子文件夹', 'New Subfolder') : t('新建文件夹', 'New Folder')}</span></button>
        {target && <div className="map-menu-divider" />}
      </>}
      {target && <>
        <button className="map-menu-row" onClick={() => { setRenaming(target); setMenu(null); }}><Pencil size={14} /><span>{t('重命名', 'Rename')}</span></button>
        {target.kind === 'map' && <button className="map-menu-row" onClick={() => { setMenu(null); void perform(() => duplicate(target.id)); }}><Copy size={14} /><span>{t('创建副本', 'Duplicate')}</span></button>}
        {target.parentId && <button className="map-menu-row" onClick={() => { setMenu(null); move(target, null); }}><ArrowUpToLine size={14} /><span>{t('移至顶层', 'Move to Top Level')}</span></button>}
        <div className="map-menu-divider" />
        <button className="map-menu-row is-destructive" onClick={() => { setDeleting(target); setMenu(null); }}><Trash2 size={14} /><span>{target.kind === 'map' ? t('删除图谱', 'Delete Map') : t('删除文件夹', 'Delete Folder')}</span></button>
      </>}
    </MapPopover>}
    {deleting && <MapConfirmDialog title={t('确认删除？', 'Confirm Delete?')} message={deleting.kind === 'map'
      ? t('确定永久删除图谱「', 'Permanently delete map “') + deleting.name + t('」及其独立 Map 笔记吗？', '” and its detached Map notes?')
      : t('确定删除文件夹「', 'Delete folder “') + deleting.name + t('」吗？其中的图谱将移至上一级。', '”? Maps inside will be moved up.')}
      confirmLabel={t('删除', 'Delete')} translate={t} busy={busy} onConfirm={() => { void remove(); }} onClose={() => setDeleting(null)} />}
  </nav>;
}
