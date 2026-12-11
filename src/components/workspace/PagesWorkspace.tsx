import { useCallback, useEffect, useRef, useState } from 'react';
import { ChevronDown, ChevronRight, FilePlus2, FileText, Folder, LayoutTemplate, Plus, Search, Table2, X } from 'lucide-react';
import { workspaceRequest as request } from './api';
import { useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import type { BlockPage, PagesWorkspaceProps, WorkspaceDatabase } from './domain';
import { makeBlock, object } from './domain';
import { workspaceApi } from './api';
import { DatabaseWorkspace, viewIcons, viewName } from './DatabaseWorkspace';
import { BlockPageEditor } from './BlockPageEditor';
import { updateBlock } from './blockTreeModel';
import { localDayKey, PagesHome } from './PagesHome';
import type { TreeNode } from '../../types/tree';
import { applyPageTemplate, listPageTemplates } from './pageTemplates';
import type { PageTemplate } from './pageTemplates';
import { EmptyState, EntityIcon, IconButton, MenuRow, Modal, Popover, errorText, t } from './ui';
import { assertWorkspaceGeneration, useWorkspaceGeneration, workspaceGeneration } from './lifecycle';
import './workspace.css';
import './blocks.css';
import './calendar-timeline.css';

interface FolderSummary { id: string; name: string; parentId?: string | null; icon?: string; colorHex?: string }
interface NoteSummary { id: string; title: string; folderId?: string | null; snippet?: string; updatedAt?: number; isDeleted?: boolean; isLocked?: boolean }
export function PagesWorkspace(props: PagesWorkspaceProps = {}) {
  const generation = useWorkspaceGeneration();
  return <PagesWorkspaceOwner key={generation} {...props} />;
}
function PagesWorkspaceOwner({ selectedId: controlledId, folderId: controlledFolder, onSelect, onOpenNote, onNotice }: PagesWorkspaceProps) {
  const storedId = useWorkspaceStore(state => state.selectedId), revision = useWorkspaceStore(state => state.revision);
  const select = useWorkspaceStore(state => state.navigateTo), refresh = useWorkspaceStore(state => state.refresh);
  const selectedId = controlledId === undefined ? storedId : controlledId;
  const [pages, setPages] = useState<BlockPage[]>([]), [databases, setDatabases] = useState<WorkspaceDatabase[]>([]);
  const [folders, setFolders] = useState<FolderSummary[]>([]), [notes, setNotes] = useState<NoteSummary[]>([]);
  const [tree, setTree] = useState<TreeNode[]>([]), [defaultFolderId, setDefaultFolderId] = useState<string>();
  const [visibilityRevision, setVisibilityRevision] = useState(0), catalogGeneration = useRef(0);
  const [folderId, setFolderId] = useState<string | null>(controlledFolder ?? null);
  const [page, setPage] = useState<BlockPage | null>(null), [loading, setLoading] = useState(true);
  const [catalogReady, setCatalogReady] = useState(false), [error, setError] = useState(''), [query, setQuery] = useState('');
  const [templatePicker, setTemplatePicker] = useState<{ templates: PageTemplate[]; target?: BlockPage; selected?: PageTemplate; error?: string } | null>(null);
  const [busy, setBusy] = useState(false), [reloadPage, setReloadPage] = useState(0);
  const currentId = useRef(selectedId), owner = useRef(workspaceGeneration()); currentId.current = selectedId;
  const onError = useCallback((value: unknown) => { if (owner.current === workspaceGeneration()) setError(errorText(value)); }, []);
  const writeBarrier = <T,>(action: () => T | Promise<T>) => withWorkspaceWriteBarrier(async () => {
    assertWorkspaceGeneration(owner.current); const result = await action(); assertWorkspaceGeneration(owner.current); return result;
  });
  useEffect(() => { if (controlledFolder !== undefined) setFolderId(controlledFolder); }, [controlledFolder]);
  useEffect(() => { setFolderId(current => current && current !== selectedId ? null : current); }, [selectedId]);
  useEffect(() => {
    const home = (event: Event) => {
      const detail = object((event as CustomEvent<unknown>).detail);
      if (typeof detail.folderId === 'string') { setFolderId(detail.folderId); setPage(null); setLoading(false); }
    };
    const revoke = () => {
      catalogGeneration.current += 1;
      setTree(rows => rows.filter(row => row.kind !== 'notes'));
      setNotes([]); setVisibilityRevision(value => value + 1);
    };
    window.addEventListener('aexus:folder-home', home);
    window.addEventListener('aexus:note-visibility-invalidated', revoke);
    return () => {
      window.removeEventListener('aexus:folder-home', home);
      window.removeEventListener('aexus:note-visibility-invalidated', revoke);
    };
  }, []);
  useEffect(() => {
    let cancelled = false;
    const generation = catalogGeneration.current;
    void Promise.all([workspaceApi.pages(), workspaceApi.databases(), request<FolderSummary[]>('folder.list'),
      request<NoteSummary[]>('note.list'), request<TreeNode[]>('tree.list'),
      request<{ defaultFolderId?: string; defaultFolder?: { id: string } }>('catalog.snapshot')])
      .then(([nextPages, nextDatabases, nextFolders, nextNotes, nextTree, snapshot]) => {
        if (cancelled || generation !== catalogGeneration.current) return;
        const noteById = new Map(nextNotes.map(note => [note.id.toUpperCase(), note]));
        setDefaultFolderId(snapshot.defaultFolderId ?? snapshot.defaultFolder?.id);
        setTree(nextTree.map(row => {
          const note = row.kind === 'notes' ? noteById.get(row.id.toUpperCase()) : null;
          return note ? { ...row, title: note.title, isLocked: note.isLocked ?? row.isLocked } : row;
        }));
        setPages(nextPages); setDatabases(nextDatabases); setFolders(nextFolders); setNotes(nextNotes); setCatalogReady(true);
      }).catch(value => { if (!cancelled && generation === catalogGeneration.current) { setCatalogReady(true); setLoading(false); onError(value); } });
    return () => { cancelled = true; };
  }, [revision, visibilityRevision, onError]);
  const selectedFolder = controlledFolder ?? (folders.some(value => value.id === selectedId) ? selectedId : folderId);
  const database = databases.find(value => value.id === selectedId);
  const databaseId = database?.id, catalogTitle = database?.title;
  const onDatabaseTitle = useCallback((title: string) => {
    if (!databaseId || databaseId !== currentId.current || owner.current !== workspaceGeneration() || title === catalogTitle) return;
    setDatabases(rows => {
      const index = rows.findIndex(row => row.id === databaseId);
      if (index < 0 || rows[index].title === title) return rows;
      const next = rows.slice();
      next[index] = { ...rows[index], title };
      return next;
    });
    // A catalog read started before the rename can finish after the editor reported its title.
  }, [databaseId, catalogTitle]);
  useEffect(() => {
    if (!catalogReady) return;
    let cancelled = false;
    if (!selectedId || database || selectedFolder) { setPage(null); setLoading(false); return; }
    setLoading(true); setError('');
    void workspaceApi.page(selectedId).then(value => { if (!cancelled && currentId.current === selectedId) setPage(value); })
      .catch(value => { if (!cancelled) { setPage(null); onError(value); } }).finally(() => { if (!cancelled) setLoading(false); });
    return () => { cancelled = true; };
  }, [selectedId, database?.id, catalogReady, selectedFolder, reloadPage, onError]);
  const navigate = (id: string | null) => {
    void writeBarrier(() => {
      setFolderId(null); setError(''); if (onSelect) onSelect(id); else select('pages', id);
    }).catch(onError);
  };
  const openNote = (id: string) => {
    if (onOpenNote) onOpenNote(id);
    else void writeBarrier(() => select('notes', id)).catch(onError);
  };
  const openMap = () => onError(t('思维导图功能已移除', 'Mind Map is no longer available'));
  const changed = () => refresh();
  const createPage = async (parent?: BlockPage) => {
    if (busy) return;
    setBusy(true);
    try { await writeBarrier(async () => {
      const created = await workspaceApi.createPage(parent
        ? { parentPageId: parent.id, folderId: parent.folderId, title: t('无标题子页面', 'Untitled Subpage'), icon: 'doc.text', blocks: [makeBlock()] }
        : { title: '', folderId: selectedFolder, blocks: [makeBlock()] });
      assertWorkspaceGeneration(owner.current);
      setFolderId(null); refresh(); if (onSelect) onSelect(created.id); else select('pages', created.id);
    }); } catch (value) { onError(value); } finally { setBusy(false); }
  };
  const createDatabase = async () => {
    setBusy(true);
    try { await writeBarrier(async () => {
      const created = await workspaceApi.createDatabase({ title: t('无标题数据库', 'Untitled Database'), folderId: selectedFolder, defaultViewType: 'table' });
      setDatabases(values => [...values, created]); setFolderId(null); refresh(); if (onSelect) onSelect(created.id); else select('pages', created.id);
    }); } catch (value) { onError(value); } finally { setBusy(false); }
  };
  const deletePage = () => { if (!page) return; void writeBarrier(async () => {
    await workspaceApi.deletePage(page.id); setPage(null); refresh(); if (onSelect) onSelect(null); else select('pages', null);
  }).catch(onError); };
  const duplicatePage = () => { if (!page) return; void writeBarrier(async () => {
    const copy = await workspaceApi.duplicatePage(page.id); refresh(); if (onSelect) onSelect(copy.id); else select('pages', copy.id);
  }).catch(onError); };
  const reloadCurrentPage = (updated: BlockPage) => {
    setPage(updated); setReloadPage(value => value + 1); refresh();
  };
  const convertPage = () => { if (!page) return; void writeBarrier(async () => {
    await workspaceApi.convertPage(page.id);
    reloadCurrentPage(await workspaceApi.page(page.id));
    onNotice?.(t('已同步至传统笔记', 'Synced to Note'));
  }).catch(onError); };
  const embedDatabase = () => { if (!page) return; void writeBarrier(async () => {
    const updated = await workspaceApi.embedDatabase(page.id, t('内嵌任务看板', 'Embedded Task Board'));
    reloadCurrentPage(updated);
    onNotice?.(t('已在页面内嵌入多视图数据库', 'Embedded multi-view database'));
  }).catch(onError); };
  const deleteDatabase = (id: string) => { void writeBarrier(async () => {
    await workspaceApi.deleteDatabase(id); refresh(); if (onSelect) onSelect(null); else select('pages', null);
  }).catch(onError); };
  const openTemplates = async (target?: BlockPage) => {
    try { setTemplatePicker({ templates: await listPageTemplates(), target }); } catch (value) { onError(value); }
  };
  const acceptTemplate = async (template: PageTemplate, targetPageId?: string) => {
    if (busy) return;
    setBusy(true);
    setTemplatePicker(current => current && { ...current, error: undefined });
    try { await writeBarrier(async () => {
      const applied = await applyPageTemplate(template.id, { folderId: selectedFolder, targetPageId });
      if (targetPageId) {
        reloadCurrentPage(await workspaceApi.page(targetPageId));
        onNotice?.(t(`已套用模板「${template.title}」`, `Applied template “${template.title}”`));
      } else {
        if (applied.kind === 'database') setDatabases(values => [...values, applied.entity]);
        else setPages(values => [...values, applied.entity]);
        setFolderId(null); refresh();
        if (onSelect) onSelect(applied.entity.id); else select('pages', applied.entity.id);
      }
      setTemplatePicker(null);
    }); } catch (value) {
      setTemplatePicker(current => current && { ...current, error: errorText(value) });
    } finally { setBusy(false); }
  };
  const openDailyBrief = async () => {
    if (busy) return;
    setBusy(true);
    try {
      await writeBarrier(async () => {
        const today = localDayKey(new Date());
        const existing = (await workspaceApi.pages()).find(value => value.title.startsWith(today));
        const id = existing?.id ?? (await applyPageTemplate('daily-brief', {
          title: today + ' · ' + t('今日情报与行动手记', 'Daily Brief & Action Log'),
        })).entity.id;
        assertWorkspaceGeneration(owner.current);
        setFolderId(null); refresh();
        if (onSelect) onSelect(id); else select('pages', id);
      });
    } catch (value) { onError(value); }
    finally { setBusy(false); }
  };
  const toggleTodo = (pageId: string, blockId: string) => writeBarrier(async () => {
    const current = await workspaceApi.page(pageId);
    if (current.isDeleted || current.isTemplate) return;
    const blocks = updateBlock(current.blocks, blockId, block => block.type === 'todo' ? { ...block, isChecked: !block.isChecked } : block);
    const updated = await workspaceApi.savePage({ ...current, blocks });
    assertWorkspaceGeneration(owner.current);
    setPages(values => values.map(value => value.id === pageId ? updated : value));
  });
  const folder = folders.find(value => value.id === selectedFolder);
  const visiblePages = pages.filter(value => !value.parentPageId && (!selectedFolder || value.folderId === selectedFolder)
    && (!query || (value.title + ' ' + String(value.snippet ?? '')).toLocaleLowerCase().includes(query.toLocaleLowerCase())));
  const visibleDatabases = databases.filter(value => !value.parentPageId && (!selectedFolder || value.folderId === selectedFolder)
    && (!query || value.title.toLocaleLowerCase().includes(query.toLocaleLowerCase())));
  const visibleNotes = selectedFolder ? notes.filter(value => !value.isDeleted && value.folderId === selectedFolder
    && (!query || (value.title + ' ' + (value.snippet ?? '')).toLocaleLowerCase().includes(query.toLocaleLowerCase()))) : [];
  const childFolders = selectedFolder ? folders.filter(value => value.parentId === selectedFolder) : [];
  const home = !selectedId || !!selectedFolder;
  const heading = folder?.name || (home ? 'Pages' : database?.title || page?.title || t('无标题', 'Untitled'));
  const targetPage = templatePicker?.target;
  const selectedTemplate = templatePicker?.selected;
  const saved = (value: BlockPage) => {
    const metadataChanged = page?.title !== value.title || page?.icon !== value.icon;
    setPage(value); setPages(values => values.map(previous => previous.id === value.id ? { ...previous, ...value } : previous));
    if (metadataChanged) refresh();
    window.dispatchEvent(new CustomEvent('aexus:entity-updated', { detail: { kind: 'notion', id: value.id, title: value.title } }));
  };
  const createMenu = <Popover align="end" title={t('创建页面或数据库', 'Create Page or Database')} label={<Plus size={15} />} disabled={busy}>{close => <>
    <MenuRow icon={FilePlus2} onClick={() => { void createPage(); close(); }}>{t('新建页面', 'New Page')}</MenuRow>
    <MenuRow icon={Table2} onClick={() => { void createDatabase(); close(); }}>{t('新建数据库', 'New Database')}</MenuRow>
    <MenuRow icon={LayoutTemplate} onClick={() => { void openTemplates(); close(); }}>{t('从模板创建', 'Create from Template')}</MenuRow>
  </>}</Popover>;
  return <div className="ax-workspace ax-pages-workspace" onFocusCapture={() => useWorkspaceStore.getState().setFocusContext('editor')}
    onCompositionStart={() => useWorkspaceStore.getState().setComposing(true)} onCompositionEnd={() => useWorkspaceStore.getState().setComposing(false)}>
    {catalogReady && !loading && !!selectedId && (home || database || (!page && !!error)) && <header className="ax-pages-topbar"><button onClick={() => navigate(null)}><FileText size={14} />Pages</button>
      {(selectedId || selectedFolder) && <><ChevronRight size={12} /><Popover title={t('切换页面', 'Switch Page')} label={<><EntityIcon icon={page?.icon} database={!!database} size={13} /><span>{heading}</span><ChevronDown size={10} /></>} width={300}>
        {close => <><div className="ax-menu-heading">{t('页面', 'Pages')}</div>{pages.map(value => <MenuRow key={value.id} icon={FileText} selected={value.id === selectedId} onClick={() => { navigate(value.id); close(); }}>{value.title || t('无标题', 'Untitled')}</MenuRow>)}
          <div className="ax-menu-heading">{t('数据库', 'Databases')}</div>{databases.map(value => <MenuRow key={value.id} icon={Table2} selected={value.id === selectedId} onClick={() => { navigate(value.id); close(); }}>{value.title}</MenuRow>)}</>}
      </Popover></>}
      <span />{createMenu}</header>}
    {error && <div className="ax-error-banner" role="alert"><span>{error}</span><IconButton icon={X} label={t('关闭', 'Dismiss')} onClick={() => setError('')} /></div>}
    {!catalogReady || loading ? <div className="ax-loading" role="status">{t('正在载入 Pages…', 'Loading Pages…')}</div>
      : home && !selectedFolder ? <PagesHome pages={pages} notes={notes} createMenu={createMenu} onOpenPage={navigate} onOpenNote={openNote}
        onDailyBrief={() => void openDailyBrief()} onTemplates={() => void openTemplates()} onToggleTodo={toggleTodo} onError={onError} />
      : home ? <main className="ax-pages-home"><div className="ax-pages-home-heading"><Folder size={36} /><h1>{heading}</h1>
        <p>{selectedFolder ? t('此文件夹中的笔记、页面与数据库。', 'Notes, pages and databases in this folder.') : t('组织页面，构建工作空间。', 'Organize your pages and build your workspace.')}</p></div>
        <div className="ax-pages-home-tools"><button className="ax-primary-button" disabled={busy} onClick={() => void createPage()}><Plus size={14} />{t('新建页面', 'New Page')}</button>
          <button className="ax-secondary-button" disabled={busy} onClick={() => void createDatabase()}><Table2 size={14} />{t('新建数据库', 'New Database')}</button>
          <button className="ax-text-button" onClick={() => void openTemplates()}><LayoutTemplate size={14} />{t('模板', 'Templates')}</button>
          <label className="ax-query-search"><Search size={13} /><input value={query} aria-label={t('搜索 Pages', 'Search Pages')} placeholder={t('搜索…', 'Search…')} onChange={event => setQuery(event.target.value)} /></label></div>
        {childFolders.length > 0 && <section><h2>{t('文件夹', 'Folders')}</h2><div className="ax-pages-card-grid">{childFolders.map(value => <button className="ax-folder-card" key={value.id}
          onClick={() => void writeBarrier(() => { setFolderId(value.id); if (onSelect) onSelect(value.id); else select('pages', value.id); }).catch(onError)}><Folder size={21} /><strong>{value.name}</strong><ChevronRight size={13} /></button>)}</div></section>}
        {visiblePages.length > 0 && <section><h2>{t('页面', 'Pages')} <span>{visiblePages.length}</span></h2><div className="ax-pages-card-grid">{visiblePages.map(value => <button className="ax-page-card" key={value.id} onClick={() => navigate(value.id)}>
          {value.coverStyle && <div className="ax-page-card-cover" data-cover={value.coverStyle} />}<EntityIcon icon={value.icon} size={24} /><strong>{value.title || t('无标题', 'Untitled')}</strong>
          <p>{String(value.snippet ?? value.properties._description ?? '')}</p><small>{new Date(value.updatedAt * 1000).toLocaleDateString()}</small></button>)}</div></section>}
        {visibleDatabases.length > 0 && <section><h2>{t('数据库', 'Databases')} <span>{visibleDatabases.length}</span></h2><div className="ax-pages-card-grid">{visibleDatabases.map(value => {
          const Icon = viewIcons[value.advancedConfig.activeViewType] ?? Table2;
          return <button className="ax-page-card ax-database-card" key={value.id} onClick={() => navigate(value.id)}><span style={{ color: value.colorHex }}><EntityIcon icon={value.icon} database size={25} /></span>
            <strong>{value.title}</strong><small><Icon size={12} />{viewName(value.advancedConfig.activeViewType)}</small></button>;
        })}</div></section>}
        {visibleNotes.length > 0 && <section><h2>{t('笔记', 'Notes')} <span>{visibleNotes.length}</span></h2><div className="ax-pages-card-grid">{visibleNotes.map(note => <button className="ax-page-card" key={note.id} onClick={() => openNote(note.id)}><FileText size={24} /><strong>{note.title || t('无标题', 'Untitled')}</strong><p>{note.snippet}</p></button>)}</div></section>}
        {!visiblePages.length && !visibleDatabases.length && !visibleNotes.length && !childFolders.length && <EmptyState title={query ? t('没有匹配的内容', 'No matching content') : t('从一个页面开始', 'Start with a Page')}
          detail={query ? t('试试其他搜索词。', 'Try a different search.') : t('使用块编排想法，或创建六视图数据库。', 'Arrange ideas in blocks, or create a database with six views.')} />}
      </main> : database ? <DatabaseWorkspace key={database.id} id={database.id} onTitle={onDatabaseTitle}
          onOpenNote={openNote} onDeleteDatabase={deleteDatabase} />
        : page ? <BlockPageEditor key={page.id + ':' + reloadPage} page={page} pages={pages} databases={databases} onOpenPage={navigate} onOpenNote={openNote} onOpenMap={openMap}
          navigation={{ catalog: { tree, folders, defaultFolderId }, onNavigate: navigate, onOpenNote: openNote,
            onCreateChild: () => void createPage(page), creating: busy }}
          onSaved={saved} onCatalogChange={changed} onDelete={deletePage} onDuplicate={duplicatePage} onConvert={convertPage}
          onApplyTemplate={() => void openTemplates(page)} onEmbedDatabase={embedDatabase} onNotice={message => onNotice?.(message)} onError={onError} />
          : <EmptyState title={t('无法打开此页面', 'Unable to Open Page')} action={<button className="ax-secondary-button" onClick={() => setReloadPage(value => value + 1)}>{t('重试', 'Retry')}</button>} />}
    {templatePicker && <Modal title={t('页面模板', 'Page Templates')} onClose={() => { if (!busy) setTemplatePicker(null); }} className="ax-template-picker"
      footer={targetPage && <>
        <button className="ax-secondary-button" disabled={busy} onClick={() => setTemplatePicker(null)}>{t('取消', 'Cancel')}</button>
        {selectedTemplate && <>
          {!selectedTemplate.createsStandaloneDatabase && <button className="ax-secondary-button" disabled={busy}
            onClick={() => void acceptTemplate(selectedTemplate, targetPage.id)}>{t('套用到当前页', 'Apply to Current Page')}</button>}
          <button className="ax-primary-button" disabled={busy} onClick={() => void acceptTemplate(selectedTemplate)}>{selectedTemplate.createsStandaloneDatabase
            ? t('创建此多视图数据库', 'Create Multi-View Database') : t('使用此模板新建页面', 'Create Page from Template')}</button>
        </>}
      </>}>
      {templatePicker.error && <p className="ax-inline-error" role="alert">{templatePicker.error}</p>}
      {templatePicker.templates.length ? <div className="ax-pages-card-grid">{templatePicker.templates.map(template => <button key={template.id} className="ax-page-card" disabled={busy}
        aria-pressed={templatePicker.target ? templatePicker.selected?.id === template.id : undefined} onClick={() => {
          if (templatePicker.target) setTemplatePicker({ ...templatePicker, selected: template });
          else void acceptTemplate(template);
        }}>{template.coverPreset && <div className="ax-page-card-cover" data-cover={template.coverPreset} />}<span style={{ color: template.tintHex }}><EntityIcon icon={template.icon} size={25} /></span>
        <strong>{template.title || t('无标题模板', 'Untitled Template')}</strong><p>{template.subtitle}</p>
        {(template.createsStandaloneDatabase || template.embedsInlineDatabase) && <small><Table2 size={11} />{t('包含六视图数据库', 'Includes a Six-view Database')}</small>}</button>)}</div>
        : <EmptyState title={t('还没有页面模板', 'No Page Templates Yet')} detail={t('在页面选项中选择“保存为模板”。', 'Choose “Save as Template” from a page’s options.')} />}
    </Modal>}
  </div>;
}
export default PagesWorkspace;
