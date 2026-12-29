import { useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import {
  Activity, ArrowUpToLine, BarChart3, Blocks, Box, ChevronDown, Clock, Cpu,
  Database, FolderInput, GitBranch, GitCommitHorizontal, Grid2X2, Layers3, ListChecks,
  MoreHorizontal, Network, Pencil, PieChart, Plus, Route, Search, ShieldCheck,
  Trash2, Users, WandSparkles, Workflow, X,
} from 'lucide-react';
import { useResource } from '../common/useResource';
import { formatForDisplay } from '../common/formulaDisplay';
import {
  anchorAt, CodeDiagramSymbol, DisclosureChevronSymbol, EllipsisSymbol, FolderBadgePlusSymbol, FolderSymbol,
  PadFlowchartSymbol, SidebarMenu, SquareAndArrowDownSymbol,
} from '../sidebar/ui';
import {
  getPadDiagramSpec, PAD_CODE_DIAGRAM_SPECS, PAD_DIAGRAM_CATEGORIES, starterPadDiagramCode,
} from './padDiagramCatalog';
import type { PadCodeDiagramType } from './padDiagramCatalog';
import type { MenuAnchor, SidebarMenuItem } from '../sidebar/ui';
import {
  buildLibraryTree, canDropLibraryRow, handleLibraryTreeKeyDown, useFastDoubleClick, usePointerTreeDrag, useRestoreDeleteFocus,
} from '../sidebar/libraryTree';
import type { LibraryTreeRow } from '../sidebar/libraryTree';
import { afterWorkspaceInert, isTextEditingTarget, isWorkspaceInert, registerWorkspaceCommand, useWorkspaceStore } from '../../store';
import { registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import { padApi } from './padApi';
import { padVersion } from './padVersion';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import { deletePad, updatePad, updatePadFields } from './padSessions';
import { templates as seedTemplates } from './PadTemplateGallery';
import type { PadBuiltInTemplateId } from './PadTemplateGallery';
import { PadTextDialog } from './PadDialogs';
import { usePadEnvironment } from './usePadEnvironment';
import { errorMessage, isPrivateNote } from './types';
import type { PadDiagram, PadNoteSummary } from './types';
import './pad.css';

interface PadFolder { id: string; name: string; parentId?: string | null; sortOrder?: number; updatedAt: number }
interface Row extends LibraryTreeRow {
  title: string;
  folder: boolean;
  padFolderId: string | null;
  parentDiagramId: string | null;
  padKind?: 'drawio' | 'code';
}
interface RenameDraft { key: string; id: string; folder: boolean; value: string; original: string; acknowledged: { updatedAt: number } }
interface DeleteTarget extends Row { acknowledged: { updatedAt: number } }
interface OpenMenu {
  anchor: MenuAnchor;
  row: Row | null;
  mode: 'header' | 'diagrams' | 'row' | 'quickAdd' | 'rootArea';
}
export interface PadLibraryProps { selectedId?: string | null; onSelect?: (id: string | null) => void }

const folderKey = (id: string) => `folder:${id}`;
const diagramKey = (id: string) => `diagram:${id}`;

export function PadLibrary({ selectedId, onSelect }: PadLibraryProps = {}) {
  const { t, isMac, language, dark } = usePadEnvironment();
  const treeId = useId();
  const revision = useWorkspaceStore((store) => store.revision);
  const storeId = useWorkspaceStore((store) => store.selectedBySection.pad);
  const activeNoteId = useWorkspaceStore((store) => store.selectedBySection.notes);
  const refresh = useWorkspaceStore((store) => store.refresh);
  const currentId = selectedId === undefined ? storeId : selectedId;
  const [diagrams, setDiagrams] = useState<PadDiagram[]>([]);
  const [folders, setFolders] = useState<PadFolder[]>([]);
  const [showSearch, setShowSearch] = useState(false);
  const [query, setQuery] = useState('');
  const [expanded, setExpanded] = useState<Set<string>>(() => new Set());
  const [focusedKey, setFocusedKey] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [renaming, setRenaming] = useState<RenameDraft | null>(null);
  const [deleting, setDeleting] = useState<DeleteTarget | null>(null);
  const [menu, setMenu] = useState<OpenMenu | null>(null);
  const renameDraft = useRef<RenameDraft | null>(null);
  const pendingRename = useRef<Promise<void> | null>(null);
  const focusedKeyRef = useRef<string | null>(null);
  const catalog = useRef<{ diagrams: PadDiagram[]; folders: PadFolder[] }>({ diagrams: [], folders: [] });
  const alive = useRef(true);
  const loadGeneration = useRef(0);
  const tree = useRef<HTMLDivElement>(null);
  const searchInput = useRef<HTMLInputElement>(null);
  const pendingDeleteFocusId = useRef<string | null | undefined>(undefined);
  const menuOpenForNote = menu?.mode === 'header' || menu?.mode === 'diagrams' || menu?.mode === 'quickAdd' || menu?.mode === 'row';
  const { data: activeNote } = useResource<PadNoteSummary>('note.get', { id: activeNoteId }, 0, Boolean(activeNoteId && menuOpenForNote));

  const setFocusKey = (key: string | null) => { focusedKeyRef.current = key; setFocusedKey(key); };
  const closeMenu = useCallback(() => setMenu(null), []);

  useRestoreDeleteFocus({
    section: 'pad',
    deleting,
    pendingTargetIdRef: pendingDeleteFocusId,
    treeRef: tree,
    isAlive: () => alive.current,
    itemSelector: id => `[role="treeitem"][data-pad-id="${CSS.escape(id)}"]`,
    deps: [diagrams, folders],
  });

  const chooseRef = useRef<(id: string | null) => void>(() => undefined);
  chooseRef.current = (id) => { if (onSelect) onSelect(id); else useWorkspaceStore.getState().navigateTo('pad', id); };

  const reload = useCallback(async (): Promise<boolean> => {
    const generation = ++loadGeneration.current;
    const store = padStoreVersion();
    const [nextDiagrams, nextFolders] = await Promise.all([padApi.list(), request<PadFolder[]>('canvas.folder.list')]);
    assertPadStore(store);
    if (!alive.current || generation !== loadGeneration.current) return false;
    catalog.current = { diagrams: nextDiagrams, folders: nextFolders };
    setDiagrams(nextDiagrams); setFolders(nextFolders);
    if (!renameDraft.current) setError('');
    return true;
  }, []);

  useEffect(() => {
    alive.current = true;
    const replaced = () => {
      loadGeneration.current += 1;
      renameDraft.current = null; pendingRename.current = null; focusedKeyRef.current = null;
      catalog.current = { diagrams: [], folders: [] };
      setShowSearch(false); setQuery('');
      setRenaming(null); setDeleting(null); setFocusedKey(null); setExpanded(new Set());
      setDiagrams([]); setFolders([]); setMenu(null); clearDragRef.current(); setError('');
      chooseRef.current(null);
      const store = padStoreVersion();
      void reload().catch((reason: unknown) => { if (alive.current && store === padStoreVersion()) setError(errorMessage(reason)); });
    };
    window.addEventListener('aexus:store-replaced', replaced);
    return () => {
      window.removeEventListener('aexus:store-replaced', replaced);
      alive.current = false; loadGeneration.current += 1;
      renameDraft.current = null; pendingRename.current = null;
    };
  }, [reload]);

  const isPadActive = useWorkspaceStore((store) => store.section === 'pad');
  const dirtyRef = useRef(true);
  const lastRevisionRef = useRef<number | null>(null);
  const skipRevisionRef = useRef<number | null>(null);
  const refreshAndSkip = useCallback(() => {
    refresh();
    skipRevisionRef.current = useWorkspaceStore.getState().revision;
  }, [refresh]);
  useEffect(() => { if (!isPadActive) setMenu(null); }, [isPadActive]);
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
    if (!isPadActive || !dirtyRef.current) return;
    let active = true;
    const store = padStoreVersion();
    void reload().then((published) => {
      if (published && active && alive.current && store === padStoreVersion()) dirtyRef.current = false;
    }).catch((reason: unknown) => {
      if (active && alive.current && store === padStoreVersion()) setError(errorMessage(reason));
    });
    return () => { active = false; };
  }, [reload, revision, isPadActive]);

  // Auto-expand ancestor folders and parent diagrams only when selection changes
  const lastRevealedIdRef = useRef<string | null>(null);
  useEffect(() => {
    if (!currentId) { lastRevealedIdRef.current = null; return; }
    if (lastRevealedIdRef.current === currentId) return;
    const diagramById = new Map(diagrams.map((d) => [d.id, d]));
    const folderById = new Map(folders.map((f) => [f.id, f]));
    const diagram = diagramById.get(currentId);
    if (!diagram) return;
    lastRevealedIdRef.current = currentId;
    const ancestors: string[] = [];
    const seen = new Set<string>();
    let parentDiag = diagram.parentDiagramId ?? null;
    while (parentDiag && !seen.has(diagramKey(parentDiag))) {
      const k = diagramKey(parentDiag);
      seen.add(k); ancestors.push(k);
      parentDiag = diagramById.get(parentDiag)?.parentDiagramId ?? null;
    }
    let parentFolder = diagram.padFolderId ?? null;
    while (parentFolder && !seen.has(folderKey(parentFolder))) {
      const k = folderKey(parentFolder);
      seen.add(k); ancestors.push(k);
      parentFolder = folderById.get(parentFolder)?.parentId ?? null;
    }
    if (ancestors.length) {
      setExpanded((current) => {
        for (const k of ancestors) {
          if (!current.has(k)) return new Set([...current, ...ancestors]);
        }
        return current;
      });
    }
  }, [currentId, diagrams, folders]);

  const { rows, allRowsByKey, ancestorsOf } = useMemo(() => {
    const needle = showSearch ? query.trim().toLocaleLowerCase() : '';
    return buildLibraryTree<PadFolder, PadDiagram & { folderId?: string | null; parentItemId?: string | null }, Row>({
      folders,
      items: diagrams.map(d => ({ ...d, folderId: d.padFolderId ?? null, parentItemId: d.parentDiagramId ?? null })),
      expanded,
      folderKey,
      itemKey: diagramKey,
      makeFolderRow: (folder, depth, parentKey, hasChildren) => ({
        key: folderKey(folder.id), isFolder: true, id: folder.id, title: folder.name, depth, folder: true,
        parentKey, padFolderId: folder.parentId ?? null, parentDiagramId: null, hasChildren,
      }),
      makeItemRow: (diag, depth, parentKey, hasChildren) => ({
        key: diagramKey(diag.id), isFolder: false, id: diag.id, title: diag.title, depth, folder: false,
        parentKey, padFolderId: diag.padFolderId ?? null, parentDiagramId: diag.parentDiagramId ?? null,
        padKind: diag.padKind ?? 'drawio', hasChildren,
      }),
      filterActive: Boolean(needle),
      matchesRow: row => row.title.toLocaleLowerCase().includes(needle) || formatForDisplay(row.title).toLocaleLowerCase().includes(needle),
    });
  }, [diagrams, folders, expanded, query, showSearch]);

  // Use the full tree, including collapsed and filtered descendants.
  const containsPad = useMemo(() => {
    const keys = new Set<string>();
    for (const row of allRowsByKey.values()) {
      if (row.isFolder || row.padKind !== 'drawio') continue;
      keys.add(row.key);
      for (const key of ancestorsOf(row.key)) keys.add(key);
    }
    return keys;
  }, [allRowsByKey, ancestorsOf]);
  const restricted = (row: Row | undefined | null) => Boolean(row && (
    row.padKind === 'code' || [...ancestorsOf(row.key)].some(key => allRowsByKey.get(key)?.padKind === 'code')
  ));
  const canDrop = (source: Row, target: Row | null, placement: 'inside' | 'before' | 'after' = 'inside') =>
    canDropLibraryRow(source, target, ancestorsOf) && (!containsPad.has(source.key) ||
      !restricted(placement === 'inside' ? target : allRowsByKey.get(target?.parentKey ?? '')));

  const { checkDoubleClick, resetDoubleClick } = useFastDoubleClick(190);
  const clearDragRef = useRef<() => void>(() => undefined);

  const act = (action: () => Promise<void>) => {
    const store = padStoreVersion();
    void action().catch((reason: unknown) => { if (alive.current && store === padStoreVersion()) setError(errorMessage(reason)); });
  };
  const expandBranch = (key: string) => {
    const parents = ancestorsOf(key);
    setExpanded((current) => new Set([...current, ...parents, key]));
  };
  const toggle = (key: string) => setExpanded((current) => {
    const next = new Set(current);
    if (next.has(key)) next.delete(key); else next.add(key);
    return next;
  });
  const focusRename = useCallback((field: HTMLInputElement | null) => {
    if (field) afterWorkspaceInert(() => { if (field.isConnected) field.focus(); });
  }, []);
  const installRename = (value: RenameDraft | null) => { renameDraft.current = value; setRenaming(value ? { ...value } : null); };
  const acknowledge = (row: Pick<Row, 'id' | 'folder'>) => ({
    updatedAt: padVersion(row.folder ? catalog.current.folders.find((entry) => entry.id === row.id) : catalog.current.diagrams.find((entry) => entry.id === row.id)),
  });

  const saveRename = (): Promise<void> => {
    if (pendingRename.current) return pendingRename.current;
    const value = renameDraft.current;
    if (!value) return Promise.resolve();
    const store = padStoreVersion();
    const operation = (async () => {
      while (alive.current && renameDraft.current === value) {
        assertPadStore(store);
        const name = value.value.trim();
        if (!name || name === value.original) return;
        const saved = value.folder
          ? await request<PadFolder>('canvas.folder.update', { id: value.id, name, expectedUpdatedAt: value.acknowledged.updatedAt })
          : await updatePadFields(value.id, { title: name }, value.acknowledged);
        assertPadStore(store);
        if (!alive.current || renameDraft.current !== value) return;
        value.acknowledged = { updatedAt: padVersion(saved) }; value.original = name;
        await reload();
        assertPadStore(store);
        if (!alive.current) return;
        refreshAndSkip();
      }
    })();
    const pending: Promise<void> = operation.finally(() => { if (pendingRename.current === pending) pendingRename.current = null; });
    pendingRename.current = pending;
    return pending;
  };
  const saveRef = useRef(saveRename); saveRef.current = saveRename;
  useEffect(() => registerWorkspaceFlush(() => {
    if (renameDraft.current || pendingRename.current) return saveRef.current();
  }, { priority: 100 }), []);
  const commitRename = async () => {
    const draft = renameDraft.current;
    await saveRename();
    if (draft && renameDraft.current === draft) installRename(null);
  };

  const beginRename = (row: Row) => {
    if (renameDraft.current?.key === row.key) return;
    const store = padStoreVersion();
    act(async () => {
      const value: RenameDraft = { key: row.key, id: row.id, folder: row.folder, value: row.title, original: row.title, acknowledged: acknowledge(row) };
      await withWorkspaceWriteBarrier(() => { assertPadStore(store); if (alive.current) installRename(value); });
    });
  };
  const inFlightDeleteIds = useRef(new Set<string>());
  const confirmDelete = (row: Row) => {
    try { setDeleting({ ...row, acknowledged: acknowledge(row) }); }
    catch (reason) { setError(errorMessage(reason)); }
  };
  const requestDelete = (row: Row) => {
    if (inFlightDeleteIds.current.has(row.id)) return;
    let acknowledged: { updatedAt: number };
    try { acknowledged = acknowledge(row); }
    catch (reason) { setError(errorMessage(reason)); return; }
    inFlightDeleteIds.current.add(row.id);
    const target: DeleteTarget = { ...row, acknowledged };
    const beforeIndex = rows.findIndex((r) => r.key === target.key);
    const isRemoved = (r: Row) => r.key === target.key || (target.folder && r.folder && ancestorsOf(r.key).has(target.key));
    const nextSibling = rows.slice(beforeIndex + 1).find((r) => !isRemoved(r))
      ?? rows.slice(0, Math.max(0, beforeIndex)).reverse().find((r) => !isRemoved(r)) ?? null;
    const store = padStoreVersion();
    void act(async () => {
      try {
        if (target.folder) {
          await withWorkspaceWriteBarrier(async () => {
            assertPadStore(store);
            await request('canvas.folder.delete', { id: target.id, expectedUpdatedAt: target.acknowledged.updatedAt });
            assertPadStore(store); if (!alive.current) return;
            if (nextSibling?.folder) setFocusKey(nextSibling.key);
            else { setFocusKey(nextSibling?.key ?? null); if (nextSibling) chooseRef.current(nextSibling.id); }
          });
        } else {
          await deletePad(target.id, target.acknowledged);
          assertPadStore(store); if (!alive.current) return;
          if (currentId === target.id) {
            const visible = rows.filter((r) => !r.folder);
            const idx = visible.findIndex((r) => r.id === target.id);
            chooseRef.current(visible[idx + 1]?.id ?? visible[idx - 1]?.id ?? null);
          }
          setFocusKey(nextSibling?.key ?? null);
        }
        pendingDeleteFocusId.current = nextSibling?.id ?? null;
        assertPadStore(store);
        await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
        window.dispatchEvent(new CustomEvent('aexus:toast', {
          detail: { message: target.folder ? t('已删除文件夹', 'Folder deleted') : t('已删除画板', 'Pad deleted') },
        }));
      } finally {
        inFlightDeleteIds.current.delete(row.id);
      }
    });
  };

  const creationDestination = (row?: Row | null, inside = false): { padFolderId: string | null; parentDiagramId: string | null } => {
    const target = row ?? (focusedKey ? allRowsByKey.get(focusedKey) : undefined) ?? (currentId ? allRowsByKey.get(diagramKey(currentId)) : undefined);
    if (!target) return { padFolderId: null, parentDiagramId: null };
    if (target.folder) return { padFolderId: target.id, parentDiagramId: null };
    if (inside) return { padFolderId: target.padFolderId, parentDiagramId: target.id };
    return { padFolderId: target.padFolderId, parentDiagramId: target.parentDiagramId };
  };

  const createFolder = (parentId: string | null = null) => act(async () => {
    const store = padStoreVersion();
    await withWorkspaceWriteBarrier(async () => {
      assertPadStore(store); if (!alive.current) return;
      setShowSearch(false); setQuery('');
      const value = await request<PadFolder>('canvas.folder.create', { name: t('未命名文件夹', 'Untitled Folder'), parentId });
      assertPadStore(store); if (!alive.current) return;
      const key = folderKey(value.id);
      setFocusKey(key);
      expandBranch(key);
      if (parentId) expandBranch(folderKey(parentId));
      installRename({ key, id: value.id, folder: true, value: value.name, original: value.name, acknowledged: { updatedAt: padVersion(value) } });
      await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
    });
  });

  const createDiagram = (
    dest: { padFolderId: string | null; parentDiagramId: string | null },
    template?: PadBuiltInTemplateId,
  ) => act(async () => {
    if (dest.parentDiagramId && restricted(allRowsByKey.get(diagramKey(dest.parentDiagramId)))) {
      dest = { ...dest, parentDiagramId: null };
    }
    const store = padStoreVersion();
    await withWorkspaceWriteBarrier(async () => {
      assertPadStore(store); if (!alive.current) return;
      setShowSearch(false); setQuery('');
      const value = template
        ? await request<PadDiagram>('canvas.template.create', {
          name: template, createLinkedNotes: false,
          padFolderId: dest.padFolderId,
          ...(dest.parentDiagramId ? { parentDiagramId: dest.parentDiagramId } : {}),
          language: language === 'zh' ? 'zhHans' : 'en', isDark: dark,
        })
        : await padApi.create(t('未命名画板', 'Untitled Pad'), dest.padFolderId, null, dest.parentDiagramId);
      assertPadStore(store); if (!alive.current) return;
      if (dest.parentDiagramId) expandBranch(diagramKey(dest.parentDiagramId));
      else if (dest.padFolderId) expandBranch(folderKey(dest.padFolderId));
      chooseRef.current(value.id);
      setFocusKey(diagramKey(value.id));
      if (!template) {
        installRename({ key: diagramKey(value.id), id: value.id, folder: false, value: value.title, original: value.title, acknowledged: { updatedAt: padVersion(value) } });
      }
      await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
    });
  });

  const createCodeDiagram = (
    dest: { padFolderId: string | null; parentDiagramId: string | null },
    diagramType: PadCodeDiagramType,
    options?: { blank?: boolean; customTitle?: string },
  ) => act(async () => {
    const store = padStoreVersion();
    const isChinese = language === 'zh';
    const spec = getPadDiagramSpec(diagramType);
    const title = options?.customTitle ?? (isChinese ? spec.defaultTitleZh : spec.defaultTitleEn);
    const code = options?.blank ? '' : starterPadDiagramCode(diagramType, isChinese);
    await withWorkspaceWriteBarrier(async () => {
      assertPadStore(store); if (!alive.current) return;
      setShowSearch(false); setQuery('');
      const value = await padApi.createCodeDiagram(title, diagramType, code, dest.padFolderId, dest.parentDiagramId);
      assertPadStore(store); if (!alive.current) return;
      if (options?.blank) {
        (window as unknown as Record<string, unknown>).__aexusFocusCodeDiagramId = value.id;
      }
      if (dest.parentDiagramId) expandBranch(diagramKey(dest.parentDiagramId));
      else if (dest.padFolderId) expandBranch(folderKey(dest.padFolderId));
      chooseRef.current(value.id);
      setFocusKey(diagramKey(value.id));
      await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
    });
  });

  const moveRow = (source: Row, target: Row | null, placement: 'before' | 'after' | 'inside' = 'inside') => act(async () => {
    if (!canDrop(source, target, placement)) return;
    const store = padStoreVersion();
    if (source.folder) {
      if (target && target.folder && placement !== 'inside') {
        const nextParentId = target.padFolderId ?? null;
        const siblings = catalog.current.folders
          .filter((f) => (f.parentId ?? null) === nextParentId && f.id !== source.id)
          .sort((a, b) => (a.sortOrder ?? 0) - (b.sortOrder ?? 0) || a.name.localeCompare(b.name));
        const targetIdx = siblings.findIndex((f) => f.id === target.id);
        const srcFolder = catalog.current.folders.find((f) => f.id === source.id);
        if (!srcFolder) return;
        const insertAt = targetIdx < 0 ? siblings.length : (placement === 'before' ? targetIdx : targetIdx + 1);
        siblings.splice(insertAt, 0, { ...srcFolder, parentId: nextParentId });
        await withWorkspaceWriteBarrier(async () => {
          assertPadStore(store);
          for (let i = 0; i < siblings.length; i += 1) {
            const folder = siblings[i];
            const parentChanged = folder.id === source.id && (srcFolder.parentId ?? null) !== nextParentId;
            if (parentChanged || (folder.sortOrder ?? 0) !== i) {
              await request('canvas.folder.update', {
                id: folder.id,
                parentId: nextParentId,
                sortOrder: i,
                expectedUpdatedAt: padVersion(folder),
              });
            }
          }
        });
      } else {
        const nextParentId = target && target.folder ? target.id : null;
        if (source.padFolderId === nextParentId) return;
        const expectedUpdatedAt = acknowledge(source).updatedAt;
        await withWorkspaceWriteBarrier(async () => {
          assertPadStore(store);
          await request('canvas.folder.update', { id: source.id, parentId: nextParentId, expectedUpdatedAt });
        });
        if (nextParentId) expandBranch(folderKey(nextParentId));
      }
    } else if (target && placement !== 'inside' && !target.folder) {
      // Sibling reorder + adopt target's parent if moving across parents
      const sameParent = source.parentDiagramId === target.parentDiagramId && source.padFolderId === target.padFolderId;
      if (!sameParent) {
        await updatePad(
          source.id,
          target.parentDiagramId
            ? { parentDiagramId: target.parentDiagramId, padFolderId: target.padFolderId }
            : { parentDiagramId: null, padFolderId: target.padFolderId },
          acknowledge(source),
        );
      }
      const sortedPads = [...catalog.current.diagrams].sort((a, b) => ((a.sortOrder ?? 0) - (b.sortOrder ?? 0)) || ((b.updatedAt ?? 0) - (a.updatedAt ?? 0)));
      const ids = sortedPads.map((d) => d.id).filter((id) => id !== source.id);
      const targetIndex = ids.indexOf(target.id);
      if (targetIndex >= 0) {
        ids.splice(placement === 'before' ? targetIndex : targetIndex + 1, 0, source.id);
        await withWorkspaceWriteBarrier(async () => { assertPadStore(store); await padApi.reorder(ids); });
      }
    } else {
      const patch = !target
        ? { padFolderId: null, parentDiagramId: null }
        : target.folder
          ? { padFolderId: target.id, parentDiagramId: null }
          : { padFolderId: target.padFolderId, parentDiagramId: target.id };
      await updatePad(source.id, patch, acknowledge(source));
      if (target) expandBranch(target.key);
    }
    assertPadStore(store); if (!alive.current) return;
    await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
  });

  const drag = usePointerTreeDrag<Row>({
    treeRef: tree,
    rows,
    canDrop: (source, target, placement) => canDrop(source, target, placement),
    expanded,
    onExpand: expandBranch,
    onDrop: (source, target, placement) => moveRow(source, target, placement),
    getLabel: row => formatForDisplay(row.title.trim()) || (row.folder ? t('未命名文件夹', 'Untitled Folder') : t('未命名画板', 'Untitled Pad')),
    formatHint: active => {
      if (active.rootDrop) return t('移至顶层', 'Move to Top');
      if (!active.target) return '';
      if (!active.placement) return active.target.key === active.source.key ? '' : t('不允许此嵌套', 'Cannot nest here');
      if (active.placement === 'before') return t('移到上方', 'Move Before');
      if (active.placement === 'after') return t('移到下方', 'Move After');
      return active.target.folder ? t('放入文件夹', 'Into Folder') : t('嵌套为子画板', 'Nest Inside');
    },
    disabled: Boolean(renaming),
  });
  clearDragRef.current = drag.cancelDrag;

  const createRef = useRef(() => createDiagram(creationDestination()));
  createRef.current = () => createDiagram(creationDestination());
  useEffect(() => registerWorkspaceCommand('file.new', () => { createRef.current(); return true; }, {
    priority: 100, when: () => useWorkspaceStore.getState().section === 'pad' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing,
  }), []);
  useEffect(() => registerWorkspaceCommand('file.delete', () => {
    const focused = document.activeElement?.closest<HTMLElement>('[role="treeitem"]');
    const inTree = Boolean(focused && tree.current?.contains(focused));
    const key = (inTree ? focused?.dataset.padKey : null) ?? focusedKeyRef.current ?? (currentId ? diagramKey(currentId) : null);
    const row = rows.find((item) => item.key === key);
    if (!row) return false;
    requestDelete(row); return true;
  }, { priority: 90, when: () => useWorkspaceStore.getState().section === 'pad' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing && !isTextEditingTarget(document.activeElement) }), [rows, currentId]);

  const convertCurrentNoteItem = (): SidebarMenuItem | null => {
    if (!activeNote || isPrivateNote(activeNote)) return null;
    const noteTitle = formatForDisplay(activeNote.title.trim()) || t('当前笔记', 'Current Note');
    return {
      label: t(`将「${noteTitle}」转为画板`, `Convert “${noteTitle}” to Pad`),
      icon: <WandSparkles size={14} />,
      onSelect: () => {
        act(() => withWorkspaceWriteBarrier(async () => {
          const diagram = await request<PadDiagram>('note.compileToCanvas', { id: activeNote.id, expectedUpdatedAt: padVersion(activeNote) });
          if (!alive.current) return;
          setShowSearch(false); setQuery(''); setFocusKey(diagramKey(diagram.id)); chooseRef.current(diagram.id); refresh();
        }));
      },
    };
  };

  const diagramTypeIcon = (type: PadCodeDiagramType) => {
    switch (type) {
      case 'sequence': return <ListChecks size={14} />;
      case 'architecture': return <Layers3 size={14} />;
      case 'flowchart': return <Workflow size={14} />;
      case 'usecase': return <Users size={14} />;
      case 'class': return <Box size={14} />;
      case 'er': return <Database size={14} />;
      case 'state': return <Activity size={14} />;
      case 'c4': return <Blocks size={14} />;
      case 'requirement': return <ShieldCheck size={14} />;
      case 'git': return <GitBranch size={14} />;
      case 'gantt': return <BarChart3 size={14} />;
      case 'timeline': return <Clock size={14} />;
      case 'packet': return <Cpu size={14} />;
      case 'block': return <Grid2X2 size={14} />;
      case 'journey': return <Route size={14} />;
      case 'quadrant': return <Grid2X2 size={14} />;
      case 'xychart': return <BarChart3 size={14} />;
      case 'sankey': return <GitCommitHorizontal size={14} />;
      case 'pie': return <PieChart size={14} />;
      default: return <Network size={14} />;
    }
  };

  const buildTemplateSubmenu = (dest: { padFolderId: string | null; parentDiagramId: string | null }, expandRowKey?: string): SidebarMenuItem[] => [
    { type: 'label', label: t('从精选模板新建', 'New from Template') },
    ...seedTemplates.filter(({ id }) => id !== 'blankCanvas').map(({ id, title, Icon }) => ({
      label: t(title[0], title[1]),
      icon: <Icon size={14} />,
      onSelect: () => {
        if (expandRowKey) expandBranch(expandRowKey);
        createDiagram(dest, id);
      },
    })),
  ];

  const buildDiagramSubmenu = (
    dest: { padFolderId: string | null; parentDiagramId: string | null },
    expandRowKey?: string,
  ): SidebarMenuItem[] => {
    // Lead with an unmistakable direct Mermaid entry so users never have to hunt
    // for where to paste raw Mermaid code, followed by the 3 categorized templates.
    const items: SidebarMenuItem[] = [
      {
        label: t('粘贴 / 编写 Mermaid 代码', 'Paste / Write Mermaid Code'),
        icon: <CodeDiagramSymbol size={14} strokeWidth={1.55} />,
        onSelect: () => {
          if (expandRowKey) expandBranch(expandRowKey);
          createCodeDiagram(dest, 'flowchart', {
            blank: true,
            customTitle: t('Mermaid 图表', 'Mermaid Diagram'),
          });
        },
      },
      { type: 'separator' },
      ...PAD_DIAGRAM_CATEGORIES.map((cat) => {
        const specs = PAD_CODE_DIAGRAM_SPECS.filter(s => s.category === cat.id);
        const firstIcon = specs[0] ? diagramTypeIcon(specs[0].type) : <CodeDiagramSymbol size={14} strokeWidth={1.5} />;
        return {
          label: t(cat.labelZh, cat.labelEn),
          icon: firstIcon,
          submenuWidth: 224,
          children: specs.map((spec) => ({
            label: t(spec.labelZh, spec.labelEn),
            icon: diagramTypeIcon(spec.type),
            onSelect: () => {
              if (expandRowKey) expandBranch(expandRowKey);
              createCodeDiagram(dest, spec.type);
            },
          })),
        };
      }),
    ];
    return items;
  };

  const menuItems = (): SidebarMenuItem[] => {
    if (!menu) return [];
    const dest = creationDestination(menu.row, menu.row !== null && !menu.row.folder && (menu.mode === 'quickAdd' || menu.mode === 'diagrams'));
    if (menu.mode === 'diagrams') {
      return buildDiagramSubmenu(dest, menu.row?.key);
    }
    if (menu.mode === 'rootArea') {
      const rootDest = { padFolderId: null, parentDiagramId: null };
      return [
        { label: t('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={14} />, onSelect: () => createFolder(null) },
        { label: t('新建画板', 'New Pad'), icon: <PadFlowchartSymbol size={14} strokeWidth={1.5} />, onSelect: () => createDiagram(rootDest) },
        { label: t('代码绘图', 'Code Diagram'), icon: <CodeDiagramSymbol size={14} strokeWidth={1.5} />, submenuWidth: 232, children: buildDiagramSubmenu(rootDest) },
      ];
    }
    if (menu.mode === 'header') {
      const focusedRow = focusedKey ? allRowsByKey.get(focusedKey) : null;
      const focusedFolderRow = focusedRow?.folder ? focusedRow : null;
      const focusedFolderLabel = focusedFolderRow ? formatForDisplay(focusedFolderRow.title) : '';
      const items: SidebarMenuItem[] = focusedFolderRow ? [
        { label: t(`在“${focusedFolderLabel}”中新建子文件夹`, `New Subfolder in “${focusedFolderLabel}”`), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(focusedFolderRow.id) },
        { label: t('新建顶层文件夹', 'New Top-Level Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(null) },
      ] : [
        { label: t('新建文件夹', 'New Folder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(null) },
      ];
      items.push(
        { type: 'separator' },
        { label: t('搜索画板…', 'Filter Pads…'), icon: <Search size={14} />, onSelect: () => { setShowSearch(true); requestAnimationFrame(() => searchInput.current?.focus()); } },
        { label: t('导入画板 (.drawio / .xml)…', 'Import Pad (.drawio / .xml)…'), icon: <SquareAndArrowDownSymbol size={14} />, onSelect: () => window.dispatchEvent(new Event('aexus:pad-import')) },
      );
      const convert = convertCurrentNoteItem();
      if (convert) items.push({ type: 'separator' }, convert);
      return items;
    }
    const row = menu.row!;
    const childDest = row.folder
      ? { padFolderId: row.id, parentDiagramId: null }
      : { padFolderId: row.padFolderId, parentDiagramId: row.id };
    const additions: SidebarMenuItem[] = restricted(row) ? buildDiagramSubmenu(childDest, row.key) : [
      { label: row.folder ? t('新建画板', 'New Pad') : t('新建子画板', 'New Sub-Pad'), icon: <PadFlowchartSymbol size={14} strokeWidth={1.5} />, onSelect: () => { expandBranch(row.key); createDiagram(childDest); } },
      { label: row.folder ? t('新建代码绘图', 'New Code Diagram') : t('新建子代码绘图', 'New Sub-Diagram'), icon: <CodeDiagramSymbol size={14} strokeWidth={1.5} />, submenuWidth: 232, children: buildDiagramSubmenu(childDest, row.key) },
      { label: t('从模板新建', 'New from Template'), icon: <WandSparkles size={14} />, submenuWidth: 224, children: buildTemplateSubmenu(childDest, row.key) },
    ];
    if (menu.mode === 'quickAdd') {
      return row.folder
        ? [...additions, { type: 'separator' }, { label: t('新建子文件夹', 'New Subfolder'), icon: <FolderBadgePlusSymbol size={15} />, onSelect: () => createFolder(row.id) }]
        : additions;
    }
    const items: SidebarMenuItem[] = [
      { label: t('重命名', 'Rename'), icon: <Pencil size={15} />, onSelect: () => beginRename(row) },
    ];
    if (row.folder) {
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
        { type: 'separator' },
        {
          label: t('移动到', 'Move to'),
          icon: <FolderInput size={15} />,
          submenuWidth: 226,
          children: moveTargets,
        },
      );
      const nestCandidates: SidebarMenuItem[] = [...allRowsByKey.values()]
        .filter((c) => !c.folder && canDrop(row, c))
        .map((target) => ({
          label: formatForDisplay(target.title.trim()) || t('未命名画板', 'Untitled Pad'),
          icon: target.padKind === 'code' ? <CodeDiagramSymbol size={14} strokeWidth={1.5} /> : <PadFlowchartSymbol size={14} strokeWidth={1.5} />,
          onSelect: () => moveRow(row, target, 'inside'),
        }));
      if (nestCandidates.length) {
        items.push({
          label: t('放入画板或图表', 'Nest inside Pad or Diagram'),
          icon: <PadFlowchartSymbol size={14} strokeWidth={1.5} />,
          submenuWidth: 230,
          children: nestCandidates,
        });
      }
    }
    items.push(
      { type: 'separator' },
      { label: row.folder ? t('删除文件夹', 'Delete Folder') : t('删除画板', 'Delete Pad'), icon: <Trash2 size={15} />, destructive: true, onSelect: () => confirmDelete(row) },
    );
    return items;
  };

  return <section className="ax-sidebar-panel ax-tree-sidebar" data-sidebar-section="pad" data-workspace-focus="tree" aria-label={t('画板', 'Pads')}>
    <header className="ax-sidebar-header" data-tree-root-drop={drag.showRootDropZone ? 'true' : undefined}>
      <h2>{t('画板', 'Pads')}</h2>
      <div className="ax-sidebar-header-actions">
        <button type="button" className="ax-sidebar-icon-button" title={t('新建文件夹', 'New Folder')} aria-label={t('新建文件夹', 'New Folder')}
          onClick={() => createFolder(focusedKey?.startsWith('folder:') ? focusedKey.slice(7) : null)}><FolderBadgePlusSymbol className="ax-hdr-folder-plus" /></button>
        <button type="button" className="ax-sidebar-icon-button" title={t('导入画板 (.drawio / .xml)…', 'Import Pad (.drawio / .xml)…')} aria-label={t('导入画板', 'Import Pad')}
          onClick={() => window.dispatchEvent(new Event('aexus:pad-import'))}><SquareAndArrowDownSymbol className="ax-hdr-home" /></button>
        <button type="button" className="ax-sidebar-icon-button" title={t('画板选项', 'Pad Options')} aria-label={t('画板选项', 'Pad Options')} aria-haspopup="menu"
          onClick={(event) => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null, mode: 'header' }); }}><EllipsisSymbol className="ax-hdr-ellipsis" /></button>
      </div>
    </header>
    <div className="ax-sidebar-create-row">
      <button type="button" title={t('新建空白画板', 'New Blank Pad')} onClick={() => createDiagram(creationDestination())}>
        <Plus className="ax-create-plus" strokeWidth={2.4} /><span>{t('新建画板', 'New Pad')}</span>
      </button>
      <button type="button" title={t('代码绘制时序图、架构图、流程图、用例图等', 'Code Diagrams (Sequence, Architecture, Flowchart, Use Case...)')} aria-haspopup="menu"
        onClick={(event) => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el), row: null, mode: 'diagrams' }); }}>
        <Plus className="ax-create-plus" strokeWidth={2.4} /><span>{t('新建图表', 'New Diagram')}</span><ChevronDown size={11} strokeWidth={2.2} style={{ opacity: 0.55, marginLeft: -2 }} />
      </button>
    </div>
    <div className="ax-sidebar-hairline" />
    {showSearch && <label className="ax-sidebar-search"><Search size={13} aria-hidden="true" />
      <input ref={searchInput} autoFocus value={query} placeholder={t('筛选画板', 'Filter Pads')} aria-label={t('筛选画板', 'Filter Pads')}
        onChange={(event) => setQuery(event.currentTarget.value)}
        onKeyDown={(event) => {
          if (event.nativeEvent.isComposing || event.keyCode === 229) return;
          if (event.key === 'Escape') { setQuery(''); setShowSearch(false); tree.current?.focus(); }
        }} />
      <button type="button" aria-label={t('清除搜索', 'Clear Search')} onClick={() => { setQuery(''); setShowSearch(false); }}><X size={12} /></button>
    </label>}
    {error && <div className="ax-sidebar-error" role="alert"><span>{error}</span><button type="button" onClick={() => act(async () => { await reload(); })}>{t('重试', 'Retry')}</button></div>}
    <div ref={tree} className="ax-sidebar-tree" role="tree" tabIndex={0} aria-label={t('画板与文件夹', 'Pads and Folders')}
      aria-activedescendant={focusedKey && rows.some(r => r.key === focusedKey) ? treeId + focusedKey : undefined}
      onContextMenu={(event) => {
        if ((event.target as HTMLElement).closest('.ax-tree-row')) return;
        event.preventDefault(); event.stopPropagation();
        setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, mode: 'rootArea' });
      }}
      onKeyDown={(event) => handleLibraryTreeKeyDown({
        event, rows, focusedKey, expanded, isMac, renaming: Boolean(renaming),
        onOpenSearch: () => { setShowSearch(true); requestAnimationFrame(() => searchInput.current?.select()); },
        onFocusKey: key => { setFocusKey(key); if (key) document.getElementById(treeId + key)?.scrollIntoView({ block: 'nearest' }); },
        onToggle: toggle,
        onActivate: row => {
          if (row.folder) { toggle(row.key); return; }
          const store = padStoreVersion();
          act(async () => {
            await withWorkspaceWriteBarrier(() => {
              assertPadStore(store);
              if (!alive.current) return;
              chooseRef.current(row.id);
            });
          });
        },
        onRename: beginRename,
        onDelete: requestDelete,
      })}>
      {drag.showRootDropZone && (
        <div className={'ax-tree-root-dropzone' + (drag.rootDropTopActive ? ' is-active' : '')} data-tree-root-drop="true">
          <ArrowUpToLine size={12} aria-hidden="true" />
          <span>{t('拖放至此移出到顶层', 'Drop here to move to top level')}</span>
        </div>
      )}
      {rows.map((row) => {
        const selected = renaming ? renaming.key === row.key : focusedKey?.startsWith('folder:') ? focusedKey === row.key : !row.folder && row.id === currentId;
        const target = drag.dropTarget?.key === row.key ? drag.dropTarget.placement : null;
        const title = formatForDisplay(row.title.trim()) || (row.folder ? t('未命名文件夹', 'Untitled Folder') : t('未命名画板', 'Untitled Pad'));
        const iconNode = <span className="ax-sidebar-row-icon-box" aria-hidden="true">
          {row.folder ? <FolderSymbol />
            : row.padKind === 'code' ? <CodeDiagramSymbol className="ax-sidebar-row-icon is-note" strokeWidth={1.45} />
              : <PadFlowchartSymbol className="ax-sidebar-row-icon is-note" strokeWidth={1.36} />}
        </span>;
        return <div id={treeId + row.key} key={row.key} data-tree-row-key={row.key} role="treeitem" data-pad-id={row.id} data-pad-key={row.key} data-pad-kind={row.folder ? 'folder' : 'diagram'}
          aria-level={row.depth + 1} aria-selected={selected} aria-expanded={row.hasChildren ? expanded.has(row.key) : undefined}
          className={'ax-tree-row' + (selected ? ' is-selected' : '') + (focusedKey === row.key ? ' is-focused' : '') + (drag.draggingKey === row.key ? ' is-dragging' : '') + (target ? ' drop-' + target : '') + (menu?.row?.key === row.key ? ' is-menu-open' : '')}
          style={{ '--ax-tree-depth': Math.min(row.depth, 8) } as CSSProperties}
          onPointerDown={(event) => drag.onRowPointerDown(event, row)}
          onContextMenu={(event) => { event.preventDefault(); event.stopPropagation(); setFocusKey(row.key); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row, mode: 'row' }); }}>
          <span className="ax-tree-indent" />
          {row.hasChildren
            ? <button type="button" className="ax-tree-chevron" aria-label={(expanded.has(row.key) ? t('折叠 ', 'Collapse ') : t('展开 ', 'Expand ')) + title}
              onClick={() => { resetDoubleClick(); toggle(row.key); tree.current?.focus({ preventScroll: true }); }}><DisclosureChevronSymbol expanded={expanded.has(row.key)} /></button>
            : <span className="ax-tree-chevron-placeholder" />}
          {renaming?.key === row.key
            ? <div className="ax-tree-rename">{iconNode}<input ref={focusRename} value={renaming.value} aria-label={t('名称', 'Name')}
              onFocus={(event) => { if (renaming.value === renaming.original) event.target.select(); }}
              onChange={(event) => { const v = renameDraft.current; if (v?.key === row.key) { v.value = event.target.value; setRenaming({ ...v }); } }}
              onBlur={() => { if (!isWorkspaceInert()) act(commitRename); }}
              onKeyDown={(event) => { event.stopPropagation(); if (event.nativeEvent.isComposing || event.keyCode === 229) return; if (event.key === 'Enter') { event.preventDefault(); act(commitRename); } else if (event.key === 'Escape') { event.preventDefault(); installRename(null); } }} /></div>
            : <button type="button" className="ax-tree-label"
              onClick={(event) => {
                if (drag.consumeSuppressedClick()) return;
                if (checkDoubleClick(row.key, event)) {
                  event.stopPropagation();
                  if (row.folder || row.hasChildren) toggle(row.key);
                  beginRename(row);
                  return;
                }
                setFocusKey(row.key);
                tree.current?.focus({ preventScroll: true });
                useWorkspaceStore.getState().setFocusContext('tree');
                const store = padStoreVersion();
                act(async () => {
                  await withWorkspaceWriteBarrier(() => {
                    assertPadStore(store); if (!alive.current) return;
                    if (row.folder) toggle(row.key);
                    else {
                      if (row.hasChildren) toggle(row.key);
                      chooseRef.current(row.id);
                    }
                  });
                });
              }}
              title={row.hasChildren ? title + t('（点击展开/折叠）', ' (Click to expand/collapse)') : title}>{iconNode}<span>{title}</span></button>}
          {!renaming && <span className="ax-tree-actions">
            <button type="button" aria-label={t('更多操作：', 'More actions: ') + title} onClick={(event) => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row, mode: 'row' }); }}><MoreHorizontal size={12} /></button>
            <button type="button" aria-label={(row.folder ? t('添加到文件夹：', 'Add to folder: ') : t('添加子项：', 'Add child: ')) + title} onClick={(event) => { const el = event.currentTarget; setMenu(prev => prev?.anchor.trigger === el ? null : { anchor: anchorAt(el, true), row, mode: 'quickAdd' }); }}><Plus size={12} /></button>
          </span>}
        </div>;
      })}
      {rows.length === 0 && <div className="ax-sidebar-empty">
        <strong>{showSearch && query.trim() ? t('没有匹配的画板', 'No Matching Pads') : t('从一张空白画板开始', 'Start with a blank pad')}</strong>
        <span>{t('新建画板或从模板创建图表。', 'Create a new Pad or start from a template.')}</span>
      </div>}
      <div className={'ax-sidebar-tree-bottom' + (drag.rootDropBottomActive ? ' is-root-drop-active' : '')} data-tree-root-drop="true"
        onClick={() => { setFocusKey(null); tree.current?.focus(); }}
        onContextMenu={(event) => { event.preventDefault(); event.stopPropagation(); setMenu({ anchor: { left: event.clientX, top: event.clientY, bottom: event.clientY }, row: null, mode: 'rootArea' }); }} />
    </div>
    {menu && <SidebarMenu anchor={menu.anchor} items={menuItems()} onClose={closeMenu} width={menu.mode === 'header' ? 276 : menu.mode === 'diagrams' ? 268 : menu.mode === 'rootArea' ? 196 : menu.mode === 'quickAdd' ? 216 : 244} />}
    {deleting && <PadTextDialog title={deleting.folder ? t('删除文件夹？', 'Delete Folder?') : t('删除画板？', 'Delete Pad?')}
      description={deleting.folder ? t('子文件夹将被移除，其中的画板将移至上一级。', 'Nested folders will be removed and their pads moved up.') : t(`将永久删除「${deleting.title}」。此操作无法撤销。`, `“${deleting.title}” will be permanently deleted. This cannot be undone.`)}
      submitLabel={t('删除', 'Delete')} danger t={t} onClose={() => setDeleting(null)} onSubmit={async () => {
        const store = padStoreVersion();
        const target = deleting;
        const beforeIndex = rows.findIndex((r) => r.key === target.key);
        const isRemoved = (r: Row) => r.key === target.key || (target.folder && r.folder && ancestorsOf(r.key).has(target.key));
        const nextSibling = rows.slice(beforeIndex + 1).find((r) => !isRemoved(r))
          ?? rows.slice(0, Math.max(0, beforeIndex)).reverse().find((r) => !isRemoved(r)) ?? null;
        if (target.folder) {
          await withWorkspaceWriteBarrier(async () => {
            assertPadStore(store);
            await request('canvas.folder.delete', { id: target.id, expectedUpdatedAt: target.acknowledged.updatedAt });
            assertPadStore(store); if (!alive.current) return;
            if (nextSibling?.folder) setFocusKey(nextSibling.key);
            else { setFocusKey(nextSibling?.key ?? null); if (nextSibling) chooseRef.current(nextSibling.id); }
          });
        } else {
          await deletePad(target.id, target.acknowledged);
          assertPadStore(store); if (!alive.current) return;
          if (currentId === target.id) {
            const visible = rows.filter((r) => !r.folder);
            const idx = visible.findIndex((r) => r.id === target.id);
            chooseRef.current(visible[idx + 1]?.id ?? visible[idx - 1]?.id ?? null);
          }
          setFocusKey(nextSibling?.key ?? null);
        }
        pendingDeleteFocusId.current = nextSibling?.id ?? null;
        assertPadStore(store);
        await reload(); assertPadStore(store); if (alive.current) refreshAndSkip();
      }} />}
    {drag.dragGhost}
  </section>;
}
