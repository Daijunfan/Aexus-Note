import { useEffect, useRef, useState } from 'react';
import { CalendarDays, CalendarRange, Check, ChevronDown, Columns3, Copy, LayoutGrid, List, MoreHorizontal, Pencil, Plus, Table2, Trash2, X } from 'lucide-react';
import type { CSSProperties, ReactNode } from 'react';
import { registerWorkspaceFlush } from '../../store';
import { InlineDatabaseActions, RecordTitlePopover } from './InlineDatabaseActions';
import type { InlineDatabaseOptions } from './InlineDatabaseActions';
import type { LucideIcon } from 'lucide-react';
import type { DatabaseViewProps, RowTemplate, SavedView, ViewType, WorkspaceDatabase, WorkspaceItem } from './domain';
import { activeView, makeView, newId, retainActiveView, selectView, swatches, viewTypes } from './domain';
import { useDatabase } from './useDatabase';
import { projectedGroups } from './query';
import { QueryControls } from './QueryControls';
import { DeferredField } from './DeferredField';
import { TableView } from './TableView';
import { BoardView, GalleryView } from './CardViews';
import { ListView } from './ListView';
import { CalendarView } from './CalendarView';
import { TimelineView } from './TimelineView';
import { ItemDetail } from './ItemDetail';
import { ComputedValuesProvider } from './ComputedCell';
import { consumeDatabaseLocation, useNavigationHandoff } from './navigation';
import { EntityIcon, IconButton, MenuRow, Modal, Popover, Select, t } from './ui';
import { useLanguage } from '../common/useLanguage';

export const viewIcons: Record<ViewType, LucideIcon> = { table: Table2, board: Columns3, timeline: CalendarRange, list: List, calendar: CalendarDays, gallery: LayoutGrid };
export function viewName(type: ViewType): string {
  return ({ table: t('表格', 'Table'), board: t('看板', 'Board'), timeline: t('时间轴', 'Timeline'),
    list: t('列表', 'List'), calendar: t('日历', 'Calendar'), gallery: t('画廊', 'Gallery') })[type];
}
function tabLabel(tab: SavedView): string {
  const builtInName = tab.viewType[0].toUpperCase() + tab.viewType.slice(1);
  return tab.name === builtInName || !tab.name ? viewName(tab.viewType) : tab.name;
}

export function DatabaseWorkspace({ id, compact = false, readOnly = false, onOpenNote, onDeleteDatabase, onTitle, inline, refreshRevision, navigation }: {
  id: string; compact?: boolean; readOnly?: boolean; onOpenNote?: (id: string) => void; onDeleteDatabase?: (id: string, discardFailed?: boolean) => void;
  onTitle?: (title: string) => void; inline?: InlineDatabaseOptions; refreshRevision?: number;
  navigation?: ReactNode;
}) {
  useLanguage();
  const [previewConfig, setPreviewConfig] = useState<WorkspaceDatabase['advancedConfig'] | null>(null);
  const data = useDatabase(id, refreshRevision, readOnly ? previewConfig : null);
  const { database, loading, error, setError, onError } = data;
  const [editing, setEditing] = useState<WorkspaceItem | null>(null);
  const [renaming, setRenaming] = useState<SavedView | null>(null);
  const [tabName, setTabName] = useState('');
  const [menuTab, setMenuTab] = useState<string | null>(null);
  const [newTabType, setNewTabType] = useState<ViewType>('timeline');
  const [newTabName, setNewTabName] = useState('');
  const [editingTitle, setEditingTitle] = useState(false), [title, setTitle] = useState('');
  const titleDraftRef = useRef({ editing: false, title: '', database: null as WorkspaceDatabase | null, readOnly: false, onDatabase: data.onDatabase, onError });
  const titleCanceledRef = useRef(false);
  titleDraftRef.current = { editing: editingTitle, title, database, readOnly, onDatabase: data.onDatabase, onError };
  const startTitleRename = () => {
    if (readOnly) return;
    titleCanceledRef.current = false;
    setEditingTitle(true);
  };
  const commitTitleRename = () => {
    const state = titleDraftRef.current;
    if (!state.editing || state.readOnly || !state.database) return;
    titleDraftRef.current = { ...state, editing: false };
    if (titleCanceledRef.current) {
      titleCanceledRef.current = false;
      setEditingTitle(false);
      return;
    }
    setEditingTitle(false);
    const trimmed = state.title.trim() || t('无标题数据库', 'Untitled Database');
    if (trimmed !== state.database.title) {
      const previousTitle = state.database.title;
      void state.onDatabase({ ...state.database, title: trimmed }).catch(err => {
        setTitle(previousTitle);
        state.onError(err);
      });
    }
  };
  useEffect(() => {
    if (!editingTitle || readOnly) return;
    return registerWorkspaceFlush(() => { if (!imeComposingRef.current) commitTitleRename(); }, { priority: -5 });
  }, [editingTitle, readOnly]);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const imeComposingRef = useRef(false);
  const isIme = (event: { nativeEvent?: { isComposing?: boolean }; keyCode?: number }) =>
    imeComposingRef.current || Boolean(event.nativeEvent?.isComposing) || event.keyCode === 229;
  const location = useNavigationHandoff().database;
  useEffect(() => { setPreviewConfig(null); }, [id]);
  useEffect(() => {
    if (readOnly) {
      setEditingTitle(false); setMenuTab(null); setRenaming(null); setConfirmDelete(false); setEditing(null);
    } else setPreviewConfig(null);
  }, [readOnly]);
  useEffect(() => {
    if (compact || readOnly || !location || location.databaseId !== id || loading || !database) return;
    if (location.itemId) {
      const target = data.allItems.find(item => item.id === location.itemId);
      if (!target) { onError(t('找不到此数据库记录。', 'This database record could not be found.')); consumeDatabaseLocation(location); return; }
      setEditing(target);
    }
    consumeDatabaseLocation(location);
  }, [location, id, loading, database, data.allItems, compact, readOnly, onError]);
  useEffect(() => { if (database) { setTitle(database.title); onTitle?.(database.title); } }, [database?.title, onTitle]);
  if (loading && !database) return <div className="ax-loading" role="status">{t('正在载入数据库…', 'Loading database…')}</div>;
  if (!database) return <div className="ax-workspace-error" role="alert">
    <span>{error || t('数据库不存在。', 'Database not found.')}</span>
    {data.hasFailedWrite && <div className="ax-control-line" style={{ marginTop: 10 }}>
      <button className="ax-secondary-button" onClick={() => void data.retry().catch(onError)}>{t('重新载入并重试编辑', 'Reload and Retry Edits')}</button>
      <button className="ax-text-button" onClick={() => void data.discardAll().catch(onError)}>{t('放弃更改', 'Discard Changes')}</button>
    </div>}
  </div>;
  const config = readOnly && previewConfig ? previewConfig : database.advancedConfig;
  const current = activeView(config);
  const saveConfig = (next: typeof config) => {
    if (readOnly) {
      const prev = previewConfig;
      setPreviewConfig(next);
      void data.preview(next).catch(err => {
        setPreviewConfig(prev);
        onError(err);
      });
    } else {
      void data.onConfig(next).catch(onError);
    }
  };
  const create = async (values: Partial<WorkspaceItem>, template?: RowTemplate | null) => {
    const selected = template === undefined ? config.templates.find(value => value.id === config.defaultTemplateId) : template;
    if (selected) {
      const overrides: Partial<WorkspaceItem> = { ...values };
      if (overrides.title !== undefined) overrides.title = overrides.title.trim();
      const item = await data.onApplyTemplate(selected.id, overrides);
      return item ? data.currentItem(item.id) ?? item : undefined;
    }
    const merged: Partial<WorkspaceItem> = { ...values };
    merged.title = merged.title?.trim() || t('无标题', 'Untitled');
    if (!merged.columnId) merged.columnId = database.columns.find(column => column.isDefaultNewItemStage && !column.isCompletedStage)?.id
      ?? [...database.columns].sort((a, b) => a.sortOrder - b.sortOrder).find(column => !column.isCompletedStage)?.id
      ?? database.columns[0]?.id;
    const item = await data.onCreate(merged);
    return item ? data.currentItem(item.id) ?? item : undefined;
  };
  const defaultTemplate = config.templates.find(template => template.id === config.defaultTemplateId);
  const createFromTemplate = (template: RowTemplate | null) => { void create({}, template).catch(onError); };
  const props: DatabaseViewProps = {
    database, items: data.items, config, compact, readOnly, onOpenNote, groups: data.result ? projectedGroups(data.result.groups, data.items, config, database) : [], onOpen: item => { if (!readOnly) setEditing(item); },
    onSave: readOnly ? async () => undefined : data.onSave, onCreate: readOnly ? async () => undefined : create,
    onDelete: readOnly ? async () => undefined : data.onDelete, onConfig: readOnly ? async next => { saveConfig(next); } : data.onConfig,
    onMove: readOnly ? async () => undefined : data.onMove, onTimeline: readOnly ? async () => undefined : data.onTimeline, onDatabase: readOnly ? async () => undefined : data.onDatabase,
    onDeleteColumn: readOnly ? async () => undefined : data.onDeleteColumn, onError,
  };
  const addView = (type: ViewType) => {
    const saved = retainActiveView(config), tab = makeView(type, newTabName.trim() || undefined);
    saveConfig(selectView({ ...saved, viewTabs: [...saved.viewTabs, tab] }, tab.id));
  };
  const duplicateView = (tab: SavedView) => {
    const saved = retainActiveView(config);
    const source = saved.viewTabs.find(value => value.id === tab.id) ?? tab;
    const copy = { ...structuredClone(source), id: newId(), name: tabLabel(source) + t(' 副本', ' Copy') };
    saveConfig(selectView({ ...saved, viewTabs: [...saved.viewTabs, copy] }, copy.id));
  };
  const removeView = (tab: SavedView) => {
    if (config.viewTabs.length <= 1) return;
    const remaining = config.viewTabs.filter(value => value.id !== tab.id);
    saveConfig(selectView({ ...config, viewTabs: remaining }, tab.id === config.activeViewTabId ? remaining[0].id : config.activeViewTabId ?? remaining[0].id));
  };
  const hex = database.colorHex?.trim().replace(/^#/, '');
  const tint = /^[0-9a-f]{6}$/i.test(hex) && hex.toLowerCase() !== '007aff' ? '#' + hex : 'var(--ws-accent)';
  return <section style={{ '--db-tint': tint } as CSSProperties} className={`ax-database ${compact ? 'is-compact' : ''}`} aria-label={database.title || t('数据库', 'Database')}>
    <header className={`ax-database-header ${readOnly ? 'is-readonly' : ''}`}>
      <Popover disabled={readOnly} title={t('数据库图标与颜色', 'Database Icon and Color')} className="ax-database-icon"
        label={<EntityIcon icon={database.icon} database size={compact ? 15 : 16} />} width={230}>
        <div className="ax-control-popover"><label>{t('图标', 'Icon')}<DeferredField aria-label={t('数据库图标', 'Database icon')} value={database.icon}
          onCommit={icon => { void data.onDatabase({ ...database, icon }).catch(onError); }} /></label>
          <div className="ax-swatch-row">{swatches.map(color => <button key={color} type="button" className={database.colorHex?.toLowerCase() === color.toLowerCase() ? 'is-selected' : undefined} style={{ background: color }} aria-label={color}
            onClick={() => { void data.onDatabase({ ...database, colorHex: color }).catch(onError); }}>{database.colorHex?.toLowerCase() === color.toLowerCase() && <Check size={11} color="#fff" />}</button>)}</div></div>
      </Popover>
      {editingTitle && !readOnly ? <input className="ax-database-title-input" autoFocus value={title} onChange={event => setTitle(event.target.value)}
        onCompositionStart={() => { imeComposingRef.current = true; }}
        onCompositionEnd={() => { imeComposingRef.current = false; }}
        onBlur={() => { if (!imeComposingRef.current) commitTitleRename(); }}
        onKeyDown={event => { if (isIme(event)) return; if (event.key === 'Enter') event.currentTarget.blur();
          if (event.key === 'Escape') { titleDraftRef.current = { ...titleDraftRef.current, editing: false }; titleCanceledRef.current = true; setTitle(database.title); setEditingTitle(false); } }} />
        : <button className="ax-database-title" title={t('重命名数据库', 'Rename database')} onClick={startTitleRename}>{database.title || t('无标题数据库', 'Untitled Database')}</button>}
      <span className="ax-count-badge">{compact || data.items.length === data.allItems.length ? data.allItems.length : data.items.length + '/' + data.allItems.length}</span><span className="ax-header-spacer" />
      {data.saving > 0 && <span className="ax-save-status" role="status">{t('保存中…', 'Saving…')}</span>}
      {compact ? <InlineDatabaseActions database={database} count={data.allItems.length} options={inline}
        readOnly={readOnly} onRename={startTitleRename} onError={onError}
        onCreate={async value => { await create({ title: value }, null); }} /> : !readOnly && <div className="ax-new-split">
        {defaultTemplate ? <button className="ax-primary-button" onClick={() => createFromTemplate(defaultTemplate)}><Plus size={13} />{t('新建', 'New')}</button>
          : <RecordTitlePopover className="ax-primary-button" triggerTitle={t('新建', 'New')} databaseTitle={database.title}
            onCreate={async value => { await create({ title: value }, null); }} onError={onError} />}
        <Popover align="end" className="ax-primary-button ax-new-chevron" title={t('新建方式', 'New Record Options')} label={<ChevronDown size={12} />}>
          {close => <><MenuRow icon={Plus} onClick={() => { createFromTemplate(null); close(); }}>{t('空白记录', 'Blank Record')}</MenuRow>
            {config.templates.length > 0 && <><div className="ax-menu-divider" /><div className="ax-menu-heading">{t('行模板', 'Row Templates')}</div>
              {config.templates.map(template => <MenuRow key={template.id} onClick={() => { createFromTemplate(template); close(); }}><EntityIcon icon={template.icon} size={14} />{template.name}</MenuRow>)}</>}
          </>}
        </Popover></div>}
      {!compact && !readOnly && onDeleteDatabase && <Popover align="end" label={<MoreHorizontal size={16} />} title={t('数据库选项', 'Database Options')}>
        {close => <>{navigation && <>{navigation}<div className="ax-menu-divider" /></>}
          <MenuRow icon={Pencil} onClick={() => { startTitleRename(); close(); }}>{t('重命名', 'Rename')}</MenuRow>
          <MenuRow icon={Trash2} danger onClick={() => { setConfirmDelete(true); close(); }}>{t('删除数据库', 'Delete Database')}</MenuRow></>}
      </Popover>}
    </header>
    <nav className="ax-view-tabs" aria-label={t('数据库视图', 'Database views')}>
      {config.viewTabs.map(tab => { const Icon = viewIcons[tab.viewType] ?? Table2; return <div key={tab.id}
        onContextMenu={event => { if (!readOnly) { event.preventDefault(); event.stopPropagation(); setMenuTab(tab.id); } }}
        className={`ax-view-tab ${current?.id === tab.id ? 'is-selected' : ''}`}>
        <button aria-current={current?.id === tab.id ? 'page' : undefined} onClick={() => {
          if (current?.id === tab.id && !readOnly) {
            setMenuTab(prev => (prev === tab.id ? null : tab.id));
          } else {
            saveConfig(selectView(config, tab.id));
          }
        }}><Icon size={12.5} strokeWidth={current?.id === tab.id ? 2.1 : 1.75} />{tabLabel(tab)}</button>
        <Popover open={menuTab === tab.id} onOpenChange={open => setMenuTab(open ? tab.id : null)}
          disabled={readOnly} label={<ChevronDown size={10} />} title={t('视图选项', 'View Options')} width={230}>{close => <>
          <MenuRow icon={Pencil} onClick={() => { setRenaming(tab); setTabName(tabLabel(tab)); close(); }}>{t('重命名视图', 'Rename View')}</MenuRow>
          <MenuRow icon={Copy} onClick={() => { duplicateView(tab); close(); }}>{t('复制视图', 'Duplicate View')}</MenuRow><div className="ax-menu-divider" />
          {viewTypes.map(type => <MenuRow key={type} icon={viewIcons[type]} selected={tab.viewType === type} onClick={() => {
            const selected = selectView(config, tab.id);
            const defaultNames = new Set(['', 'Table', 'Board', 'List', 'Gallery', 'Calendar', 'Timeline', '表格', '看板', '列表', '画廊', '日历', '时间轴', viewName(tab.viewType), tabLabel(tab)]);
            const nextName = defaultNames.has(tab.name.trim()) ? viewName(type) : tab.name;
            saveConfig({
              ...selected,
              activeViewType: type,
              viewTabs: selected.viewTabs.map(entry => entry.id === tab.id ? { ...entry, viewType: type, name: nextName } : entry),
            });
            close();
          }}>{viewName(type)}</MenuRow>)}
          <div className="ax-menu-divider" /><MenuRow icon={Trash2} danger disabled={config.viewTabs.length < 2}
            onClick={() => { removeView(tab); close(); }}>{t('删除视图', 'Delete View')}</MenuRow>
        </>}</Popover></div>; })}
      {!readOnly && <Popover className="ax-add-view" width={280} title={t('新建自定义数据库视图', 'Create a new custom database view')}
        label={<><Plus size={12} strokeWidth={2.8} />{t('视图', 'View')}</>}
        onOpenChange={open => { if (open) { setNewTabName(''); setNewTabType('timeline'); } }}>
        {close => <form className="ax-control-popover ax-add-view-menu" onSubmit={event => { event.preventDefault(); if (imeComposingRef.current) return; addView(newTabType); close(); }}>
          <strong>{t('新建自定义数据库视图', 'New Saved Database View')}</strong>
          <input autoFocus placeholder={t('视图名称（如 迭代时间轴）', 'View Name (e.g. Sprint Timeline)')}
            aria-label={t('视图名称', 'View Name')} value={newTabName} onChange={event => setNewTabName(event.target.value)}
            onCompositionStart={() => { imeComposingRef.current = true; }}
            onCompositionEnd={() => { imeComposingRef.current = false; }}
            onKeyDown={event => { if (event.key === 'Enter' && isIme(event)) event.preventDefault(); }} />
          <div className="ax-control-line">{t('布局', 'Layout')}<Select value={newTabType} label={t('布局', 'Layout')}
            options={viewTypes.map(value => ({ value, label: viewName(value) }))} onChange={value => setNewTabType(value as ViewType)} /></div>
          <button type="submit" className="ax-primary-button">{t('创建视图', 'Create View')}</button>
        </form>}
      </Popover>}
    </nav>
    {!readOnly && <QueryControls database={database} config={config} query={data.query} onQuery={data.setQuery}
      onConfig={data.onConfig} onDatabase={data.onDatabase} onError={onError} compact={compact} />}
    {(error || data.hasFailedWrite) && <div className="ax-error-banner" role="alert">
      <span>{error || t('部分编辑因冲突或保存失败而保留，请重试或放弃更改。', 'Some edits failed to save. Reload and retry or discard changes.')}</span>
      {data.hasFailedWrite && <>
        <button className="ax-secondary-button" onClick={() => void data.retry().catch(onError)}>{t('重新载入并重试编辑', 'Reload and Retry Edits')}</button>
        <button className="ax-text-button" onClick={() => void data.discardAll().catch(onError)}>{t('放弃更改', 'Discard Changes')}</button>
      </>}
      {!data.hasFailedWrite && <IconButton icon={X} label={t('关闭', 'Dismiss')} onClick={() => setError('')} />}
    </div>}
    <ComputedValuesProvider value={data.result?.computedByItem ?? {}}><div className={`ax-database-content view-${config.activeViewType} ${readOnly ? 'is-readonly' : ''}`} aria-busy={loading}>
      {config.activeViewType === 'table' && <TableView {...props} searching={!!data.appliedQuery.trim()} summaries={data.result?.summaries} allItems={data.allItems} />}
      {config.activeViewType === 'board' && <BoardView {...props} />}
      {config.activeViewType === 'list' && <ListView {...props} searching={!!data.appliedQuery.trim()} />}
      {config.activeViewType === 'gallery' && <GalleryView {...props} searching={!!data.appliedQuery.trim()} />}
      {config.activeViewType === 'calendar' && <CalendarView {...props} />}
      {config.activeViewType === 'timeline' && <TimelineView {...props} />}
    </div></ComputedValuesProvider>
    {!readOnly && editing && <ItemDetail key={editing.id} item={data.allItems.find(item => item.id === editing.id) ?? editing} database={database}
      onSave={async item => { await data.onSave(item); return data.currentItem(item.id); }} onDelete={data.onDelete} onDiscard={data.onDiscardItem} onError={onError} onRetry={data.retry} onClose={() => setEditing(null)} onOpenNote={onOpenNote} />}
    {!readOnly && renaming && <Modal title={t('重命名视图', 'Rename View')} onClose={() => setRenaming(null)} footer={<>
      <button className="ax-secondary-button" onClick={() => setRenaming(null)}>{t('取消', 'Cancel')}</button>
      <button className="ax-primary-button" onClick={() => {
        saveConfig({ ...config, viewTabs: config.viewTabs.map(tab => tab.id === renaming.id ? { ...tab, name: tabName.trim() || viewName(tab.viewType) } : tab) }); setRenaming(null);
      }}><Check size={13} />{t('保存', 'Save')}</button></>}>
      <form onSubmit={event => {
        event.preventDefault();
        if (imeComposingRef.current) return;
        saveConfig({ ...config, viewTabs: config.viewTabs.map(tab => tab.id === renaming.id ? { ...tab, name: tabName.trim() || viewName(tab.viewType) } : tab) });
        setRenaming(null);
      }}><input autoFocus value={tabName} aria-label={t('视图名称', 'View name')} onChange={event => setTabName(event.target.value)}
        onCompositionStart={() => { imeComposingRef.current = true; }}
        onCompositionEnd={() => { imeComposingRef.current = false; }}
        onKeyDown={event => { if (event.key === 'Enter' && isIme(event)) event.preventDefault(); }} /></form>
    </Modal>}
    {!readOnly && confirmDelete && onDeleteDatabase && <Modal title={t('删除数据库？', 'Delete Database?')} onClose={() => setConfirmDelete(false)} footer={<>
      <button data-autofocus className="ax-secondary-button" onClick={() => setConfirmDelete(false)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => { setConfirmDelete(false); onDeleteDatabase(database.id, data.hasFailedWrite); }}>{data.hasFailedWrite ? t('丢弃更改并删除', 'Discard & Delete') : t('删除', 'Delete')}</button></>}>
      <p>{t('此数据库中的所有记录也会被删除。', 'All records in this database will also be deleted.')}</p><strong>{database.title}</strong>
    </Modal>}
  </section>;
}
