import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties } from 'react';
import { ArrowLeft, CirclePlus, FolderCog, Hash, LockKeyhole, MoreHorizontal, Pencil, Plus, Search, Trash2, X } from 'lucide-react';
import { request } from '../../api';
import { formatForDisplay } from '../common/formulaDisplay';
import type { SidebarProps } from './props';
import type { TagsSidebarViewState } from './viewState';
import type { SidebarNote, SidebarSmartFolder, SidebarTag } from './model';
import * as sidebarApi from './sidebarApi';
import { SmartFolderEditor } from './SmartFolderEditor';
import { useSidebarProjection } from './useSidebarProjection';
import { anchorAt, NoteTextSymbol, SidebarConfirmDialog, SidebarMenu, SidebarTextDialog, useSidebarLabels } from './ui';
import type { MenuAnchor, SidebarMenuItem, TextDialogState } from './ui';

interface TagsSidebarProps extends SidebarProps { selectTagRequest?: string | null; onSelectTagRequestConsumed?: () => void; createSmartFolderRequest?: number | null; onCreateSmartFolderRequestConsumed?: () => void; viewState?: TagsSidebarViewState; onViewStateChange?: (state: TagsSidebarViewState) => void }
export function TagsSidebar({ selectedId, revision, defaultSort = 'dateEdited', sortDirection = 'descending', onSelect, onError, onChanged, onBeforeMutation, onVisibleNotesChange, onNoteDestinationChange, selectTagRequest, onSelectTagRequestConsumed, createSmartFolderRequest, onCreateSmartFolderRequestConsumed, viewState, onViewStateChange }: TagsSidebarProps) {
  const l = useSidebarLabels();
  const [tags, setTags] = useState<SidebarTag[]>([]);
  const [folders, setFolders] = useState<SidebarSmartFolder[]>([]);
  const [notes, setNotes] = useState<SidebarNote[]>([]);
  const [matches, setMatches] = useState<Map<string, SidebarNote[]>>(new Map());
  const [selectedTags, setSelectedTags] = useState<Set<string>>(() => new Set(viewState?.selectedTags ?? []));
  const [selectedFolderId, setSelectedFolderId] = useState<string | null>(viewState?.selectedFolderId ?? null);
  const [query, setQuery] = useState(viewState?.query ?? '');
  const [returnNoteId, setReturnNoteId] = useState<string | null>(null);
  useEffect(() => {
    onViewStateChange?.({ selectedTags: [...selectedTags], selectedFolderId, query });
  }, [selectedTags, selectedFolderId, query, onViewStateChange]);
  const [epoch, setEpoch] = useState(0);
  const [loading, setLoading] = useState(true);
  const hasLoadedRef = useRef(false);
  const lastEpochRef = useRef(0);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [error, setError] = useState<string | null>(null);
  const [menu, setMenu] = useState<{ anchor: MenuAnchor; items: SidebarMenuItem[] } | null>(null);
  const [rename, setRename] = useState<TextDialogState | null>(null);
  const [deletingTag, setDeletingTag] = useState<string | null>(null);
  const [smartEditor, setSmartEditor] = useState<{ folder?: SidebarSmartFolder } | null>(null);
  const closeMenu = useCallback(() => setMenu(null), []);
  const closeRename = useCallback(() => setRename(null), []);
  const closeSmartEditor = useCallback(() => setSmartEditor(null), []);
  const closeDelete = useCallback(() => setDeletingTag(null), []);
  const isCurrent = useSidebarProjection(() => {
    // Tag names, counts and smart-folder results may be derived from multiple
    // notes. Rebuild the complete projection without discarding a new rule form.
    hasLoadedRef.current = false;
    setTags([]); setFolders([]); setNotes([]); setMatches(new Map());
    setSelectedTags(new Set()); setQuery(''); setSelectedFolderId(null); setReturnNoteId(null);
    setMenu(null); setRename(null); setDeletingTag(null);
    setError(null); setLoading(true);
  });
  const report = (reason: unknown) => { if (!isCurrent()) return; const message = sidebarApi.errorMessage(reason); setError(message); onError?.(message); };
  const reload = () => { setEpoch(value => value + 1); onChanged?.(); };

  useEffect(() => {
    let active = true;
    const immediate = !hasLoadedRef.current || lastEpochRef.current !== epoch;
    lastEpochRef.current = epoch;
    const runLoad = () => {
      if (!active || !isCurrent()) return;
      if (!hasLoadedRef.current) setLoading(true);
      void Promise.all([sidebarApi.loadTags(), sidebarApi.loadSmartFolders(), sidebarApi.loadNotes({ projection: 'sidebar', sort: defaultSort, direction: sortDirection })])
        .then(async ([nextTags, nextFolders, nextNotes]) => {
          if (!active || !isCurrent()) return;
          const results = await Promise.allSettled(nextFolders.map(async folder => [folder.id, await sidebarApi.evaluateSmartFolder(folder.id)] as const));
          if (!active || !isCurrent()) return;
          hasLoadedRef.current = true;
          setTags(nextTags); setFolders(nextFolders); setNotes(nextNotes);
          const nextMatches = new Map<string, SidebarNote[]>();
          let failure: string | null = null;
          for (const result of results) {
            if (result.status === 'fulfilled') nextMatches.set(result.value[0], result.value[1]);
            else failure ??= sidebarApi.errorMessage(result.reason);
          }
          setMatches(nextMatches); setError(failure);
          if (failure) onError?.(failure);
        }).catch(reason => { if (active && isCurrent()) { const message = sidebarApi.errorMessage(reason); setError(message); onError?.(message); } })
        .finally(() => { if (active && isCurrent()) setLoading(false); });
    };
    if (immediate) {
      runLoad();
      return () => { active = false; };
    }
    const timer = window.setTimeout(runLoad, 450);
    return () => { active = false; window.clearTimeout(timer); };
  }, [revision, epoch, onError, defaultSort, sortDirection, isCurrent]);

  useEffect(() => {
    if (!createSmartFolderRequest || busy) return;
    onCreateSmartFolderRequestConsumed?.();
    setSmartEditor({});
  }, [createSmartFolderRequest, busy]);

  useEffect(() => {
    if (!selectTagRequest) return;
    if (selectedId && !returnNoteId) setReturnNoteId(selectedId);
    setSelectedTags(new Set([selectTagRequest])); setSelectedFolderId(null); setQuery('');
    onSelectTagRequestConsumed?.();
  }, [selectTagRequest, selectedId, returnNoteId, onSelectTagRequestConsumed]);

  const selectedFolder = folders.find(folder => folder.id === selectedFolderId);
  const selectedFolderName = selectedFolder ? formatForDisplay(selectedFolder.name) : undefined;
  const destination = selectedFolderName ?? l('全部笔记', 'All Notes');
  useEffect(() => { onNoteDestinationChange(destination); }, [destination, onNoteDestinationChange]);
  const hasFilters = selectedTags.size > 0 || selectedFolderId !== null;
  useEffect(() => {
    if (!hasFilters) setReturnNoteId(null);
  }, [hasFilters]);
  const activeNotes = useMemo(() => notes.filter(note => !note.isDeleted), [notes]);
  const tagCounts = useMemo(() => {
    const counts = new Map<string, number>();
    const unlocked = activeNotes.filter(note => !note.isLocked);
    for (const item of tags) {
      const needle = item.tag.replace(/^#+|#+$/g, '').toLocaleLowerCase();
      let count = 0;
      for (const note of unlocked) {
        if (note.tags.some(t => {
          const normalized = t.toLocaleLowerCase();
          return normalized === needle || normalized.startsWith(needle + '/');
        })) count += 1;
      }
      counts.set(item.tag, count);
    }
    return counts;
  }, [activeNotes, tags]);
  const filteredNotes = useMemo(() => {
    const smartIds = selectedFolderId ? new Set((matches.get(selectedFolderId) ?? []).map(note => note.id)) : null;
    const base = smartIds ? activeNotes.filter(note => smartIds.has(note.id)) : activeNotes;
    if (selectedTags.size === 0) return base;
    const needles = [...selectedTags].map(tag => tag.replace(/^#+|#+$/g, '').toLocaleLowerCase());
    return base.filter(note => !note.isLocked && needles.every(needle => note.tags.some(tag => {
      const normalized = tag.toLocaleLowerCase();
      return normalized === needle || normalized.startsWith(needle + '/');
    })));
  }, [matches, activeNotes, selectedFolderId, selectedTags]);

  useEffect(() => {
    if (isCurrent() && !loading && !error && (!selectedFolderId || matches.has(selectedFolderId))) onVisibleNotesChange?.(filteredNotes.map(note => note.id));
  }, [loading, error, selectedFolderId, matches, filteredNotes, isCurrent, onVisibleNotesChange]);

  const transaction = async (action: () => Promise<void>) => {
    if (!isCurrent()) return;
    if (busyRef.current) throw new Error(l('操作正在进行，请稍候。', 'An operation is already in progress.'));
    busyRef.current = true; setBusy(true); setError(null);
    try {
      await onBeforeMutation?.();
      if (!isCurrent()) return;
      await action();
      if (isCurrent()) reload();
    }
    finally { busyRef.current = false; setBusy(false); }
  };
  const rememberOriginNote = () => {
    if (!returnNoteId && selectedId && activeNotes.some(note => note.id === selectedId)) {
      setReturnNoteId(selectedId);
    }
  };
  const toggleTag = (tag: string) => {
    rememberOriginNote();
    setSelectedTags(previous => { const next = new Set(previous); if (next.has(tag)) next.delete(tag); else next.add(tag); return next; });
  };
  const toggleFolder = (id: string) => {
    rememberOriginNote();
    setSelectedFolderId(previous => previous === id ? null : id);
  };
  const cleanQuery = query.trim().replace(/^#+|#+$/g, '').toLocaleLowerCase();
  const matchingTags = useMemo(() => {
    const list = tags.filter(tag => !cleanQuery || tag.tag.toLocaleLowerCase().includes(cleanQuery));
    return [...list].sort((a, b) => a.tag.localeCompare(b.tag, undefined, { sensitivity: 'base' }));
  }, [tags, cleanQuery]);
  const visibleTagSet = useMemo(() => new Set(matchingTags.map(item => item.tag.toLocaleLowerCase())), [matchingTags]);
  const canReturnToOrigin = Boolean(returnNoteId && returnNoteId !== selectedId && activeNotes.some(note => note.id === returnNoteId));
  const tagMenu = (tag: string): SidebarMenuItem[] => [
    { label: l('重命名标签…', 'Rename Tag…'), icon: <Pencil size={14} />, onSelect: () => setRename({
      title: l('重命名标签 #', 'Rename Tag #') + tag, initialValue: tag,
      description: l('未锁定笔记和使用此标签的智能文件夹条件将自动更新。', 'Unlocked notes and smart folder rules using this tag will be updated automatically.'),
      submitLabel: l('重命名', 'Rename'), onSubmit: async value => {
        const next = value.trim().replace(/^#+|#+$/g, '');
        if (!next) throw new Error(l('标签名称不能为空。', 'Tag name cannot be empty.'));
        await transaction(async () => { await sidebarApi.renameTag(tag, next); if (isCurrent()) setSelectedTags(previous => { const updated = new Set(previous); if (updated.delete(tag)) updated.add(next); return updated; }); });
      },
    }) },
    { label: l('创建智能文件夹', 'Create Smart Folder'), icon: <FolderCog size={14} />, onSelect: () => { void transaction(() => sidebarApi.createSmartFolder(tag, tag)).catch(report); } },
    { label: l('删除标签…', 'Delete Tag…'), icon: <Trash2 size={14} />, destructive: true, onSelect: () => setDeletingTag(tag) },
  ];
  const folderMenu = (folder: SidebarSmartFolder): SidebarMenuItem[] => [
    { label: l('编辑条件…', 'Edit Rules…'), icon: <Pencil size={14} />, onSelect: () => setSmartEditor({ folder }) },
    { label: l('删除智能文件夹', 'Delete Smart Folder'), icon: <Trash2 size={14} />, destructive: true, onSelect: () => { void transaction(async () => {
      await sidebarApi.deleteSmartFolder(folder.id); if (isCurrent() && selectedFolderId === folder.id) setSelectedFolderId(null);
    }).catch(report); } },
  ];
  const filterTitle = [selectedFolderName, ...[...selectedTags].sort().map(tag => '#' + tag)].filter(Boolean).join(' · ');
  return <section className="ax-sidebar-panel ax-tags-sidebar" data-tag-filter={selectedTags.size > 0 || undefined} aria-label={l('标签与智能文件夹', 'Tags & Smart Folders')}>
    <header className="ax-sidebar-header ax-sidebar-tall-header"><h2>{l('标签与智能文件夹', 'Tags & Smart Folders')}</h2>
      <button type="button" className="ax-sidebar-icon-button" disabled={busy} aria-label={l('新建智能文件夹', 'New Smart Folder')} onClick={() => setSmartEditor({})}><Plus size={16} /></button></header>
    <div className="ax-sidebar-hairline" />
    {error && <div className="ax-sidebar-error" role="alert"><span>{error}</span><button type="button" onClick={() => setEpoch(value => value + 1)}>{l('重试', 'Retry')}</button></div>}
    <div className="ax-tag-scroll"><h3>{l('智能文件夹', 'Smart Folders')}</h3>
      {!loading && folders.length === 0 && <button type="button" className="ax-tag-create" onClick={() => setSmartEditor({})}><CirclePlus size={14} />{l('新建智能文件夹…', 'New Smart Folder…')}</button>}
      {folders.map(folder => {
        const displayFolderName = formatForDisplay(folder.name);
        return <div className="ax-tag-row" key={folder.id}><button type="button" className={selectedFolderId === folder.id ? 'is-selected' : undefined} onClick={() => toggleFolder(folder.id)}><FolderCog size={15} /><span>{displayFolderName}</span>{matches.has(folder.id) && <span className="ax-sidebar-count">{matches.get(folder.id)?.length}</span>}</button>
          <button type="button" className="ax-tag-more" aria-label={l('智能文件夹操作：', 'Smart folder actions: ') + displayFolderName} onClick={event => setMenu({ anchor: anchorAt(event.currentTarget, true), items: folderMenu(folder) })}><MoreHorizontal size={13} /></button></div>;
      })}
      <h3 className="ax-tag-section-title">{l('标签', 'Tags')}</h3>
      {tags.length > 0 ? <><label className="ax-sidebar-search ax-tag-search"><Search size={13} /><input placeholder={l('查找标签', 'Find tags')} aria-label={l('查找标签', 'Find tags')} value={query} onChange={event => setQuery(event.currentTarget.value)}
        onKeyDown={event => { if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return; if (event.key === 'Escape' && query) { event.preventDefault(); setQuery(''); } else if (event.key === 'Enter' && matchingTags[0]) { event.preventDefault(); toggleTag(matchingTags[0].tag); } }} />
        {query && <button type="button" aria-label={l('清除标签搜索', 'Clear tag search')} onClick={() => setQuery('')}><X size={12} /></button>}</label>
        {matchingTags.map(tag => {
          const parts = tag.tag.split('/').filter(Boolean);
          const depth = cleanQuery ? 0 : Math.min(Math.max(0, parts.length - 1), 6);
          const parentPath = parts.length > 1 ? parts.slice(0, -1).join('/').toLocaleLowerCase() : '';
          const displayLabel = depth > 0 && visibleTagSet.has(parentPath) ? parts[parts.length - 1] : tag.tag;
          const displayCount = hasLoadedRef.current ? (tagCounts.get(tag.tag) ?? tag.count) : tag.count;
          return <div className="ax-tag-row" key={tag.tag} style={{ '--ax-tag-depth': depth } as CSSProperties}><button type="button" className={selectedTags.has(tag.tag) ? 'is-selected' : undefined} aria-pressed={selectedTags.has(tag.tag)} title={'#' + tag.tag} onClick={() => toggleTag(tag.tag)}><Hash size={15} /><span>{displayLabel}</span><span className="ax-sidebar-count">{displayCount}</span></button>
            <button type="button" className="ax-tag-more" aria-label={l('标签操作：#', 'Tag actions: #') + tag.tag} onClick={event => setMenu({ anchor: anchorAt(event.currentTarget, true), items: tagMenu(tag.tag) })}><MoreHorizontal size={13} /></button></div>;
        })}
        {matchingTags.length === 0 && <p className="ax-sidebar-hint">{l('没有匹配的标签。', 'No matching tags.')}</p>}</>
        : !loading && <p className="ax-sidebar-hint">{l('在笔记中添加 #标签，即可在这里筛选。', 'Add #tags in your notes to filter them here.')}</p>}
    </div>
    {hasFilters && <><div className="ax-sidebar-hairline" /><div className="ax-tag-results"><header><div><strong>{l(filteredNotes.length + ' 条匹配笔记', `${filteredNotes.length} ${filteredNotes.length === 1 ? 'Matching Note' : 'Matching Notes'}`)}</strong><span title={filterTitle}>{filterTitle}</span></div><div className="ax-tag-results-actions">{canReturnToOrigin && returnNoteId && <button type="button" className="ax-tag-results-return" onClick={() => onSelect(returnNoteId, 'notes')}><ArrowLeft size={11} />{l('返回原笔记', 'Back')}</button>}<button type="button" onClick={() => { setSelectedTags(new Set()); setSelectedFolderId(null); setQuery(''); setReturnNoteId(null); }}>{l('清除', 'Clear')}</button></div></header>
      <div className="ax-tag-result-list">{filteredNotes.map(note => {
        const formatted = formatForDisplay(note.title);
        const noteLabel = note.isLocked
          ? (!formatted || formatted === 'New Note' ? l('已锁定笔记', 'Locked Note') : formatted)
          : (!formatted || formatted === 'New Note' ? l('无标题笔记', 'New Note') : formatted);
        return <button type="button" key={note.id} className={note.id === selectedId ? 'is-selected' : undefined} onClick={() => { rememberOriginNote(); onSelect(note.id, 'notes'); }}>{note.isLocked ? <LockKeyhole size={14} className="ax-tag-lock-icon" /> : <NoteTextSymbol size={14} />}<span>{noteLabel}</span></button>;
      })}
        {!loading && filteredNotes.length === 0 && <p className="ax-sidebar-hint">{l('没有符合条件的笔记。', 'No notes match the current filters.')}</p>}</div>
    </div></>}
    {menu && <SidebarMenu anchor={menu.anchor} items={menu.items} onClose={closeMenu} />}
    {rename && <SidebarTextDialog state={rename} onClose={closeRename} onError={report} />}
    {deletingTag && <SidebarConfirmDialog title={l('删除标签？', 'Delete Tag?')} description={l('将从所有使用 #' + deletingTag + ' 的未锁定笔记中移除该标签。', 'This will remove #' + deletingTag + ' from all unlocked notes using this tag.')} confirmLabel={l('删除标签', 'Delete Tag')} onClose={closeDelete}
      onConfirm={() => transaction(async () => { await sidebarApi.deleteTag(deletingTag); if (isCurrent()) setSelectedTags(previous => { const next = new Set(previous); next.delete(deletingTag); return next; }); })} />}
    {smartEditor && <SmartFolderEditor folder={smartEditor.folder} existingTags={tags} onClose={closeSmartEditor} onSave={value => transaction(async () => { await request(value.id ? 'smart-folder.update' : 'smart-folder.create', value); })} />}
  </section>;
}
