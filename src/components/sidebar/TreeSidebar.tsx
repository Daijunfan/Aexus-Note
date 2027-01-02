import { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent } from 'react';
import { ArrowLeft, ArrowUpToLine, ChevronDown, Copy, FilePlus2, FileText, FolderInput, Home, Link2, LoaderCircle, LockKeyhole, MoreHorizontal, Pencil, Pin, Plus, Search, SquarePen, Table2, Trash2, X, Zap } from 'lucide-react';
import { request } from '../../api';
import type { MapBindingRef } from '../../types/cross-links';
import { useResource } from '../common/useResource';
import { MapLinkButton } from '../notes/NoteChrome';
import { formatForDisplay } from '../common/formulaDisplay';
import { isDeleteShortcut } from '../common/keyboard';
import { makeRichText } from '../editor/model';
import { requestNewNoteFocus } from '../editor/NoteEditor';
import { createStudioPageInit } from '../workspace/studioPageCatalog';
import type { StudioPageKind } from '../workspace/studioPageCatalog';
import { buildPageCreationItems } from './pageMenuItems';
import { afterWorkspaceInert, isTextEditingTarget, registerWorkspaceCommand, useWorkspaceStore } from '../../store';
import type { SidebarProps } from './props';
import { indexTree, itemKey } from './model';
import type { DropPlacement, NoteScope, TreeDestination, TreeKind, TreeRow } from './model';
import { useFastDoubleClick, usePointerTreeDrag } from './libraryTree';
import * as sidebarApi from './sidebarApi';
import { SidebarRows } from './SidebarRows';
import { useInlineRename } from './useInlineRename';
import { useSidebarProjection } from './useSidebarProjection';
import { anchorAt, DisclosureChevronSymbol, EllipsisSymbol, FolderBadgePlusSymbol, FolderSymbol, isMacPlatform, primaryKey, primaryModifier, RowIcon, SidebarConfirmDialog, SidebarMenu, useSidebarLabels } from './ui';
import type { MenuAnchor, SidebarMenuItem } from './ui';

interface OpenMenu { anchor: MenuAnchor; row: TreeRow | null; quickAdd?: boolean; noteList?: boolean; rootArea?: boolean; newPageMenu?: boolean }

interface TreeSidebarProps extends SidebarProps {
  onSelect: (id: string, kind?: string, subId?: string) => void;
  createFolderRequest?: number | null;
  onCreateFolderRequestConsumed?: () => void;
}

export function TreeSidebar({ library: data, onLibraryChange: setData, section, selectedId, revision, defaultSort = 'dateEdited', sortDirection = 'descending', newNoteStartsWith = 'title', noteQuery: query, noteSearchIds, onNoteQueryChange: setQuery, onNoteDestinationChange, onSelect, onReserveSectionIntent, onSectionChange, onError, onChanged, onBeforeMutation, onCreationDestinationChange, onVisibleNotesChange, createFolderRequest, onCreateFolderRequestConsumed }: TreeSidebarProps) {
  const l = useSidebarLabels();
  const treeId = useId();
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [epoch, setEpoch] = useState(0);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [scope, setScope] = useState<NoteScope>('tree');
  const [noteScope, setNoteScope] = useState<Exclude<NoteScope, 'tree'>>('all');
  const [showTreeSearch, setShowTreeSearch] = useState(false);
  const quickTarget = useWorkspaceStore(state => state.activeTarget.noteScope === 'quick' ? state.activeTarget : null);
  useEffect(() => {
    if (section !== 'notes' || !quickTarget) return;
    setScope('quick'); setNoteScope('quick'); setQuery(''); setShowTreeSearch(false);
  }, [section, quickTarget, setQuery]);
  // Only deliberate disclosure is retained between sidebar mounts. An
  // externally selected page contributes a temporary reveal path of its own.
  const [explicit, setExplicit] = useState<Set<string>>(() => new Set());
  const [revealed, setRevealed] = useState<Set<string>>(() => new Set());
  const expanded = useMemo(() => new Set([...explicit, ...revealed]), [explicit, revealed]);
  const branches = useMemo(() => indexTree(data), [data]);
  const [focused, setFocused] = useState<string | null>(null);
  const [menu, setMenu] = useState<OpenMenu | null>(null);
  const [confirmDeleteFolder, setConfirmDeleteFolder] = useState<TreeRow | null>(null);
  const searchInput = useRef<HTMLInputElement>(null);
  const treeRef = useRef<HTMLDivElement>(null);
  const panelRef = useRef<HTMLElement>(null);
  const nativeDelete = useRef<() => boolean>(() => false);
  const suppressReveal = useRef<string | null>(null);
  const revealedSelection = useRef<string | null>(null);
  const cancelDragRef = useRef<() => void>(() => undefined);
  const { checkDoubleClick, resetDoubleClick } = useFastDoubleClick(320);
  const closeMenu = useCallback(() => setMenu(null), []);
  const treeQuery = showTreeSearch ? query : '';
  const rows = useMemo(() => branches.project(expanded, treeQuery), [branches, expanded, treeQuery]);
  const selectedRow = useMemo(() => focused ? rows.find(row => row.key === focused) : undefined, [focused, rows]);
  const focusedRowId = scope === 'tree' && selectedRow ? treeId + selectedRow.key : undefined;
  const isCurrent: () => boolean = useSidebarProjection(detail => {
    libraryDirty.current = true;
    const ids = detail?.noteIds && new Set(detail.noteIds.map(id => id.toLowerCase()));
    const affected = (row: { id: string; isLocked: boolean }) =>
      ids ? ids.has(row.id.toLowerCase()) : row.isLocked || detail?.operation === 'note.lock';
    renameSession.discardIfRevoked(row => row.kind === 'notes' && affected(row));
    setMenu(null); setConfirmDeleteFolder(null); setError(null); setLoading(true);
    cancelDragRef.current();
    setData(previous => ({
      ...previous,
      entries: previous.entries.map(item => item.kind === 'notes' && affected(item)
        ? { ...item, isLocked: true } : item),
      notes: previous.notes.map(note => affected(note)
        ? { ...note, isLocked: true, snippet: '', tags: [] } : note),
    }));
  });
  const report = (value: unknown) => { if (!isCurrent()) return; const message = sidebarApi.errorMessage(value); setError(message); onError?.(message); };
  const reload = () => { if (!isCurrent()) return; setEpoch(value => value + 1); onChanged?.(); };
  const renameSession = useInlineRename({ onBeforeMutation, onSaved: reload, onError: report });
  const { draft: renaming, setDraft: setRenaming } = renameSession;
  const displayError = renameSession.failure ?? error;

  const isTreeActive = section === 'notes' || section === 'pages';
  const isTreeVisible = useCallback(() => {
    const current = useWorkspaceStore.getState().section;
    return isCurrent() && (current === 'notes' || current === 'pages')
      && !!panelRef.current && !panelRef.current.closest('[hidden], [inert]');
  }, [isCurrent]);
  const mapLinks = useResource<{ byNoteId: Record<string, MapBindingRef[]> }>('topology.bindingsByNote', {}, revision, true, isTreeActive);
  const byNote = useMemo(() => new Map(Object.entries(mapLinks.data?.byNoteId ?? {})), [mapLinks.data]);
  const mapButton = (noteId: string) => {
    const bindings = byNote.get(noteId.toUpperCase());
    if (!bindings?.length || !isTreeActive) return null;
    return <MapLinkButton sidebar bindings={bindings} onOpen={(mapId, kind, nodeId) => {
      if (!isCurrent()) return;
      // The shell's legacy two-argument Sidebar wrappers omit the node id.
      const event = new CustomEvent('aexus:open-map-node', { detail: { mapId, nodeId }, cancelable: true });
      if (window.dispatchEvent(event)) onSelect(mapId, kind, nodeId);
    }} />;
  };
  const libraryDirty = useRef(true);
  const skipRevisionFetchRef = useRef<number | null>(null);
  useEffect(() => { if (!isTreeActive) setMenu(null); }, [isTreeActive]);
  useEffect(() => {
    if (skipRevisionFetchRef.current !== null && revision === skipRevisionFetchRef.current) {
      skipRevisionFetchRef.current = null;
      return;
    }
    skipRevisionFetchRef.current = null;
    libraryDirty.current = true;
  }, [revision, epoch, defaultSort, sortDirection]);
  useEffect(() => {
    if (!isTreeActive || !libraryDirty.current) return;
    let active = true;
    setLoading(true);
    void sidebarApi.loadLibrary({ sort: defaultSort, direction: sortDirection }).then(next => {
      if (active && isCurrent()) { libraryDirty.current = false; setData(next); setError(null); }
    })
      .catch(reason => { if (active && isCurrent()) { const message = sidebarApi.errorMessage(reason); setError(message); onError?.(message); } })
      .finally(() => { if (active && isCurrent()) setLoading(false); });
    return () => { active = false; };
  }, [isTreeActive, revision, epoch, onError, defaultSort, sortDirection, isCurrent, setData]);

  useEffect(() => {
    if (!isCurrent()) return;
    const folder = section === 'pages' && selectedId ? branches.folders.get(selectedId) : undefined;
    const kind = section === 'pages' ? 'notion' : 'notes';
    const selected = !folder && selectedId ? branches.entries.get(itemKey(kind, selectedId)) : undefined;
    if (!selectedId || (!folder && !selected)) {
      if (selectedId && loading) return;
      if (revealedSelection.current !== null) {
        setRevealed(new Set());
        if (!selectedId && section === 'pages') setFocused(null);
      }
      revealedSelection.current = null;
      suppressReveal.current = null;
      return;
    }
    const key = folder ? itemKey('folder', folder.id) : itemKey(kind, selectedId);
    const path = branches.ancestorsOf(key);
    const revealKey = JSON.stringify([key, ...path]);
    if (revealedSelection.current === revealKey) return;
    revealedSelection.current = revealKey;
    setFocused(key);
    if (folder) {
      onCreationDestinationChange?.({ folderId: folder.id, parent: null });
      path.add(key);
    } else if (selected) {
      if (selected.kind === 'notion') {
        onCreationDestinationChange?.(selected.parent
          ? { parent: selected.parent, folderId: selected.folderId ?? data.defaultFolderId ?? undefined }
          : { folderId: selected.folderId ?? data.defaultFolderId ?? undefined, parent: null });
      } else {
        const dest = branches.noteDestination(selected.parent ? { parent: selected.parent } : { folderId: selected.folderId });
        onCreationDestinationChange?.('parent' in dest ? dest : { folderId: dest.folderId ?? data.defaultFolderId ?? undefined, parent: null });
      }
      if (suppressReveal.current !== key && branches.hasChildren(key)) path.add(key);
    }
    // The Swift disclosure engine consumes this guard once, outside state
    // updaters so React replay cannot expand a row the user just folded.
    suppressReveal.current = null;
    setRevealed(previous => previous.size === path.size && [...path].every(id => previous.has(id)) ? previous : path);
  }, [branches, data, selectedId, section, loading, isCurrent, onCreationDestinationChange]);

  useEffect(() => {
    if (section === 'pages') { setScope('tree'); setShowTreeSearch(false); }
  }, [section]);
  useEffect(() => {
    if (focusedRowId) document.getElementById(focusedRowId)?.scrollIntoView({ block: 'nearest' });
  }, [focusedRowId]);

  const run = async (action: () => Promise<void>, options?: { alreadyLoaded?: boolean }) => {
    if (busyRef.current || !isCurrent()) return;
    busyRef.current = true; setBusy(true); setError(null);
    try {
      await onBeforeMutation?.();
      if (!isCurrent()) return;
      await action();
      if (options?.alreadyLoaded) {
        libraryDirty.current = false;
        skipRevisionFetchRef.current = useWorkspaceStore.getState().revision + 1;
        onChanged?.();
      } else {
        reload();
      }
    } catch (reason) {
      if (isCurrent()) { report(reason); setEpoch(value => value + 1); }
    }
    finally { busyRef.current = false; setBusy(false); }
  };
  const afterRename = (action: () => void) => {
    if (!renaming) { action(); return; }
    void renameSession.commit().then(saved => { if (saved && isCurrent()) action(); });
  };
  const setScopeAndClear = (next: NoteScope) => {
    const originSection = useWorkspaceStore.getState().section;
    if (originSection !== section) return;
    const switchesToNotes = next !== 'tree' && originSection === 'pages';
    // Reserve the section-switch intent synchronously at click time, before awaiting rename/page flush.
    const keepIntent = switchesToNotes ? onReserveSectionIntent?.() : undefined;
    const applyFilter = () => {
      setScope(next); setShowTreeSearch(false);
      if (next !== 'tree') { setNoteScope(next); setQuery(''); }
    };
    void renameSession.commit().then(saved => {
      if (!saved || !isCurrent() || (keepIntent && !keepIntent()) || useWorkspaceStore.getState().section !== originSection) return;
      if (switchesToNotes) {
        onSectionChange('notes', {
          intentGuard: keepIntent,
          canCommit: () => isCurrent() && useWorkspaceStore.getState().section === originSection,
          onCommit: applyFilter,
        });
        return;
      }
      applyFilter();
    });
  };
  const openPagesHome = () => {
    const originSection = useWorkspaceStore.getState().section;
    if (originSection !== section) return;
    void renameSession.commit().then(saved => {
      if (!saved || !isCurrent() || useWorkspaceStore.getState().section !== originSection) return;
      setFocused(null); onCreationDestinationChange?.({ parent: null }); onSelect('', 'notion');
    });
  };
  const expandBranch = (key: string) => {
    if (!isCurrent()) return;
    // An explicit expansion of a descendant keeps its enclosing path visible.
    const parents = branches.ancestorsOf(key);
    setExplicit(previous => new Set([...previous, ...parents, key]));
  };
  const toggle = (key: string) => {
    if (!expanded.has(key)) { expandBranch(key); return; }
    const withoutKey = (previous: Set<string>) => {
      if (!previous.has(key)) return previous;
      const next = new Set(previous);
      next.delete(key);
      return next;
    };
    setExplicit(withoutKey);
    setRevealed(withoutKey);
  };
  const destinationFor = (row?: TreeRow | null, inside = false): TreeDestination => {
    if (row?.kind === 'folder') return { folderId: row.id };
    if (row && inside) return { parent: { kind: row.kind as TreeKind, id: row.id } };
    const kind = row?.kind ?? (section === 'pages' ? 'notion' : 'notes');
    const entry = branches.entries.get(itemKey(kind, row?.id ?? selectedId ?? ''));
    if (entry?.parent) return { parent: entry.parent };
    return { folderId: entry?.folderId ?? data.defaultFolderId };
  };
  const createNote = (target = destinationFor(selectedRow)) => {
    const destination = branches.noteDestination(target);
    void run(async () => {
      const document = { schemaVersion: 1, segments: [makeRichText('', newNoteStartsWith)] };
      const ref = scope === 'quick'
        ? await request<{ id: string }>('note.create', { folderId: 'folderId' in destination ? destination.folderId : data.defaultFolderId, isQuickNote: true, document })
        : await sidebarApi.createPage('notes', destination, '', document);
      if (!isCurrent()) return;
      if (noteScope === 'locked' || scope === 'locked') {
        setNoteScope('all');
        if (scope === 'locked') setScope('all');
      }
      requestNewNoteFocus(ref.id);
      onSelect(ref.id, 'notes');
    });
  };
  const createStudioPage = (kind: StudioPageKind, destination: TreeDestination) => {
    void run(async () => {
      const init = createStudioPageInit(kind, l('中文', 'EN') === '中文');
      const ref = await sidebarApi.createPage('notion', destination, init.title, undefined, init);
      if (!isCurrent()) return;
      const parent = 'parent' in destination ? destination.parent : null;
      const folderId = 'folderId' in destination ? destination.folderId
        : branches.entries.get(itemKey(destination.parent.kind, destination.parent.id))?.folderId ?? data.defaultFolderId;
      // Project the committed row immediately, then reconcile ordering on reload.
      setData(prev => prev.entries.some(e => e.id === ref.id && e.kind === ref.kind) ? prev : {
        ...prev, entries: [...prev.entries, { ...ref, title: init.title, icon: init.icon, parent, folderId,
          isDeleted: false, isLocked: false, sortOrder: Number.MAX_SAFE_INTEGER }],
      });
      setScope('tree'); setShowTreeSearch(false); setQuery('');
      setFocused(itemKey(ref.kind, ref.id));
      onSelect(ref.id, ref.kind);
    });
  };
  const newFolder = (parentId: string | null = null) => {
    void run(async () => {
      setScope('tree'); setQuery(''); setShowTreeSearch(false);
      const folder = await sidebarApi.createFolder(l('未命名文件夹', 'Untitled Folder'), parentId);
      if (!isCurrent()) return;
      if (parentId) expandBranch(itemKey('folder', parentId));
      const row: TreeRow = { key: itemKey('folder', folder.id), id: folder.id, kind: 'folder', title: folder.name, icon: folder.icon, depth: 0, parentKey: parentId ? itemKey('folder', parentId) : null, hasChildren: false, isLocked: false };
      setFocused(row.key); setRenaming({ row, value: folder.name });
      onCreationDestinationChange?.({ folderId: folder.id, parent: null });
    });
  };
  useEffect(() => {
    if (!createFolderRequest || busy) return;
    onCreateFolderRequestConsumed?.();
    newFolder();
  }, [createFolderRequest, busy]);
  const selectRow = (row: TreeRow, toggleChildren = true) => {
    const originSection = section;
    const originSelectedId = selectedId;
    return afterRename(() => {
      const storeState = useWorkspaceStore.getState();
      if (!isTreeVisible() || storeState.section !== originSection || storeState.selectedId !== originSelectedId) return;
      setFocused(row.key);
      const rawDest = destinationFor(row);
      const destination = row.kind === 'notion' ? rawDest : branches.noteDestination(rawDest);
      onCreationDestinationChange?.('parent' in destination ? { parent: destination.parent } : { folderId: destination.folderId ?? undefined, parent: null });
      const toggled = row.hasChildren && toggleChildren;
      if (toggled) toggle(row.key);
      const changesSelection = row.id !== selectedId || row.kind !== (section === 'pages' ? 'notion' : 'notes');
      suppressReveal.current = toggled && row.kind !== 'folder' && changesSelection ? row.key : null;
      if (row.kind !== 'folder') onSelect(row.id, row.kind);
      treeRef.current?.focus({ preventScroll: true });
      useWorkspaceStore.getState().setFocusContext('tree');
    });
  };
  const deleteRow = (row: TreeRow): Promise<void> => {
    const originSection = section;
    const originSelectedId = selectedId;
    const matchesOrigin = (expectedSelectedId: string | null) => {
      const storeState = useWorkspaceStore.getState();
      return isTreeVisible() && storeState.section === originSection && storeState.selectedId === expectedSelectedId;
    };
    const retainTreeFocus = (expectedSelectedId: string | null, noteId?: string) => {
      const apply = () => afterWorkspaceInert(() => {
        if (!isTreeVisible() || useWorkspaceStore.getState().section !== originSection) return;
        const currentSelected = useWorkspaceStore.getState().selectedId;
        if (currentSelected !== originSelectedId && currentSelected !== expectedSelectedId) return;
        if (noteId) {
          const btn = panelRef.current?.querySelector<HTMLButtonElement>(`.ax-sidebar-note-row[data-note-id="${CSS.escape(noteId)}"]`);
          btn?.focus({ preventScroll: true });
        } else {
          treeRef.current?.focus({ preventScroll: true });
        }
        useWorkspaceStore.getState().setFocusContext('tree');
      });
      apply();
      requestAnimationFrame(() => { apply(); requestAnimationFrame(apply); });
    };
    const emitDeletedToast = () => {
      window.dispatchEvent(new CustomEvent('aexus:toast', {
        detail: {
          message: row.kind === 'folder'
            ? l('已删除文件夹', 'Folder deleted')
            : l('已移至最近删除', 'Moved to Recently Deleted'),
        },
      }));
    };
    if (scope !== 'tree') {
      const noteIndex = visibleNotes.findIndex(note => note.id === row.id);
      return run(async () => {
        await sidebarApi.deleteItem(row);
        if (!isCurrent()) return;
        window.dispatchEvent(new CustomEvent('aexus:note-evict-cache', { detail: { id: row.id, permanent: false } }));
        const latest = await sidebarApi.loadLibrary({ sort: defaultSort, direction: sortDirection });
        if (!isCurrent()) return;
        setData(latest);
        if (!matchesOrigin(originSelectedId)) return;
        const surviving = new Set(latest.notes.filter(note => !note.isDeleted).map(note => note.id));
        const nextNote = visibleNotes.slice(noteIndex + 1).find(note => surviving.has(note.id))
          ?? visibleNotes.slice(0, noteIndex).reverse().find(note => surviving.has(note.id));
        const nextSelectedId = nextNote?.id ?? null;
        onSelect(nextNote?.id ?? '', nextNote ? 'notes' : 'none');
        emitDeletedToast();
        retainTreeFocus(nextSelectedId, nextNote?.id);
      }, { alreadyLoaded: true });
    }
    const index = rows.findIndex(item => item.key === row.key);
    return run(async () => {
      await sidebarApi.deleteItem(row);
      if (!isCurrent()) return;
      if (row.kind === 'notes') window.dispatchEvent(new CustomEvent('aexus:note-evict-cache', { detail: { id: row.id, permanent: false } }));
      const latest = await sidebarApi.loadLibrary({ sort: defaultSort, direction: sortDirection });
      if (!isCurrent()) return;
      setData(latest);
      if (!matchesOrigin(originSelectedId)) return;
      const remaining = indexTree(latest).project(expanded, treeQuery);
      const remainingByKey = new Map(remaining.map(item => [item.key, item]));
      const next = rows.slice(index + 1).map(item => remainingByKey.get(item.key)).find(Boolean)
        ?? rows.slice(0, index).reverse().map(item => remainingByKey.get(item.key)).find(Boolean);
      setFocused(next?.key ?? null);
      let nextSelectedId: string | null = originSelectedId;
      if (next?.kind === 'folder') onCreationDestinationChange?.({ folderId: next.id, parent: null });
      else if (next) { nextSelectedId = next.id; onSelect(next.id, next.kind); }
      if (!next || !latest.entries.some(item => item.id === originSelectedId)) {
        if (!next || next.kind === 'folder') { nextSelectedId = null; onSelect('', 'none'); }
      }
      emitDeletedToast();
      retainTreeFocus(nextSelectedId);
    }, { alreadyLoaded: true });
  };
  const requestDeleteRow = (row: TreeRow) => {
    if (row.kind === 'folder' && (row.hasChildren || branches.hasChildren(row.key))) {
      setConfirmDeleteFolder(row);
      return;
    }
    void deleteRow(row);
  };
  const commitRename = (fromBlur = false) => {
    if (!renaming || renameSession.saving) return;
    if (renameSession.failed) {
      if (fromBlur) {
        setRenaming(null);
      } else {
        void renameSession.retry().then(saved => { if (saved) treeRef.current?.focus({ preventScroll: true }); });
      }
      return;
    }
    void renameSession.commit().then(saved => { if (saved) treeRef.current?.focus({ preventScroll: true }); });
  };
  const keyboard = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229 || event.target instanceof HTMLInputElement || renaming) return;
    const index = rows.findIndex(row => row.key === focused);
    const row = rows[index];
    if (primaryModifier(event) && event.key.toLowerCase() === 'f') {
      event.preventDefault(); event.stopPropagation();
      if (showTreeSearch) searchInput.current?.select();
      else setShowTreeSearch(true);
      return;
    }
    if (isDeleteShortcut(event, isMacPlatform())) {
      event.preventDefault(); event.stopPropagation();
      const targetRow = row ?? rows.find(item => item.kind === (section === 'pages' ? 'notion' : 'notes') && item.id === selectedId);
      if (targetRow && !busyRef.current) requestDeleteRow(targetRow);
      return;
    }
    if (!['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Home', 'End', 'Enter', 'F2'].includes(event.key)) return;
    event.preventDefault(); event.stopPropagation();
    if (event.key === 'ArrowUp' || event.key === 'ArrowDown') {
      const next = index < 0 ? event.key === 'ArrowDown' ? 0 : rows.length - 1 : Math.max(0, Math.min(rows.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1)));
      setFocused(rows[next]?.key ?? null);
    } else if (event.key === 'Home' || event.key === 'End') setFocused(rows[event.key === 'Home' ? 0 : rows.length - 1]?.key ?? null);
    else if (row && event.key === 'Enter') selectRow(row);
    else if (row && !row.isLocked && event.key === 'F2') setRenaming({ row, value: initialRenameValue(row) });
    else if (row && event.key === 'ArrowRight' && row.hasChildren) {
      if (expanded.has(row.key)) setFocused(rows[index + 1]?.key ?? row.key); else toggle(row.key);
    } else if (row && event.key === 'ArrowLeft') {
      if (row.hasChildren && expanded.has(row.key)) toggle(row.key); else setFocused(row.parentKey && rows.some(item => item.key === row.parentKey) ? row.parentKey : row.key);
    }
  };
  type DragTreeRow = TreeRow & { isFolder: boolean };
  const dragRows = useMemo<DragTreeRow[]>(() => rows.map(row => ({ ...row, isFolder: row.kind === 'folder' })), [rows]);
  const liveNoteTitles = useWorkspaceStore(state => state.liveNoteTitles);
  useEffect(() => {
    const keys = Object.keys(liveNoteTitles);
    if (!keys.length) return;
    const byId = new Map(data.notes.map(note => [note.id, note]));
    for (const id of keys) {
      const note = byId.get(id);
      if (!note || note.isLocked || note.isDeleted) {
        useWorkspaceStore.getState().clearLiveNoteTitle(id);
        continue;
      }
      const live = liveNoteTitles[id].trim();
      const persisted = (note.title ?? '').trim();
      if (persisted === live || (!live && (persisted === '' || persisted === 'New Note'))) {
        useWorkspaceStore.getState().clearLiveNoteTitle(id);
      }
    }
  }, [data.notes, liveNoteTitles]);
  const initialRenameValue = useCallback((row: TreeRow) => (
    row.kind === 'notes' && !row.isLocked && Object.prototype.hasOwnProperty.call(liveNoteTitles, row.id)
      ? liveNoteTitles[row.id]
      : row.title
  ), [liveNoteTitles]);
  const formatRowTitle = useCallback((row: TreeRow) => {
    const effective = initialRenameValue(row);
    const rawTitle = formatForDisplay(effective);
    if (row.kind === 'notes' && (!rawTitle || rawTitle === 'New Note')) return l('无标题笔记', 'New Note');
    return rawTitle || (row.kind === 'folder' ? l('未命名文件夹', 'Untitled Folder') : l('无标题页面', 'Untitled Page'));
  }, [initialRenameValue, l]);
  const isTreeFiltered = treeQuery.trim().length > 0;
  const canDropInTree = useCallback((source: TreeRow, target: TreeRow | null, placement: DropPlacement = 'inside') => {
    if (isTreeFiltered && placement !== 'inside') return false;
    return branches.canDrop(source, target, placement);
  }, [branches, isTreeFiltered]);
  const commitDrop = (source: TreeRow, row: TreeRow | null, placement: DropPlacement) => {
    if (!canDropInTree(source, row, placement)) return;
    void run(async () => {
      if (row && placement !== 'inside' && source.kind === 'folder' && row.kind === 'folder') {
        await sidebarApi.reorderFolder(data, source, row, placement);
      } else if (row && placement !== 'inside' && source.kind !== 'folder' && row.kind !== 'folder') {
        await sidebarApi.reorderItem(data, source, row, placement);
      } else {
        await sidebarApi.moveItem(source, row ? destinationFor(row, true) : { folderId: source.kind === 'folder' ? null : data.defaultFolderId });
        if (row) expandBranch(row.key);
      }
    });
  };
  const drag = usePointerTreeDrag<DragTreeRow>({
    treeRef,
    rows: dragRows,
    canDrop: canDropInTree,
    expanded,
    onExpand: expandBranch,
    onDrop: (source, target, placement) => commitDrop(source, target, placement),
    getLabel: formatRowTitle,
    formatHint: active => {
      if (active.rootDrop) return l('移至顶层', 'Move to Top');
      if (!active.target || active.target.key === active.source.key) return '';
      if (!active.placement) {
        if (active.source.kind === 'folder' && active.target.kind !== 'folder') return '';
        return l('无法移至此处', 'Cannot move here');
      }
      if (active.placement === 'before') return l('移到上方', 'Move Before');
      if (active.placement === 'after') return l('移到下方', 'Move After');
      return active.target.kind === 'folder' ? l('放入文件夹', 'Into Folder') : l('嵌套为子项', 'Nest Inside');
    },
    disabled: busy || Boolean(renaming) || scope !== 'tree',
  });
  cancelDragRef.current = drag.cancelDrag;

  const pageMenuChildren = (targetDest: TreeDestination, expandRowKey?: string): SidebarMenuItem[] =>
    buildPageCreationItems({
      t: l,
      onCreateStudioPage: kind => { if (expandRowKey) expandBranch(expandRowKey); createStudioPage(kind, targetDest); },
    });
  const menuItems = (): SidebarMenuItem[] => {
    if (menu?.newPageMenu) {
      return pageMenuChildren(destinationFor(selectedRow));
    }
    if (menu?.rootArea) {
      const rootDest = data.defaultFolderId ? { folderId: data.defaultFolderId } : { folderId: null };
      return [
        { label: l('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={14} />, onSelect: () => newFolder() },
        { label: l('新建笔记', 'New Note'), icon: <SquarePen size={14} />, onSelect: () => createNote(rootDest) },
        { label: l('新建页面', 'New Page'), icon: <FilePlus2 size={14} />, submenuWidth: 226, children: pageMenuChildren(rootDest) },
      ];
    }
    if (!menu?.row) {
      const focusedFolder = selectedRow?.kind === 'folder' ? selectedRow : null;
      const focusedFolderLabel = focusedFolder ? formatForDisplay(focusedFolder.title) : '';
      const folderItems: SidebarMenuItem[] = focusedFolder ? [
        { label: l('在“' + focusedFolderLabel + '”中新建子文件夹', 'New Subfolder in “' + focusedFolderLabel + '”'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => newFolder(focusedFolder.id) },
        { label: l('新建顶层文件夹', 'New Top-Level Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => newFolder() },
      ] : [{ label: l('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => newFolder() }];
      return [...folderItems,
      { type: 'separator' }, { type: 'label', label: l('笔记筛选', 'Notes Filters') },
      { label: l('全部笔记', 'All Notes'), icon: <FileText size={15} />, selected: scope === 'all', onSelect: () => setScopeAndClear('all') },
      { label: l('快速笔记', 'Quick Notes'), icon: <Zap size={15} />, selected: scope === 'quick', onSelect: () => setScopeAndClear('quick') },
      { label: l('锁定笔记', 'Locked Notes'), icon: <LockKeyhole size={15} />, selected: scope === 'locked', onSelect: () => setScopeAndClear('locked') },
      { type: 'separator' },
      { label: l('数据库', 'Databases'), icon: <Table2 size={15} />, onSelect: () => onSelect('', 'database') },
      { label: l('最近删除', 'Recently Deleted'), icon: <Trash2 size={15} />, onSelect: () => onSectionChange('trash') },
      ];
    }
    const row = menu.row;
    const parent = branches.entries.get(row.key)?.parent;
    const insertLink: SidebarMenuItem[] = parent?.kind === 'notes' ? [{
      label: l('在父笔记中插入链接', 'Insert Link in Parent Note'), icon: <Link2 size={14} />,
      onSelect: () => void run(async () => {
        await request('tree.insertSubpageLink', { parentNoteId: parent.id, childKind: row.kind, childId: row.id });
      }),
    }] : [];
    if (menu.noteList) {
      const note = data.notes.find(item => item.id === row.id);
      return [
        ...insertLink,
        { label: note?.isPinned ? l('取消置顶', 'Unpin Note') : l('置顶笔记', 'Pin Note'), icon: <Pin size={14} />, onSelect: () => { void run(() => sidebarApi.pinNote(row.id, !note?.isPinned)); } },
        { type: 'separator' },
        { label: l('删除笔记', 'Delete Note'), icon: <Trash2 size={14} />, destructive: true, onSelect: () => deleteRow(row) },
      ];
    }
    const childDest = destinationFor(row, true);
    const pagesOnly = row.kind === 'notion' || [...branches.ancestorsOf(row.key)].some(key => branches.entries.get(key)?.kind === 'notion');
    if (pagesOnly && menu.quickAdd) return pageMenuChildren(childDest, row.key);
    const additions: SidebarMenuItem[] = [
      ...(!pagesOnly ? [{ label: row.kind === 'folder' ? l('新建笔记', 'New Note') : l('新建子笔记', 'New Subnote'),
        icon: <FileText size={15} />, onSelect: () => { expandBranch(row.key); createNote(childDest); } }] : []),
      {
        label: row.kind === 'folder' ? l('新建页面', 'New Page') : l('新建子页面', 'New Subpage'),
        icon: <FilePlus2 size={15} />,
        submenuWidth: 226,
        children: pageMenuChildren(childDest, row.key),
      },
    ];
    if (menu.quickAdd) {
      return row.kind === 'folder'
        ? [...additions, { type: 'separator' }, { label: l('新建子文件夹', 'New Subfolder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => newFolder(row.id) }]
        : additions;
    }
    const items: SidebarMenuItem[] = [{ label: l('重命名', 'Rename'), icon: <Pencil size={15} />, disabled: row.isLocked, onSelect: () => afterRename(() => setRenaming({ row, value: initialRenameValue(row) })) }];
    if (row.kind === 'folder') {
      items.push({ label: l('打开文件夹主页', 'Open Folder Home'), icon: <FolderSymbol className="ax-sidebar-menu-folder" />, onSelect: () => { expandBranch(row.key); onSelect(row.id, 'folder'); } });
      const folderMoveTargets: SidebarMenuItem[] = [];
      if (row.parentKey !== null) {
        folderMoveTargets.push({ label: l('顶层', 'Top Level'), icon: <ArrowUpToLine size={15} />, onSelect: () => { void run(() => sidebarApi.moveItem(row, { folderId: null })); } });
      }
      for (const folder of data.folders.filter(folder => folder.id !== data.defaultFolderId)) {
        const target: TreeRow = { key: itemKey('folder', folder.id), id: folder.id, kind: 'folder', title: folder.name, icon: folder.icon, depth: 0, parentKey: null, hasChildren: false, isLocked: false };
        if (branches.canDrop(row, target) && row.parentKey !== target.key) {
          folderMoveTargets.push({ label: formatForDisplay(folder.name), icon: <FolderSymbol className="ax-sidebar-menu-folder" />, onSelect: () => { void run(async () => { await sidebarApi.moveItem(row, { folderId: folder.id }); expandBranch(target.key); }); } });
        }
      }
      if (folderMoveTargets.length) {
        items.push({
          label: l('移动到', 'Move to'),
          icon: <FolderInput size={15} />,
          submenuWidth: 226,
          children: folderMoveTargets,
        });
      }
      items.push({ type: 'separator' }, ...additions, { type: 'separator' }, { label: l('新建子文件夹', 'New Subfolder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => newFolder(row.id) });
    } else {
      items.push(...insertLink, { type: 'separator' }, ...additions);
      items.push({
        label: row.kind === 'notes'
          ? (row.hasChildren ? l('复制笔记及子页', 'Duplicate Note & Subpages') : l('复制笔记', 'Duplicate Note'))
          : (row.hasChildren ? l('复制页面及子页', 'Duplicate Page & Subpages') : l('复制页面', 'Duplicate Page')),
        icon: <Copy size={15} />,
        disabled: row.isLocked,
        onSelect: () => { void run(async () => { const ref = await sidebarApi.duplicateItem(row); if (isCurrent()) onSelect(ref.id, ref.kind); }); },
      });
      const moveTargets: SidebarMenuItem[] = [
        { label: l('顶层', 'Top Level'), icon: <ArrowUpToLine size={15} />, onSelect: () => { void run(() => sidebarApi.moveItem(row, { folderId: data.defaultFolderId })); } },
      ];
      for (const folder of data.folders.filter(folder => folder.id !== data.defaultFolderId)) {
        const target: TreeRow = { key: itemKey('folder', folder.id), id: folder.id, kind: 'folder', title: folder.name, icon: folder.icon, depth: 0, parentKey: null, hasChildren: false, isLocked: false };
        if (branches.canDrop(row, target)) {
          moveTargets.push({ label: formatForDisplay(folder.name), icon: <FolderSymbol className="ax-sidebar-menu-folder" />, onSelect: () => { void run(async () => { await sidebarApi.moveItem(row, { folderId: folder.id }); expandBranch(target.key); }); } });
        }
      }
      const pages: SidebarMenuItem[] = branches.ordered
        .filter(target => target.kind !== 'folder' && target.key !== row.key)
        .map(target => ({
          label: '　'.repeat(Math.min(4, target.depth)) + formatRowTitle(target), icon: <RowIcon row={target} />,
          disabled: !branches.canDrop(row, target) || row.parentKey === target.key,
          onSelect: () => commitDrop(row, target, 'inside'),
        }));
      if (pages.length) moveTargets.push({ label: l('笔记与页面', 'Notes & Pages'), children: pages });
      items.push(
        { type: 'separator' },
        {
          label: l('移动到', 'Move to'),
          icon: <FolderInput size={15} />,
          submenuWidth: 226,
          children: moveTargets,
        },
      );
    }
    items.push({ type: 'separator' }, { label: row.kind === 'folder' ? l('删除文件夹', 'Delete Folder') : l('移到最近删除', 'Move to Recently Deleted'), icon: <Trash2 size={15} />, destructive: true, onSelect: () => requestDeleteRow(row) });
    return items;
  };
  const scopeNotes = useMemo(() => data.notes.filter(note => !note.isDeleted && (noteScope !== 'quick' || note.isQuickNote) && (noteScope !== 'locked' || note.isLocked)), [data.notes, noteScope]);
  const visibleNotes = useMemo(() => {
    if (scope === 'locked') {
      const needle = query.trim().toLocaleLowerCase();
      if (!needle) return scopeNotes;
      return scopeNotes.filter(note => {
        const raw = note.title ?? '';
        const formatted = formatForDisplay(raw);
        return raw.toLocaleLowerCase().includes(needle) || formatted.toLocaleLowerCase().includes(needle);
      });
    }
    return noteSearchIds ? scopeNotes.filter(note => noteSearchIds.has(note.id)) : scopeNotes;
  }, [noteSearchIds, query, scope, scopeNotes]);
  const destination = noteScope === 'quick' ? l('快速笔记', 'Quick Notes') : noteScope === 'locked' ? l('已锁定', 'Locked') : l('全部笔记', 'All Notes');
  useEffect(() => { if (section === 'notes') onNoteDestinationChange(destination); }, [destination, onNoteDestinationChange, section]);
  useEffect(() => {
    if (isTreeActive && isCurrent() && !loading && !error) onVisibleNotesChange?.(scopeNotes.map(note => note.id));
  }, [isTreeActive, loading, error, scopeNotes, isCurrent, onVisibleNotesChange]);
  nativeDelete.current = () => {
    if (!isTreeActive || !isCurrent() || renaming || isTextEditingTarget(document.activeElement) || document.querySelector('[aria-modal="true"]')) return false;
    if (panelRef.current?.closest('[hidden], [inert]')) return false;
    const inTree = panelRef.current?.contains(document.activeElement)
      || (document.activeElement === document.body && useWorkspaceStore.getState().focusContext === 'tree');
    if (!inTree) return false;
    if (busyRef.current) return true;
    const row = scope === 'tree'
      ? (rows.find(item => item.key === focused) ?? rows.find(item => item.kind === (section === 'pages' ? 'notion' : 'notes') && item.id === selectedId))
      : data.entries.find(item => item.kind === 'notes' && item.id === selectedId);
    if (!row) return false;
    requestDeleteRow('key' in row ? row : { ...row, key: itemKey(row.kind, row.id), depth: 0, parentKey: null, hasChildren: false });
    return true;
  };
  useEffect(() => registerWorkspaceCommand('file.newPage', () => {
    if (!isTreeVisible() || document.querySelector('[aria-modal="true"]')) return false;
    const button = panelRef.current?.querySelector<HTMLButtonElement>('.ax-sidebar-create-row [aria-haspopup="menu"]');
    setScope('tree');
    setMenu({ anchor: button ? anchorAt(button) : { left: 12, top: 56, bottom: 56 }, row: null, newPageMenu: true });
    return true;
  }, { priority: 90 }), [isTreeVisible]);
  useEffect(() => registerWorkspaceCommand('file.delete', () => nativeDelete.current(), { priority: 90 }), []);
  const searchField = <label className="ax-sidebar-search"><Search size={13} aria-hidden="true" /><input ref={searchInput} autoFocus={showTreeSearch} aria-label={l('筛选笔记', 'Filter Notes')} placeholder={l('筛选笔记', 'Filter Notes')} value={query} onChange={event => setQuery(event.currentTarget.value)}
    onKeyDown={event => { if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return; if (event.key === 'Escape') { setQuery(''); if (scope === 'tree') { setShowTreeSearch(false); treeRef.current?.focus(); } } }} />{query && <button type="button" onClick={() => setQuery('')} aria-label={l('清除搜索', 'Clear Search')}><X size={12} /></button>}</label>;

  return <section ref={panelRef} data-workspace-focus="tree" className="ax-sidebar-panel ax-tree-sidebar" aria-label={l('笔记与页面', 'Notes & Pages')}>
    <header className="ax-sidebar-header" data-tree-root-drop={drag.showRootDropZone ? 'true' : undefined}><h2>{scope === 'tree' ? l('笔记 / 页面', 'Notes & Pages') : l('笔记', 'Notes')}</h2><div className="ax-sidebar-header-actions">
      {scope === 'tree' ? <><button type="button" className="ax-sidebar-icon-button" title={l('新建文件夹', 'New Folder') + (isMacPlatform() ? '  ⇧⌘N' : '  Ctrl+Shift+N')} aria-label={l('新建文件夹', 'New Folder')} disabled={busy} onClick={() => newFolder()}><FolderBadgePlusSymbol className="ax-hdr-folder-plus" /></button>
        <button type="button" className="ax-sidebar-icon-button" title={l('页面主页', 'Pages Home')} aria-label={l('页面主页', 'Pages Home')} onClick={openPagesHome}><Home className="ax-hdr-home" strokeWidth={1.6} /></button>
        <button type="button" className="ax-sidebar-icon-button" title={l('目录选项', 'Library Options')} aria-label={l('目录选项', 'Library Options')} aria-haspopup="menu" onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null }); }}><EllipsisSymbol className="ax-hdr-ellipsis" /></button></>
        : <button type="button" className="ax-sidebar-icon-button" aria-label={l('新建笔记', 'New Note')} disabled={busy} onClick={() => createNote()}><FilePlus2 size={16} strokeWidth={1.65} /></button>}
    </div></header>
    {scope === 'tree' && drag.showRootDropZone && (
      <div className={'ax-tree-root-dropzone' + (drag.rootDropTopActive ? ' is-active' : '')} data-tree-root-drop="true">
        <ArrowUpToLine size={12} aria-hidden="true" />
        <span>{l('拖放至此移出到顶层', 'Drop here to move to top level')}</span>
      </div>
    )}
    {scope === 'tree' ? <div className="ax-sidebar-create-row"><button type="button" disabled={busy} title={l('新建笔记', 'New Note') + '  ' + primaryKey() + 'N'} onClick={() => createNote()}><Plus className="ax-create-plus" strokeWidth={2.4} /><span>{l('新建笔记', 'New Note')}</span></button><button type="button" disabled={busy} aria-haspopup="menu" title={l('新建页面与渲染视图', 'New Page & Live Render')} onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null, newPageMenu: true }); }}><Plus className="ax-create-plus" strokeWidth={2.4} /><span>{l('新建页面', 'New Page')}</span><ChevronDown size={11} strokeWidth={2.2} style={{ opacity: 0.55, marginLeft: -2 }} /></button></div>
      : <div className="ax-sidebar-scope"><span>{scope === 'all' ? l('全部笔记', 'All Notes') : scope === 'quick' ? l('快速笔记', 'Quick Notes') : l('已加密', 'Locked Notes')}</span><button type="button" onClick={() => setScopeAndClear('tree')}><ArrowLeft size={11} />{l('返回目录', 'Tree')}</button></div>}
    <div className="ax-sidebar-hairline" />
    {(scope !== 'tree' || showTreeSearch) && searchField}
    {displayError && <div className="ax-sidebar-error" role="alert"><span>{displayError}</span><button type="button" disabled={renameSession.saving} onClick={() => { if (renameSession.failed) { void renameSession.retry(); } else setEpoch(value => value + 1); }}>{renameSession.failed ? l('保留名称并重试', 'Retry Name Change') : l('重试', 'Retry')}</button>{renameSession.failed && <button type="button" onClick={() => { setRenaming(null); setError(null); setEpoch(value => value + 1); }}>{l('取消重命名', 'Cancel Rename')}</button>}</div>}
    {loading && data.entries.length === 0 && <div className="ax-sidebar-loading" role="status"><LoaderCircle size={16} />{l('正在读取…', 'Loading…')}</div>}
    {scope === 'tree' ? <div ref={treeRef} className="ax-sidebar-tree" role="tree" aria-label={l('笔记与页面目录', 'Notes and Pages Tree')} tabIndex={0} aria-activedescendant={focusedRowId} onKeyDown={keyboard}
      onContextMenu={event => {
        if ((event.target as HTMLElement).closest('.ax-tree-row')) return;
        event.preventDefault(); event.stopPropagation();
        setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, rootArea: true });
      }}>
      <SidebarRows rows={dragRows} active={focused} editing={renaming?.row.key} draggingKey={drag.draggingKey}>{row => {
        const selected = renaming ? renaming.row.key === row.key : focused?.startsWith('folder:') ? focused === row.key : row.kind === (section === 'pages' ? 'notion' : 'notes') && row.id === selectedId;
        const target = drag.dropTarget?.key === row.key ? drag.dropTarget.placement : null;
        const title = formatRowTitle(row);
        return <div id={treeId + row.key} key={row.key} data-tree-row-key={row.key} role="treeitem" aria-level={row.depth + 1} aria-selected={selected} aria-expanded={row.hasChildren ? expanded.has(row.key) : undefined}
          className={'ax-tree-row' + (selected ? ' is-selected' : '') + (focused === row.key ? ' is-focused' : '') + (drag.draggingKey === row.key ? ' is-dragging' : '') + (target ? ' drop-' + target : '') + (menu?.row?.key === row.key ? ' is-menu-open' : '')}
          style={{ '--ax-tree-depth': Math.min(row.depth, 8) } as CSSProperties}
          onPointerDown={event => drag.onRowPointerDown(event, row)}
          onContextMenu={event => { event.preventDefault(); setFocused(row.key); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row }); }}>
          <span className="ax-tree-indent" />
          {row.hasChildren ? <button type="button" className="ax-tree-chevron" aria-label={(expanded.has(row.key) ? l('折叠 ', 'Collapse ') : l('展开 ', 'Expand ')) + title} onClick={() => { resetDoubleClick(); afterRename(() => { toggle(row.key); treeRef.current?.focus({ preventScroll: true }); }); }}><DisclosureChevronSymbol expanded={expanded.has(row.key)} /></button> : <span className="ax-tree-chevron-placeholder" />}
          {renaming?.row.key === row.key ? <div className="ax-tree-rename"><RowIcon row={row} /><input autoFocus aria-label={l('名称', 'Name')} disabled={renameSession.saving} value={renaming.value} onFocus={event => event.currentTarget.select()} onChange={event => setRenaming({ row, value: event.currentTarget.value })} onBlur={() => commitRename(true)}
            onKeyDown={event => { event.stopPropagation(); if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return; if (event.key === 'Enter') { event.preventDefault(); commitRename(false); } else if (event.key === 'Escape' && !renameSession.saving) { event.preventDefault(); setRenaming(null); treeRef.current?.focus(); } }} /></div>
            : <button type="button" className="ax-tree-label" onClick={event => {
              if (drag.consumeSuppressedClick()) return;
              if (checkDoubleClick(row.key, event)) {
                event.stopPropagation();
                if (row.kind === 'folder' && row.hasChildren) toggle(row.key);
                if (!row.isLocked && !busy) setRenaming({ row, value: initialRenameValue(row) });
                return;
              }
              selectRow(row, row.kind === 'folder');
            }} title={title}><RowIcon row={row} /><span>{title}</span></button>}
          {row.kind === 'notes' && mapButton(row.id)}
          {!renaming && <span className="ax-tree-actions"><button type="button" aria-label={l('更多操作：', 'More actions: ') + title} onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row }); }}><MoreHorizontal size={12} /></button><button type="button" aria-label={(row.kind === 'folder' ? l('添加到文件夹：', 'Add to folder: ') : l('添加子页面：', 'Add subpage: ')) + title} onClick={event => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row, quickAdd: true }); }}><Plus size={12} /></button></span>}
        </div>;
      }}</SidebarRows>
      {!loading && rows.length === 0 && !error && <div className="ax-sidebar-empty"><strong>{query ? l('没有匹配的页面', 'No Matching Pages') : l('从一张空白页开始', 'Start with a blank page')}</strong><span>{l('新建笔记或实时页面。', 'Create a new note or live page.')}</span></div>}
      <div className={'ax-sidebar-tree-bottom' + (drag.rootDropBottomActive ? ' is-root-drop-active' : '')} data-tree-root-drop="true" onClick={() => afterRename(() => { setFocused(null); onCreationDestinationChange?.({ folderId: data.defaultFolderId ?? undefined, parent: null }); treeRef.current?.focus(); })} onContextMenu={event => { event.preventDefault(); event.stopPropagation(); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, rootArea: true }); }} />
    </div> : <div className="ax-sidebar-note-list" onKeyDown={event => {
      if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229 || event.target instanceof HTMLInputElement) return;
      const idx = visibleNotes.findIndex(note => note.id === selectedId);
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
        const nextIdx = idx < 0 ? 0 : Math.max(0, Math.min(visibleNotes.length - 1, idx + (event.key === 'ArrowDown' ? 1 : -1)));
        const nextNote = visibleNotes[nextIdx];
        if (nextNote) {
          event.preventDefault();
          onSelect(nextNote.id, 'notes');
          const button = event.currentTarget.querySelector<HTMLButtonElement>(`[data-note-id="${CSS.escape(nextNote.id)}"]`);
          button?.focus({ preventScroll: true });
          button?.scrollIntoView({ block: 'nearest' });
        }
      } else if (isDeleteShortcut(event, isMacPlatform())) {
        event.preventDefault(); event.stopPropagation();
        const note = idx >= 0 ? visibleNotes[idx] : undefined;
        const entry = note ? data.entries.find(item => item.kind === 'notes' && item.id === note.id) : undefined;
        if (entry && !busyRef.current) {
          deleteRow({ ...entry, key: itemKey('notes', note!.id), depth: 0, parentKey: null, hasChildren: false });
        }
      }
    }}><SidebarRows rows={visibleNotes} active={selectedId} previews={!loading}>{note => <div key={note.id} className="ax-sidebar-note-item"><button type="button" data-note-id={note.id} className={'ax-sidebar-note-row' + (note.id === selectedId ? ' is-selected' : '')} onClick={event => { onSelect(note.id, 'notes'); event.currentTarget.focus({ preventScroll: true }); useWorkspaceStore.getState().setFocusContext('tree'); }}
      onContextMenu={event => { event.preventDefault(); const row = data.entries.find(entry => entry.kind === 'notes' && entry.id === note.id); if (row) setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: { ...row, key: itemKey('notes', note.id), depth: 0, parentKey: null, hasChildren: false }, noteList: true }); }}>
      <span className="ax-sidebar-note-title">{note.isPinned && <Pin size={10} />}{note.isLocked && <LockKeyhole size={11} />}{(() => { const eff = !note.isLocked && Object.prototype.hasOwnProperty.call(liveNoteTitles, note.id) ? liveNoteTitles[note.id] : note.title; const f = formatForDisplay(eff); return !f || f === 'New Note' ? l('无标题笔记', 'New Note') : f; })()}</span>{!loading && !note.isLocked && note.snippet && <span className="ax-sidebar-note-snippet">{formatForDisplay(note.snippet)}</span>}
    </button>{mapButton(note.id)}</div>}</SidebarRows>{!loading && visibleNotes.length === 0 && !error && <div className="ax-sidebar-empty"><FileText size={24} /><span>{l('没有笔记', 'No Notes')}</span></div>}</div>}
    {menu && <SidebarMenu anchor={menu.anchor} items={menuItems()} onClose={closeMenu} width={menu.newPageMenu ? 226 : menu.rootArea ? 196 : menu.quickAdd ? 216 : 244} />}
    {confirmDeleteFolder && (() => {
      const folderTitle = formatRowTitle(confirmDeleteFolder);
      const descendantCount = branches.ordered.filter(item => branches.ancestorsOf(item.key).has(confirmDeleteFolder.key)).length;
      return <SidebarConfirmDialog
        title={l('删除文件夹？', 'Delete Folder?')}
        description={descendantCount > 0
          ? l(`文件夹“${folderTitle}”包含 ${descendantCount} 个子项，删除后其中的子文件夹、笔记和页面将一并移除。确定要继续吗？`, `Folder “${folderTitle}” contains ${descendantCount} items. Deleting it will remove all nested folders, notes, and pages inside. Continue?`)
          : l(`确定要删除文件夹“${folderTitle}”及其全部内容吗？`, `Delete folder “${folderTitle}” and all of its contents?`)}
        confirmLabel={l('删除文件夹', 'Delete Folder')}
        onClose={() => { setConfirmDeleteFolder(null); treeRef.current?.focus({ preventScroll: true }); }}
        onConfirm={() => deleteRow(confirmDeleteFolder)}
      />;
    })()}
    {drag.dragGhost}
  </section>;
}
