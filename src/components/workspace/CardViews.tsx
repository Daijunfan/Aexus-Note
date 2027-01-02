import { useEffect, useMemo, useRef, useState } from 'react';
import { ArrowLeft, ArrowRight, CalendarDays, Check, CircleAlert, CircleArrowRight, CirclePlus, Clock, FileText, Flag, ListChecks, MoreHorizontal, Plus, Trash2, TriangleAlert } from 'lucide-react';
import type { CSSProperties } from 'react';
import type { DatabaseViewProps, KanbanColumn, WorkspaceItem } from './domain';
import { newId, priorityColors, propertyText, swatches } from './domain';
import { priorityName, stageName } from './query';
import { formatCardDate, formatDueDate, startOfDay } from './dates';
import { IconButton, MenuRow, Modal, Popover, t } from './ui';
import { GroupHeader } from './TableView';
import { ComputedCell } from './ComputedCell';
import { DeferredField } from './DeferredField';

import './cardParity.css';

function CardProperties({ database, item, gallery }: {
  database: DatabaseViewProps['database']; item: WorkspaceItem; gallery: boolean;
}) {
  const pills: { id: string; text: string; color?: string }[] = [];
  for (const schema of database.properties) {
    const value = item.propertyValues[schema.id];
    if (!schema.isVisibleInCard || !value) continue;
    const id = schema.id;
    if (schema.type === 'select' || schema.type === 'multiSelect') {
      const ids = value.multiSelect?._0 ?? [value.select?._0];
      const options = gallery ? schema.options.filter(option => ids.includes(option.id))
        : ids.slice(0, 3).map(key => schema.options.find(option => option.id === key));
      for (const option of options) if (option) pills.push({ id: id + '-' + option.id, text: option.label, color: option.colorHex });
    } else if (schema.type === 'checkbox') {
      const checked = value.checkbox?._0;
      if (checked || gallery) pills.push({ id, text: (checked ? '✓ ' : '□ ') + schema.name,
        color: checked ? gallery ? 'var(--ws-accent)' : 'var(--ws-success)' : undefined });
    } else {
      const date = value.date?._0;
      const text = date == null ? propertyText(value, schema).trim() : (gallery ? formatCardDate : formatDueDate)(date);
      if (!text) continue;
      if (!gallery && schema.type === 'text') pills.push({ id, text });
      else if (!gallery && schema.type === 'url') pills.push({ id, text: schema.name, color: 'var(--ws-accent)' });
      else pills.push({ id, text: schema.name + (gallery ? t('：', ': ') : ': ') + text });
    }
  }
  return <>{(gallery ? pills : pills.slice(0, 4)).map(pill => <span className={'ax-property-chip' + (pill.color ? ' tinted' : '')}
    style={{ color: pill.color }} key={pill.id}>{pill.text}</span>)}</>;
}

const groupMime = 'application/x-aexus-workspace-group';

// A card may belong to several groups. A drop moves only the membership
// represented by the dragged card and leaves unrelated options and tags alone.
function moveToGroup(props: DatabaseViewProps, item: WorkspaceItem, source: string, target: string, defaults: Partial<WorkspaceItem>) {
  if (source === target) return;
  const propertyValues = { ...item.propertyValues, ...defaults.propertyValues };
  const next = { ...item, ...defaults, propertyValues };
  if ('dueDate' in defaults) {
    if (defaults.dueDate != null && item.hasTime && item.dueDate != null) {
      const previous = new Date(item.dueDate * 1000);
      const targetDate = new Date(defaults.dueDate * 1000);
      targetDate.setHours(previous.getHours(), previous.getMinutes(), previous.getSeconds(), 0);
      next.dueDate = +targetDate / 1000;
      next.hasTime = true;
    } else if (defaults.dueDate === null) {
      next.hasTime = false;
    }
  }
  if (target.startsWith('tag:')) {
    const kept = item.tags.filter(tag => 'tag:' + tag !== source);
    next.tags = [...new Set([...kept, ...(defaults.tags ?? [])])];
  }
  const field = props.config.groupBy.field;
  if (field.startsWith('prop:')) {
    const id = field.slice(5);
    const schema = props.database.properties.find(value => value.id === id);
    if (schema?.type === 'multiSelect') {
      const kept = (item.propertyValues[id]?.multiSelect?._0 ?? []).filter(key => field + ':' + key !== source);
      const added = defaults.propertyValues?.[id]?.multiSelect?._0 ?? [];
      const options = [...new Set([...kept, ...added])];
      if (options.length) propertyValues[id] = { multiSelect: { _0: options } };
      else delete propertyValues[id];
    } else if (schema?.type === 'select' && target === field + ':_empty') delete propertyValues[id];
  }
  void props.onSave(next).catch(props.onError);
}

export function ItemCard({ item, props, gallery = false, advanced = false, group }: {
  item: WorkspaceItem; props: DatabaseViewProps; gallery?: boolean; advanced?: boolean; group?: import('./domain').WorkspaceItemGroup;
}) {
  const { database, readOnly = false, onOpen, onSave, onDelete, onMove, onError, config } = props;
  const [menuOpen, setMenuOpen] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const stage = database.columns.find(column => column.id === item.columnId);
  const color = item.coverColorHex || stage?.colorHex || database.colorHex;
  const complete = item.subtasks.filter(value => value.isCompleted).length;
  const overdue = item.dueDate != null && !item.isCompleted && item.dueDate < (item.hasTime ? Date.now() / 1000 : startOfDay());
  const toggle = () => { if (!readOnly) void onSave({ ...item, isCompleted: !item.isCompleted }).catch(onError); };
  const toggleFlag = () => { if (!readOnly) void onSave({ ...item, isFlagged: !item.isFlagged }).catch(onError); };
  const linkedNote = item.linkedNoteId;
  const DateIcon = gallery && overdue ? CircleAlert : !gallery && item.hasTime ? Clock : CalendarDays;
  const priorityBadge = item.priority > 0 && <span className="ax-badge ax-card-priority" style={{ color: priorityColors[item.priority] }}>
    {'!'.repeat(item.priority)}{gallery && ' ' + priorityName(item.priority)}
  </span>;
  return <article className={`ax-item-card ${gallery ? 'is-gallery' : ''} ${advanced ? 'is-advanced' : ''} ${item.isCompleted ? 'is-completed' : ''}`}
    style={{ '--card-tint': color } as CSSProperties} tabIndex={0} role="button" aria-label={item.title}
    onClick={() => { if (!readOnly) onOpen(item); }} onContextMenu={event => { if (readOnly) return; event.preventDefault(); event.stopPropagation(); setMenuOpen(true); }} onKeyDown={event => {
      if (readOnly || event.nativeEvent.isComposing || event.keyCode === 229 || event.target !== event.currentTarget) return;
      if (event.key === 'Enter') { event.preventDefault(); onOpen(item); }
      if (event.key === ' ') { event.preventDefault(); toggle(); }
      if (event.key === 'ContextMenu' || (event.shiftKey && event.key === 'F10')) { event.preventDefault(); setMenuOpen(true); }
    }}
    draggable={!gallery && !readOnly} onDragStart={event => {
      if (readOnly) return;
      event.dataTransfer.setData('application/x-aexus-workspace-item', item.id);
      event.dataTransfer.setData('text/plain', item.id);
      if (group) event.dataTransfer.setData(groupMime, group.key);
      event.dataTransfer.effectAllowed = 'move';
    }}
    onDragOver={event => {
      if (gallery || readOnly || (group && group.assignable === false) || !event.dataTransfer.types.includes('application/x-aexus-workspace-item')) return;
      event.preventDefault();
      const rect = event.currentTarget.getBoundingClientRect();
      event.currentTarget.classList.add('is-drop-target');
      event.currentTarget.classList.toggle('drop-after', !group && event.clientY > rect.top + rect.height * .55);
    }}
    onDragLeave={event => {
      if (!event.currentTarget.contains(event.relatedTarget as Node | null)) event.currentTarget.classList.remove('is-drop-target', 'drop-after');
    }}
    onDrop={event => {
      const after = event.currentTarget.classList.contains('drop-after');
      event.currentTarget.classList.remove('is-drop-target', 'drop-after');
      if (gallery || readOnly || (group && group.assignable === false)) return;
      const id = event.dataTransfer.getData('application/x-aexus-workspace-item');
      if (!id) return;
      event.preventDefault(); event.stopPropagation();
      event.currentTarget.closest('.ax-board-column')?.classList.remove('is-drop-target');
      if (id === item.id) return;
      const dragged = props.items.find(value => value.id === id);
      if (!dragged) return;
      if (group) moveToGroup(props, dragged, event.dataTransfer.getData(groupMime), group.key, group.defaults ?? {});
      else void onMove(id, item.columnId, item.id, after).catch(onError);
    }}>
    {(gallery || item.coverColorHex) && <div className={'ax-card-cover' + (item.coverColorHex ? ' explicit' : '')}>
      {gallery && !advanced && item.isFlagged && <span><Flag size={10} fill="currentColor" />{t('已标旗', 'Flagged')}</span>}
    </div>}
    <div className="ax-card-content">
      <div className="ax-card-title">
        <button type="button" disabled={readOnly} className="ax-completion" role="checkbox" aria-checked={item.isCompleted}
          aria-label={item.isCompleted ? t('标记为未完成', 'Mark as incomplete') : t('标记为已完成', 'Mark as completed')}
          onClick={event => { event.stopPropagation(); toggle(); }}>
          {item.isCompleted && <Check size={gallery ? 11 : 10} strokeWidth={3.3} />}
        </button>
        <strong>{item.title || t('无标题', 'Untitled')}</strong>
        {!readOnly && <div className={'ax-card-menu' + (menuOpen ? ' is-open' : '')} onClick={event => event.stopPropagation()}>
          {!gallery && <button type="button" aria-label={t('标旗卡片', 'Flag card')} aria-pressed={item.isFlagged}
            className={item.isFlagged ? 'is-flagged' : ''} onClick={toggleFlag}>
            <Flag size={12} fill={item.isFlagged ? 'currentColor' : 'none'} />
          </button>}
          <Popover open={menuOpen} onOpenChange={setMenuOpen} width={220} title={t('记录操作', 'Record Actions')}
            label={gallery ? <MoreHorizontal size={14} /> : <CircleArrowRight size={13} />}>
            {close => <>
              <MenuRow onClick={() => { close(); onOpen(item); }}>{t('打开详情', 'Open Details')}</MenuRow>
              <MenuRow onClick={() => { close(); toggle(); }}>{item.isCompleted ? t('标记为未完成', 'Mark Incomplete') : t('标记为已完成', 'Mark Completed')}</MenuRow>
              <MenuRow icon={Flag} selected={item.isFlagged} onClick={() => { close(); toggleFlag(); }}>{t('标旗', 'Flag')}</MenuRow>
              <div className="ax-menu-divider" />
              {database.columns.map(column => <MenuRow key={column.id} selected={column.id === item.columnId}
                onClick={() => { close(); void onMove(item.id, column.id).catch(onError); }}>
                <i className="ax-color-dot" style={{ background: column.colorHex }} />{stageName(column.name)}
              </MenuRow>)}
              {!gallery && <Popover label={t('优先级', 'Priority')} width={152}>
                {end => priorityColors.map((tint, level) => <MenuRow key={level} selected={level === item.priority}
                  onClick={() => { end(); close(); void onSave({ ...item, priority: level }).catch(onError); }}>
                  <i className="ax-color-dot" style={{ background: tint }} />{priorityName(level)}
                </MenuRow>)}
              </Popover>}
              {linkedNote && props.onOpenNote && <MenuRow icon={FileText} onClick={() => { close(); props.onOpenNote?.(linkedNote); }}>
                {t('打开关联笔记', 'Open Linked Note')}
              </MenuRow>}
              <div className="ax-menu-divider" /><MenuRow danger icon={Trash2} onClick={() => { close(); setConfirmDelete(true); }}>{t('删除卡片', 'Delete Card')}</MenuRow>
            </>}
          </Popover>
        </div>}
      </div>
      {gallery && item.notes.trim() && <p className="ax-card-notes">{item.notes.trim()}</p>}
      {gallery && <div className="ax-card-badges">
        {stage && <span className="ax-badge" style={{ color: stage.colorHex }}>
          <i />{stageName(stage.name)}
        </span>}
        {advanced && item.isFlagged && <span className="ax-badge" style={{ color: '#FF9500' }}>
          <Flag size={9} fill="currentColor" />{t('已标旗', 'Flagged')}
        </span>}
        {priorityBadge}
      </div>}
      <div className="ax-card-chips">
        <CardProperties database={database} item={item} gallery={gallery} />
        {config.formulas.filter(value => value.isVisibleInCard).slice(0, 2).map(formula => <span className="ax-property-chip" key={formula.id}>
          {formula.name}: <ComputedCell fieldKey={'formula:' + formula.id} item={item} expression={formula.expression} format={formula.format} revision={config.updatedAt} />
        </span>)}
      </div>
      {!gallery && item.tags.length > 0 && <div className="ax-card-chips">{item.tags.slice(0, 3).map(tag => <span key={tag} className="ax-property-chip">#{tag}</span>)}</div>}
      {item.subtasks.length > 0 &&
        <div className="ax-card-progress" style={complete === item.subtasks.length ? { color: 'var(--ws-success)' } : undefined}>
          <ListChecks size={11} /><small>{complete}/{item.subtasks.length}{gallery && t(' 项子任务', ' subtasks')}</small>
          <progress value={complete} max={item.subtasks.length} />
        </div>}
      <div className="ax-card-footer">
        {!gallery && priorityBadge}
        {item.dueDate != null && <span className={overdue ? 'is-danger' : ''}>
          <DateIcon size={10} />{(gallery ? formatCardDate : formatDueDate)(item.dueDate, item.hasTime)}
        </span>}
        {linkedNote && <button type="button" className="ax-card-note" onClick={event => {
          event.stopPropagation(); if (props.onOpenNote) props.onOpenNote(linkedNote); else onOpen(item);
        }}><FileText size={10} />{t('笔记', 'Note')}</button>}
        {gallery && item.tags[0] && <small>#{item.tags[0]}</small>}
      </div>
    </div>
    {confirmDelete && <Modal title={t('删除这张卡片？', 'Delete this card?')} onClose={() => setConfirmDelete(false)} footer={<>
      <button data-autofocus className="ax-secondary-button" onClick={() => setConfirmDelete(false)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => { setConfirmDelete(false); void onDelete(item.id).catch(onError); }}>{t('删除', 'Delete')}</button></>}>
      <p>{item.title || t('无标题', 'Untitled')}</p>
    </Modal>}
  </article>;
}
function NewCard({ props, columnId, gallery = false, defaults }: { props: DatabaseViewProps; columnId?: string; gallery?: boolean; defaults?: Partial<WorkspaceItem> }) {
  const [adding, setAdding] = useState(false), [title, setTitle] = useState(''), [busy, setBusy] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  const create = async () => {
    if (!title.trim() || busy) return;
    setBusy(true);
    try {
      const added = await props.onCreate({ ...defaults, title: title.trim(), ...(columnId ? { columnId } : {}) });
      if (!added) return;
      setTitle(''); if (gallery) setAdding(false); else input.current?.focus();
    }
    catch (error) { props.onError(error); } finally { setBusy(false); }
  };
  return adding ? <form className={`ax-new-card-form ${gallery ? 'is-gallery' : ''}`} onSubmit={event => { event.preventDefault(); void create(); }}>
    {gallery && <strong>{t('新建卡片', 'New Card')}</strong>}
    <input ref={input} autoFocus readOnly={busy} value={title} placeholder={t('卡片标题…', 'Card title…')} onChange={event => setTitle(event.target.value)}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229) {
          if (event.key === 'Enter') event.preventDefault();
          return;
        }
        if (event.key === 'Escape') { event.stopPropagation(); setAdding(false); setTitle(''); }
      }} />
    <div className="ax-control-line"><button className="ax-primary-button" disabled={!title.trim() || busy}>{t('添加卡片', 'Add Card')}</button>
      <button type="button" className="ax-text-button" onClick={() => { setTitle(''); setAdding(false); }}>{t('取消', 'Cancel')}</button></div>
  </form> : <button className={`ax-new-card ${gallery ? 'is-gallery' : ''}`} onClick={() => setAdding(true)}>{gallery ? <><CirclePlus size={24} strokeWidth={1.4} />{t('新建卡片', 'New Card')}</> : <><Plus size={13} />{t('添加卡片', 'Add card')}</>}</button>;
}
function ColumnEditor({ column, props, index, count }: { column: KanbanColumn; props: DatabaseViewProps; index: number; count: number }) {
  const [name, setName] = useState(column.name);
  useEffect(() => { setName(column.name); }, [column.name]);
  const save = (next: KanbanColumn) => props.onDatabase({ ...props.database, columns: props.database.columns.map(value => value.id === next.id ? next : value) });
  const reorder = (delta: number) => {
    const ordered = [...props.database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
    const target = index + delta; if (target < 0 || target >= ordered.length) return;
    [ordered[index], ordered[target]] = [ordered[target], ordered[index]];
    void props.onDatabase({ ...props.database, columns: ordered.map((value, sortOrder) => ({ ...value, sortOrder })) }).catch(props.onError);
  };
  const [confirmRemove, setConfirmRemove] = useState(false);
  const remove = async () => {
    const target = props.database.columns.find(value => value.id !== column.id);
    if (!target) return;
    try {
      if (props.onDeleteColumn) {
        await props.onDeleteColumn(column.id, target.id);
      } else {
        await props.onDatabase({ ...props.database, columns: props.database.columns.filter(value => value.id !== column.id) });
      }
    } catch (error) { props.onError(error); }
  };
  return <><Popover title={t('编辑阶段', 'Edit Stage')} label={<MoreHorizontal size={14} />} align="end" width={244}>
    {close => <div className="ax-control-popover"><form className="ax-control-line" onSubmit={event => { event.preventDefault(); if (name.trim()) void save({ ...column, name: name.trim() }).then(close).catch(props.onError); }}>
      <input value={name} onChange={event => setName(event.target.value)} aria-label={t('阶段名称', 'Stage Name')}
        onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }} /><button className="ax-text-button">{t('保存', 'Save')}</button></form>
      <div className="ax-swatch-row">{swatches.map(color => <button key={color} style={{ background: color }} className={color === column.colorHex ? 'is-selected' : ''}
        aria-label={color} onClick={() => void save({ ...column, colorHex: color }).catch(props.onError)} />)}</div>
      <label className="ax-check-line"><input type="checkbox" checked={column.isCompletedStage} onChange={event => void save({ ...column, isCompletedStage: event.target.checked }).catch(props.onError)} />{t('已完成阶段', 'Completed Stage')}</label>
      <label className="ax-check-line"><input type="checkbox" checked={column.isDefaultNewItemStage} onChange={event => {
        const checked = event.target.checked;
        void props.onDatabase({ ...props.database, columns: props.database.columns.map(value => ({ ...value, isDefaultNewItemStage: value.id === column.id ? checked : false })) }).catch(props.onError);
      }} />{t('默认新建阶段', 'Default New Stage')}</label>
      <label className="ax-field">{t('在制任务上限', 'Work in Progress Limit')}<DeferredField type="number" min={1} value={String(column.wipLimit ?? '')}
        onCommit={value => {
          const wipLimit = value ? Math.max(1, Math.trunc(Number(value))) : null;
          if (wipLimit === null || Number.isSafeInteger(wipLimit)) void save({ ...column, wipLimit }).catch(props.onError);
        }} /></label>
      <div className="ax-control-line"><IconButton icon={ArrowLeft} label={t('向左移动', 'Move Left')} disabled={index === 0} onClick={() => reorder(-1)} />
        <IconButton icon={ArrowRight} label={t('向右移动', 'Move Right')} disabled={index === count - 1} onClick={() => reorder(1)} />
        <button className="ax-text-button is-danger" disabled={count <= 1} onClick={() => { close(); setConfirmRemove(true); }}>{t('删除阶段', 'Delete Stage')}</button></div>
    </div>}
  </Popover>
  {confirmRemove && <Modal title={t('删除这个阶段？', 'Delete this stage?')} onClose={() => setConfirmRemove(false)} footer={<>
    <button data-autofocus className="ax-secondary-button" onClick={() => setConfirmRemove(false)}>{t('取消', 'Cancel')}</button>
    <button className="ax-danger-button" onClick={() => { setConfirmRemove(false); void remove(); }}>{t('删除阶段', 'Delete Stage')}</button></>}>
    <p>{t('该阶段下的记录将迁移至其他阶段。', 'Records in this stage will be moved to another stage.')}</p>
    <strong>{stageName(column.name)}</strong>
  </Modal>}</>;
}
export function BoardView(props: DatabaseViewProps) {
  const readOnly = !!props.readOnly;
  const [adding, setAdding] = useState(false), [name, setName] = useState(''), [color, setColor] = useState('#007AFF'), [completed, setCompleted] = useState(false);
  const columns = [...props.database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
  const byColumn = useMemo(() => {
    const result = new Map<string, WorkspaceItem[]>();
    for (const item of props.items) {
      const bucket = result.get(item.columnId);
      if (bucket) bucket.push(item);
      else result.set(item.columnId, [item]);
    }
    return result;
  }, [props.items]);
  const clearDropTargets = (board: HTMLElement) => {
    board.querySelectorAll('.is-drop-target,.drop-after').forEach(node => node.classList.remove('is-drop-target', 'drop-after'));
  };
  if (props.config.groupBy.field !== 'none' && props.config.groupBy.field !== 'status') {
    const groups = props.groups ?? [];
    return <div className={`ax-board ${props.compact ? 'is-compact' : ''}`} onDragEnd={event => clearDropTargets(event.currentTarget)}>{groups.map(group => {
      const canAssign = group.assignable !== false;
      return <section className="ax-board-column" key={group.key}
      onDragOver={event => { if (!readOnly && canAssign && event.dataTransfer.types.includes('application/x-aexus-workspace-item')) { event.preventDefault(); event.currentTarget.classList.add('is-drop-target'); } }}
      onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node | null)) event.currentTarget.classList.remove('is-drop-target'); }}
      onDrop={event => {
        event.currentTarget.classList.remove('is-drop-target');
        if (readOnly || !canAssign) return;
        const id = event.dataTransfer.getData('application/x-aexus-workspace-item');
        const item = props.items.find(value => value.id === id);
        if (!item) return;
        event.preventDefault();
        moveToGroup(props, item, event.dataTransfer.getData(groupMime), group.key, group.defaults ?? {});
      }}>
      <GroupHeader group={group} config={props.config} onConfig={props.onConfig} onError={props.onError} />
      {!group.collapsed && <><div className="ax-board-cards">{group.items.map(item => <ItemCard key={item.id} item={item} props={props} advanced group={group} />)}</div>
        {!readOnly && canAssign && <NewCard props={props} defaults={group.defaults} />}</>}
    </section>;
    })}</div>;
  }
  return <div className={`ax-board ${props.compact ? 'is-compact' : ''}`} onDragEnd={event => clearDropTargets(event.currentTarget)}>{columns.map((column, index) => {
    const items = byColumn.get(column.id) ?? [], overLimit = column.wipLimit != null && items.length > column.wipLimit;
    return <section key={column.id} className={`ax-board-column ${overLimit ? 'is-over-limit' : ''}`}
      onDragOver={event => { if (!readOnly && event.dataTransfer.types.includes('application/x-aexus-workspace-item')) { event.preventDefault(); event.currentTarget.classList.add('is-drop-target'); } }}
      onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node | null)) event.currentTarget.classList.remove('is-drop-target'); }}
      onDrop={event => {
        event.currentTarget.classList.remove('is-drop-target');
        if (readOnly) return;
        const id = event.dataTransfer.getData('application/x-aexus-workspace-item');
        if (!id || !props.items.some(item => item.id === id)) return;
        event.preventDefault(); void props.onMove(id, column.id).catch(props.onError);
      }}>
      <header><i className="ax-color-dot" style={{ background: column.colorHex }} /><strong>{stageName(column.name)}</strong>
        <span className="ax-count-badge">{overLimit && <TriangleAlert size={10} />}{column.wipLimit == null ? items.length : `${items.length}/${column.wipLimit}`}</span>
        {column.isCompletedStage && <span className="ax-stage-done"><Check size={10} strokeWidth={3} />{t('完成', 'Done')}</span>}
        {!readOnly && <ColumnEditor column={column} props={props} index={index} count={columns.length} />}</header>
      <div className="ax-board-cards">{items.length ? items.map(item => <ItemCard key={item.id} item={item} props={props} />) : <div className="ax-board-empty">{t('暂无卡片', 'No cards')}</div>}</div>
      {!readOnly && <NewCard props={props} columnId={column.id} />}
    </section>;
  })}
    {!readOnly && (adding ? <form className="ax-new-column-form" onSubmit={event => { event.preventDefault(); if (!name.trim()) return;
      void props.onDatabase({ ...props.database, columns: [...columns, { id: newId(), name: name.trim(), colorHex: color, sortOrder: columns.length, isCompletedStage: completed, isDefaultNewItemStage: false }] })
        .then(() => { setName(''); setAdding(false); }).catch(props.onError);
    }}><strong>{t('新建列', 'New Column')}</strong><input autoFocus value={name} onChange={event => setName(event.target.value)} placeholder={t('列名称…', 'Column name…')}
        onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }} />
      <div className="ax-swatch-row">{swatches.slice(0, 7).map(value => <button type="button" key={value} className={value === color ? 'is-selected' : ''} style={{ background: value }} aria-label={value} onClick={() => setColor(value)} />)}</div>
      <label className="ax-check-line"><input type="checkbox" checked={completed} onChange={event => setCompleted(event.target.checked)} />{t('设为已完成阶段', 'Completed stage')}</label>
      <div className="ax-control-line"><button className="ax-primary-button" disabled={!name.trim()}>{t('添加列', 'Add Column')}</button><button type="button" className="ax-text-button" onClick={() => setAdding(false)}>{t('取消', 'Cancel')}</button></div>
    </form> : <button className="ax-add-column" onClick={() => setAdding(true)}><Plus size={13} />{t('添加列', 'Add Column')}</button>)}
  </div>;
}
export function GalleryView(props: DatabaseViewProps & { searching?: boolean }) {
  const { config, items, readOnly = false } = props;
  const grid = useRef<HTMLDivElement>(null);
  const advanced = props.searching || config.groupBy.field !== 'none' || config.filterGroup.rules.length > 0 || config.filterGroup.subgroups.length > 0
    || config.sortRules.length > 0 || config.formulas.length > 0 || config.relations.length > 0 || config.rollups.length > 0;
  const groups = props.groups ?? [];
  return <div ref={grid} className={`ax-gallery ${props.compact ? 'is-compact' : ''} ${advanced ? 'is-advanced' : ''}`}>
    {!props.compact && !advanced && <div className="ax-gallery-count">{items.length} {t('张卡片', items.length === 1 ? 'card' : 'cards')}
      {!readOnly && <button type="button" onClick={() => {
        grid.current?.querySelector<HTMLButtonElement>('.ax-new-card')?.click();
        requestAnimationFrame(() => grid.current?.querySelector<HTMLInputElement>('.ax-new-card-form input')?.focus());
      }}><Plus size={12} />{t('新建卡片', 'New Card')}</button>}
    </div>}
    {groups.map(group => <section key={group.key}>{config.groupBy.field !== 'none' && <GroupHeader group={group} config={config} onConfig={props.onConfig} onError={props.onError} />}
      {!group.collapsed && <div className="ax-gallery-grid">{group.items.map(item => <ItemCard key={item.id} item={item} props={props} gallery advanced={advanced} />)}
        {!advanced && !readOnly && <NewCard props={props} gallery />}</div>}</section>)}
    {!items.length && advanced && !readOnly && <button className="ax-secondary-button" onClick={() => void props.onCreate({ title: t('无标题', 'Untitled') }).catch(props.onError)}><Plus size={14} />{t('新建记录', 'New Record')}</button>}
  </div>;
}
