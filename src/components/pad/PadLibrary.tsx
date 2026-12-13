import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useResource } from '../common/useResource';
import { EllipsisSymbol, FolderBadgePlusSymbol, FolderSymbol, PadFlowchartSymbol, SquareAndArrowDownSymbol } from '../sidebar/ui';
import { ArrowUpToLine, ChevronRight, Ellipsis, Pencil, Plus, Search, Trash2, WandSparkles, XCircle } from 'lucide-react';
import { afterWorkspaceInert, isTextEditingTarget, isWorkspaceInert, registerWorkspaceCommand, useWorkspaceStore } from '../../store';
import { registerWorkspaceFlush, withWorkspaceWriteBarrier } from '../../store/transitions';
import { padApi } from './padApi';
import { padVersion } from './padVersion';
import { assertPadStore, padRequest as request, padStoreVersion } from './padStore';
import { deletePad, updatePad, updatePadFields } from './padSessions';
import { PadMenu, PadMenuDivider, PadMenuItem } from './PadMenu';
import { templates as seedTemplates } from './PadTemplateGallery';
import type { PadBuiltInTemplateId } from './PadTemplateGallery';
import { PadTextDialog } from './PadDialogs';
import { usePadEnvironment } from './usePadEnvironment';
import { errorMessage, isPrivateNote } from './types';
import type { PadDiagram, PadNoteSummary, Translate } from './types';
import './pad.css';

interface PadFolder { id: string; name: string; parentId?: string | null; sortOrder?: number; updatedAt: number }
interface Row { id: string; title: string; depth: number; folder: boolean; parentId: string | null }
interface RenameDraft { id: string; folder: boolean; value: string; original: string; acknowledged: { updatedAt: number } }
interface DeleteTarget extends Row { acknowledged: { updatedAt: number } }
export interface PadLibraryProps { selectedId?: string | null; onSelect?: (id: string | null) => void }

// Read the current note only while the options menu is open.
function ConvertNoteItem({ t, onConvert }: { t: Translate; onConvert: (note: PadNoteSummary) => void }) {
  const id = useWorkspaceStore(state => state.selectedBySection.notes);
  const { data } = useResource<PadNoteSummary>('note.get', { id }, 0, !!id);
  if (!data || isPrivateNote(data)) return null;
  const title = data.title.trim() || t('当前笔记', 'Current Note');
  return <PadMenuItem icon={<WandSparkles size={14}/>} onClick={() => onConvert(data)}>
    {t('将「' + title + '」转为画板', 'Convert “' + title + '” to Pad')}
  </PadMenuItem>;
}

export function PadLibrary({ selectedId, onSelect }: PadLibraryProps = {}) {
  const { t, isMac, language, dark } = usePadEnvironment();
  const revision = useWorkspaceStore((store) => store.revision);
  const storeId = useWorkspaceStore((store) => store.selectedId);
  const select = useWorkspaceStore((store) => store.select);
  const refresh = useWorkspaceStore((store) => store.refresh);
  const currentId = selectedId === undefined ? storeId : selectedId;
  const [diagrams, setDiagrams] = useState<PadDiagram[]>([]);
  const [folders, setFolders] = useState<PadFolder[]>([]);
  const [query, setQuery] = useState<string | null>(null);
  const [expanded, setExpanded] = useState<Set<string>>(() => new Set());
  const [focusedFolder, setFocusedFolder] = useState<string | null>(null);
  const [error, setError] = useState('');
  const [renaming, setRenaming] = useState<RenameDraft | null>(null);
  const [deleting, setDeleting] = useState<DeleteTarget | null>(null);
  const [contextMenu, setContextMenu] = useState<{id: string; x: number; y: number; version: number} | null>(null);
  const [rootMenu, setRootMenu] = useState<{x: number; y: number; version: number} | null>(null);
  const [dragging, setDragging] = useState(false);
  const [dropFolder, setDropFolder] = useState<string | null>(null);
  const renameDraft = useRef<RenameDraft | null>(null);
  const pendingRename = useRef<Promise<void> | null>(null);
  const focusedFolderRef = useRef<string | null>(null);
  const catalog = useRef<{diagrams: PadDiagram[]; folders: PadFolder[]}>({ diagrams: [], folders: [] });
  const alive = useRef(true);
  const loadGeneration = useRef(0);
  const tree = useRef<HTMLDivElement>(null);
  const pendingDeleteFocusId = useRef<string | null | undefined>(undefined);
  useEffect(() => {
    if (deleting !== null || pendingDeleteFocusId.current === undefined) return;
    const targetId = pendingDeleteFocusId.current;
    pendingDeleteFocusId.current = undefined;
    const applyFocus = () => afterWorkspaceInert(() => {
      if (!alive.current || !tree.current || tree.current.closest('[hidden], [inert]') || useWorkspaceStore.getState().section !== 'pad') return;
      const focusEl = targetId
        ? tree.current.querySelector<HTMLElement>(`[role="treeitem"][data-pad-id="${CSS.escape(targetId)}"]`)
        : tree.current.querySelector<HTMLElement>('[role="treeitem"]');
      (focusEl ?? tree.current).focus({ preventScroll: true });
      useWorkspaceStore.getState().setFocusContext('tree');
    });
    applyFocus();
    const raf = requestAnimationFrame(applyFocus);
    return () => cancelAnimationFrame(raf);
  }, [deleting, diagrams, folders]);
  const chooseRef = useRef<(id: string | null) => void>(() => undefined);
  chooseRef.current = (id) => { if (onSelect) onSelect(id); else select(id); };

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
      renameDraft.current = null; pendingRename.current = null; focusedFolderRef.current = null;
      catalog.current = { diagrams: [], folders: [] };
      setQuery(null);
      setRenaming(null); setDeleting(null); setFocusedFolder(null); setExpanded(new Set());
      setDiagrams([]); setFolders([]); setContextMenu(null); setDragging(false); setDropFolder(null); setError('');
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
  useEffect(() => { if (!isPadActive) { setContextMenu(null); setRootMenu(null); } }, [isPadActive]);
  useEffect(() => {
    if (lastRevisionRef.current !== revision) {
      lastRevisionRef.current = revision;
      dirtyRef.current = true;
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
  useEffect(() => {
    const diagram = diagrams.find((item) => item.id === currentId);
    if (!diagram) return;
    const ancestors: string[] = []; const seen = new Set<string>(); let parent = diagram.padFolderId;
    while (parent && !seen.has(parent)) { seen.add(parent); ancestors.push(parent); parent = folders.find((folder) => folder.id === parent)?.parentId; }
    if (ancestors.length) setExpanded((current) => new Set([...current, ...ancestors]));
  }, [currentId, diagrams, folders]);

  const rows = useMemo<Row[]>(() => {
    const needle = query?.trim().toLocaleLowerCase();
    // canvas.list already returns the persisted pin and sort order.
    const cards = diagrams.map(({ id, title, padFolderId }) => ({ id, title,
      parentId: padFolderId ?? null, folder: false, depth: 0 }));
    if (needle) return cards.filter((card, index) => {
      const { nodeCount: nodes = 0, edgeCount: edges = 0 } = diagrams[index];
      const subtitle = t(nodes + ' 节点 · ' + edges + ' 连线',
        nodes + (nodes === 1 ? ' node · ' : ' nodes · ') + edges + (edges === 1 ? ' edge' : ' edges'));
      return card.title.toLocaleLowerCase().includes(needle) || subtitle.includes(needle);
    });
    const result: Row[] = [], visited = new Set<string>();
    const childFolders = new Map<string | null, PadFolder[]>(), childCards = new Map<string | null, Row[]>();
    for (const folder of [...folders].sort((a, b) => (a.sortOrder ?? 0) - (b.sortOrder ?? 0))) {
      const key = folder.parentId ?? null, list = childFolders.get(key);
      if (list) list.push(folder); else childFolders.set(key, [folder]);
    }
    for (const card of cards) {
      const list = childCards.get(card.parentId);
      if (list) list.push(card); else childCards.set(card.parentId, [card]);
    }
    const append = (parentId: string | null, depth: number) => {
      for (const folder of childFolders.get(parentId) ?? []) {
        if (visited.has(folder.id)) continue;
        visited.add(folder.id);
        result.push({ id: folder.id, title: folder.name, depth, folder: true, parentId });
        if (expanded.has(folder.id)) append(folder.id, depth + 1);
      }
      for (const card of childCards.get(parentId) ?? []) result.push({ ...card, depth });
    };
    append(null, 0);
    return result;
  }, [diagrams, folders, expanded, query, t]);
  const act = (action: () => Promise<void>) => {
    const store = padStoreVersion();
    void action().catch((reason: unknown) => { if (alive.current && store === padStoreVersion()) setError(errorMessage(reason)); });
  };
  const focusFolder = (id: string | null) => { focusedFolderRef.current = id; setFocusedFolder(id); };
  const toggle = (id: string) => setExpanded((current) => { const next = new Set(current); if (next.has(id)) next.delete(id); else next.add(id); return next; });
  // Creation can mount the field while the write barrier still owns focus.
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
        // Only our acknowledged write advances this edit's baseline; list reloads never do.
        value.acknowledged = { updatedAt: padVersion(saved) }; value.original = name;
        await reload();
        assertPadStore(store);
        if (!alive.current) return;
        refresh();
      }
    })();
    const pending: Promise<void> = operation.finally(() => { if (pendingRename.current === pending) pendingRename.current = null; });
    pendingRename.current = pending;
    return pending;
  };
  // Opening the new canvas can flush the sidebar while the user is typing.
  // Persist the latest draft, but only Enter or blur ends inline editing.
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
    if (renameDraft.current?.id === row.id && renameDraft.current.folder === row.folder) return;
    const store = padStoreVersion();
    act(async () => {
      const value: RenameDraft = { id: row.id, folder: row.folder, value: row.title, original: row.title, acknowledged: acknowledge(row) };
      await withWorkspaceWriteBarrier(() => { assertPadStore(store); if (alive.current) installRename(value); });
    });
  };
  const requestDelete = (row: Row) => {
    try { setDeleting({ ...row, acknowledged: acknowledge(row) }); }
    catch (reason) { setError(errorMessage(reason)); }
  };
  const create = (folder: boolean, parentId: string | null, template?: PadBuiltInTemplateId) => act(async () => {
    const store = padStoreVersion();
    await withWorkspaceWriteBarrier(async () => {
      assertPadStore(store);
      if (!alive.current) return;
      if (parentId && !catalog.current.folders.some((entry) => entry.id === parentId)) throw new Error(t('文件夹已不可用，请重新选择。', 'The folder is no longer available. Select it again.'));
      setQuery(null);
      if (folder) {
        const value = await request<PadFolder>('canvas.folder.create', { name: t('新建文件夹', 'New Folder'), parentId });
        assertPadStore(store); if (!alive.current) return;
        focusFolder(value.id); setExpanded((current) => new Set([...current, value.id, ...(parentId ? [parentId] : [])]));
        installRename({ id: value.id, folder: true, value: value.name, original: value.name, acknowledged: { updatedAt: padVersion(value) } });
      } else {
        const value = template
          ? await request<PadDiagram>('canvas.template.create', {
            name: template, createLinkedNotes: false, padFolderId: parentId, language: language === 'zh' ? 'zhHans' : 'en', isDark: dark,
          })
          : await padApi.create(t('未命名画板', 'Untitled Pad'), parentId);
        assertPadStore(store); if (!alive.current) return;
        if (parentId) setExpanded((current) => new Set([...current, parentId]));
        chooseRef.current(value.id); focusFolder(null);
        if (!template) installRename({ id: value.id, folder: false, value: value.title, original: value.title, acknowledged: { updatedAt: padVersion(value) } });
      }
      await reload(); assertPadStore(store); if (alive.current) refresh();
    });
  });
  const drop = (payload: string, parentId: string | null) => act(async () => {
    const store = padStoreVersion();
    if (payload.startsWith('pad-diagram:')) {
      const id = payload.slice(12);
      await updatePad(id, { padFolderId: parentId }, acknowledge({ id, folder: false }));
    } else if (payload.startsWith('pad-folder:')) {
      const id = payload.slice(11); if (id === parentId) return;
      let cursor = parentId; const seen = new Set<string>();
      while (cursor && !seen.has(cursor)) { if (cursor === id) throw new Error(t('不能将文件夹移入自身的子文件夹。', 'A folder cannot be moved into its descendant.')); seen.add(cursor); cursor = catalog.current.folders.find((folder) => folder.id === cursor)?.parentId ?? null; }
      const expectedUpdatedAt = acknowledge({ id, folder: true }).updatedAt;
      await withWorkspaceWriteBarrier(async () => { assertPadStore(store); await request('canvas.folder.update', { id, parentId, expectedUpdatedAt }); });
    } else return;
    assertPadStore(store); if (!alive.current) return;
    if (parentId) setExpanded((current) => new Set([...current, parentId]));
    await reload(); assertPadStore(store); if (alive.current) refresh();
  });

  const createRef = useRef(create); createRef.current = create;
  useEffect(() => registerWorkspaceCommand('file.new', () => { createRef.current(false, focusedFolderRef.current); return true; }, {
    priority: 100, when: () => useWorkspaceStore.getState().section === 'pad' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing,
  }), []);
  useEffect(() => registerWorkspaceCommand('file.delete', () => {
    const focused = document.activeElement?.closest<HTMLElement>('[role="treeitem"]');
    const inTree = Boolean(focused && tree.current?.contains(focused));
    const targetId = (inTree ? focused?.dataset.padId : null) ?? focusedFolderRef.current ?? currentId;
    const focusedKind = inTree ? focused?.dataset.padKind : undefined;
    const row = rows.find((item) => item.id === targetId && (focusedKind ? (focusedKind === 'folder') === item.folder : (focusedFolderRef.current ? item.folder : true)));
    if (!row) return false;
    requestDelete(row); return true;
  }, { priority: 90, when: () => useWorkspaceStore.getState().section === 'pad' && useWorkspaceStore.getState().focusContext === 'tree' && !useWorkspaceStore.getState().isComposing && !isTextEditingTarget(document.activeElement) }), [rows, currentId]);

  return <section className="pad-library" data-workspace-focus="tree" aria-label={t('画板', 'Pad')}>
    <header onDragOver={(event) => { if (dragging) event.preventDefault(); }}
      onDrop={(event) => { event.preventDefault(); drop(event.dataTransfer.getData('text/plain'), null); }}>
      <h2>{t('画板', 'Pad')}</h2>
      <button type="button" className="pad-icon-button" title={t('新建文件夹', 'New Folder')} aria-label={t('新建文件夹', 'New Folder')}
        onClick={() => create(true, focusedFolder)}><FolderBadgePlusSymbol className="pad-hdr-folder"/></button>
      <button type="button" className="pad-icon-button" title={t('导入画板 (.drawio / .xml)…', 'Import Pad (.drawio / .xml)…')} aria-label={t('导入画板', 'Import Pad')}
        onClick={() => window.dispatchEvent(new Event('aexus:pad-import'))}><SquareAndArrowDownSymbol className="pad-hdr-import"/></button>
      <PadMenu title={t('画板选项', 'Pad Options')} width={260} maxHeight={380} label={<EllipsisSymbol size={16}/>}>{close => <>
        <div className="pad-menu-section">{t('从精选模板新建', 'New from Template')}</div>
        {seedTemplates.filter(({ id }) => id !== 'blankCanvas').map(({ id, title, Icon }) => (
          <PadMenuItem key={id} icon={<Icon size={14}/>} onClick={() => { close(); create(false, focusedFolder, id); }}>{t(title[0], title[1])}</PadMenuItem>
        ))}
        <PadMenuDivider/>
        <ConvertNoteItem t={t} onConvert={note => {
          close();
          act(() => withWorkspaceWriteBarrier(async () => {
            const diagram = await request<PadDiagram>('note.compileToCanvas', { id: note.id, expectedUpdatedAt: padVersion(note) });
            if (!alive.current) return;
            setQuery(null); focusFolder(null); chooseRef.current(diagram.id); refresh();
          }));
        }}/>
        <PadMenuItem icon={<Search size={14}/>} onClick={() => { close(); setQuery(''); }}>{t('搜索节点流图…', 'Search Node Flow…')}</PadMenuItem>
      </>}</PadMenu>
    </header>
    <button type="button" className="pad-library-create" title={t('新建空白画板', 'New Blank Pad')} onClick={() => create(false, focusedFolder)}>
      <Plus size={11.5} strokeWidth={2.7}/>{t('新建画板', 'New Pad')}
    </button>
    {query !== null && <div className="pad-library-search"><Search size={12} aria-hidden="true"/>
      <input autoFocus value={query} placeholder={t('搜索节点流图…', 'Search Node Flow…')} aria-label={t('搜索节点流图', 'Search Node Flow')}
        onChange={event => setQuery(event.currentTarget.value)} onKeyDown={event => {
          if (event.nativeEvent.isComposing || event.keyCode === 229) return;
          if (event.key === 'Escape') { event.stopPropagation(); setQuery(null); }
          if (event.key === 'ArrowDown') {
            event.preventDefault();
            tree.current?.querySelector<HTMLElement>('[role="treeitem"]')?.focus();
          }
        }}/>
      <button type="button" aria-label={t('关闭搜索', 'Close search')} onClick={() => setQuery(null)}><XCircle size={12}/></button>
    </div>}
    {error && <div className="pad-inline-error" role="alert">{error}</div>}
    <div ref={tree} className="pad-library-tree" role="tree" aria-label={t('画板与文件夹', 'Pads and folders')}
      onContextMenu={(event) => {
        if ((event.target as Element).closest('.pad-library-row')) return;
        event.preventDefault();
        setRootMenu((current) => ({ x: event.clientX, y: event.clientY, version: (current?.version ?? 0) + 1 }));
      }}
      onKeyDown={(event) => {
      if (event.nativeEvent.isComposing || event.keyCode === 229 || event.target instanceof HTMLInputElement) return;
      const elements = Array.from(tree.current?.querySelectorAll<HTMLElement>('[role="treeitem"]') ?? []);
      const index = elements.indexOf(document.activeElement as HTMLElement);
      const row = rows[index];
      if (event.key === 'ArrowDown' || event.key === 'ArrowUp') { event.preventDefault(); elements[Math.max(0, Math.min(elements.length - 1, index + (event.key === 'ArrowDown' ? 1 : -1)))]?.focus(); }
      else if (row && (event.key === 'ArrowRight' || event.key === 'ArrowLeft') && row.folder) { event.preventDefault(); setExpanded((current) => { const next = new Set(current); if (event.key === 'ArrowRight') next.add(row.id); else next.delete(row.id); return next; }); }
      else if (row && (event.key === 'Enter' || event.key === 'F2')) { event.preventDefault(); beginRename(row); }
      else if (row && (((isMac ? event.metaKey : event.ctrlKey) && (event.key === 'Backspace' || event.key === 'Delete'))
        || (!isMac && event.key === 'Delete' && !event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey))) { event.preventDefault(); event.stopPropagation(); requestDelete(row); }
    }}>
      {rows.map((row) => <div key={`${row.folder}:${row.id}`} role="treeitem" data-pad-id={row.id} data-pad-kind={row.folder ? 'folder' : 'diagram'} aria-level={row.depth + 1} aria-expanded={row.folder ? expanded.has(row.id) : undefined} aria-selected={row.folder ? focusedFolder === row.id : currentId === row.id && !focusedFolder} tabIndex={0}
        className={`pad-library-row ${(row.folder ? focusedFolder === row.id : currentId === row.id && !focusedFolder) ? 'is-selected' : ''}`} data-active={!row.folder && currentId === row.id} data-drop={row.folder && dropFolder === row.id} style={{ paddingLeft: row.depth * 14 + 6 }} draggable={!renaming}
        onContextMenu={(event) => { event.preventDefault(); event.currentTarget.focus(); setContextMenu((current) => ({ id: row.id, x: event.clientX, y: event.clientY, version: (current?.version ?? 0) + 1 })); }}
        onDragEnd={() => { setDragging(false); setDropFolder(null); }}
        onDragStart={(event) => { setDragging(true); event.dataTransfer.setData('text/plain', `${row.folder ? 'pad-folder:' : 'pad-diagram:'}${row.id}`); event.dataTransfer.effectAllowed = 'move'; }}
        onDragOver={(event) => { if (event.dataTransfer.types.includes('text/plain')) { event.preventDefault(); event.dataTransfer.dropEffect = 'move'; if (row.folder && dragging) setDropFolder(row.id); } }}
        onDragLeave={(event) => { if (!(event.relatedTarget instanceof Node) || !event.currentTarget.contains(event.relatedTarget)) setDropFolder(null); }}
        onDrop={(event) => {
          event.preventDefault(); event.stopPropagation(); setDropFolder(null);
          if (row.folder) setExpanded(current => new Set(current).add(row.id));
          drop(event.dataTransfer.getData('text/plain'), row.folder ? row.id : row.parentId);
        }}
        onClick={(event) => {
          if (renameDraft.current?.id === row.id) return;
          const rowEl = event.currentTarget;
          rowEl.focus({ preventScroll: true });
          useWorkspaceStore.getState().setFocusContext('tree');
          const store = padStoreVersion();
          act(async () => { await withWorkspaceWriteBarrier(() => {
            assertPadStore(store); if (!alive.current) return;
            if (row.folder) { focusFolder(row.id); toggle(row.id); } else { focusFolder(null); chooseRef.current(row.id); }
          }); });
        }}
        onDoubleClick={() => beginRename(row)}>
        <span className="pad-tree-disclosure">{row.folder && <button type="button" tabIndex={-1} aria-expanded={expanded.has(row.id)}
          aria-label={expanded.has(row.id) ? t('折叠文件夹', 'Collapse folder') : t('展开文件夹', 'Expand folder')}
          onClick={(event) => { event.stopPropagation(); toggle(row.id); }} onDoubleClick={(event) => event.stopPropagation()}><ChevronRight size={10.5} strokeWidth={2.5}/></button>}</span>
        <span className="pad-tree-icon-box" aria-hidden="true">{row.folder ? <FolderSymbol className="pad-library-folder-icon" filled={expanded.has(row.id)}/> : <PadFlowchartSymbol className="pad-library-flow-icon" strokeWidth={currentId === row.id ? 1.44 : 1.24}/>}</span>
        {renaming?.id === row.id ? <input ref={focusRename} value={renaming.value} placeholder={row.folder ? t('文件夹名称', 'Folder Name') : t('画板名称', 'Pad Name')} aria-label={t('名称', 'Name')} onFocus={event => { if (renaming.value === renaming.original) event.target.select(); }} onClick={(event) => event.stopPropagation()} onChange={(event) => {
          const value = renameDraft.current;
          if (value?.id === row.id) { value.value = event.target.value; setRenaming({ ...value }); }
        }} onBlur={() => { if (!isWorkspaceInert()) act(commitRename); }} onKeyDown={(event) => { event.stopPropagation(); if (event.nativeEvent.isComposing || event.keyCode === 229) return; if (event.key === 'Enter') { event.preventDefault(); act(commitRename); } else if (event.key === 'Escape') { event.preventDefault(); installRename(null); } }}/>
          : <span className="pad-tree-title">{row.title.trim() || t('未命名画板', 'Untitled Pad')}</span>}
        <span onClick={(event) => event.stopPropagation()} className="pad-row-menu"><PadMenu contextOnly contextPoint={contextMenu?.id === row.id ? contextMenu : undefined} title={t('项目操作', 'Item actions')} label={<Ellipsis size={13}/>}>{(close) => <>
          {row.folder && <>
            <PadMenuItem icon={<Plus size={14}/>} onClick={() => { close(); create(false, row.id); }}>{t('在此文件夹新建画板', 'New Pad Here')}</PadMenuItem>
            <PadMenuItem icon={<FolderBadgePlusSymbol size={15}/>} onClick={() => { close(); create(true, row.id); }}>{t('新建子文件夹', 'New Subfolder')}</PadMenuItem>
            <PadMenuDivider/>
          </>}
          <PadMenuItem icon={<Pencil size={13}/>} onClick={() => { close(); beginRename(row); }}>{t('重命名', 'Rename')}</PadMenuItem>
          {row.parentId && <PadMenuItem icon={<ArrowUpToLine size={13}/>} onClick={() => { close(); drop(`${row.folder ? 'pad-folder:' : 'pad-diagram:'}${row.id}`, null); }}>{t('移至顶层', 'Move to Top Level')}</PadMenuItem>}
          <PadMenuDivider/>
          <PadMenuItem icon={<Trash2 size={13}/>} danger onClick={() => { close(); requestDelete(row); }}>{row.folder ? t('删除文件夹', 'Delete Folder') : t('删除画板', 'Delete Pad')}</PadMenuItem>
        </>}</PadMenu></span>
      </div>)}
      {rows.length === 0 && query?.trim() && <div className="pad-library-empty">
        <strong>{t('没有匹配的节点流图', 'No matching node flows')}</strong>
        <button type="button" onClick={() => setQuery(null)}>{t('清除搜索', 'Clear Search')}</button>
      </div>}
      {rows.length === 0 && !query?.trim() && <div className="pad-library-empty"><strong>{t('从一张空白画板开始', 'Start with a blank pad')}</strong><p>{t('新建画板或文件夹来组织流程图与架构图。', 'Create a pad or folder to organize diagrams.')}</p></div>}
      <div onClick={() => focusFolder(null)} className={`pad-root-drop ${dragging ? 'is-dragging' : ''}`} onDragOver={(event) => { if (event.dataTransfer.types.includes('text/plain')) event.preventDefault(); }} onDrop={(event) => { event.preventDefault(); drop(event.dataTransfer.getData('text/plain'), null); }}>{dragging ? t('拖放到此处移至顶层', 'Drop here to move to top level') : null}</div>
    </div>
    {rootMenu && <span className="pad-row-menu" style={{ position: 'fixed', left: rootMenu.x, top: rootMenu.y, width: 0, height: 0, overflow: 'hidden' }}><PadMenu contextOnly contextPoint={rootMenu} title={t('画板操作', 'Pad actions')} label={null}>{(close) => <>
      <PadMenuItem icon={<PadFlowchartSymbol size={14} strokeWidth={1.6}/>} onClick={() => { close(); setRootMenu(null); create(false, null); }}>{t('新建画板', 'New Pad')}</PadMenuItem>
      <PadMenuItem icon={<FolderBadgePlusSymbol size={15}/>} onClick={() => { close(); setRootMenu(null); create(true, null); }}>{t('新建文件夹', 'New Folder')}</PadMenuItem>
    </>}</PadMenu></span>}
    {deleting && <PadTextDialog title={deleting.folder ? t('删除文件夹？', 'Delete Folder?') : t('删除画板？', 'Delete Pad?')} description={deleting.folder ? t('子文件夹将被移除，其中的画板将移至上一级。', 'Nested folders will be removed and their pads moved up.') : t(`将永久删除「${deleting.title}」。此操作无法撤销。`, `“${deleting.title}” will be permanently deleted. This cannot be undone.`)} submitLabel={t('删除', 'Delete')} danger t={t} onClose={() => setDeleting(null)} onSubmit={async () => {
      const store = padStoreVersion();
      const target = deleting;
      const beforeIndex = rows.findIndex((row) => row.id === target.id && row.folder === target.folder);
      const nextSibling = rows.slice(beforeIndex + 1).find((row) => row.id !== target.id)
        ?? rows.slice(0, Math.max(0, beforeIndex)).reverse().find((row) => row.id !== target.id)
        ?? null;
      if (target.folder) await withWorkspaceWriteBarrier(async () => {
        assertPadStore(store);
        await request('canvas.folder.delete', { id: target.id, expectedUpdatedAt: target.acknowledged.updatedAt });
        assertPadStore(store);
        if (!alive.current) return;
        if (nextSibling?.folder) focusFolder(nextSibling.id);
        else { focusFolder(null); if (nextSibling) chooseRef.current(nextSibling.id); }
      });
      else {
        await deletePad(target.id, target.acknowledged);
        assertPadStore(store); if (!alive.current) return;
        if (currentId === target.id) {
          const visible = rows.filter((row) => !row.folder);
          const index = visible.findIndex((row) => row.id === target.id);
          chooseRef.current(visible[index + 1]?.id ?? visible[index - 1]?.id ?? null);
        }
        if (nextSibling?.folder) focusFolder(nextSibling.id);
      }
      pendingDeleteFocusId.current = nextSibling?.id ?? null;
      assertPadStore(store);
      await reload(); assertPadStore(store); if (alive.current) refresh();
    }}/>}
  </section>;
}
