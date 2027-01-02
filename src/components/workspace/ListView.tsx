import { useEffect, useRef, useState } from 'react';
import { Check, CheckCircle2, ChevronDown, ChevronRight, Circle, FileText, Flag, Info, ListChecks, Plus, Trash2, X } from 'lucide-react';
import type { CSSProperties, KeyboardEvent } from 'react';
import { registerWorkspaceFlush } from '../../store';
import type { DatabaseViewProps, WorkspaceItem } from './domain';
import { isTextTarget, newId, priorityColors } from './domain';
import { ListDate, ListQuickAdd, StagePicker } from './ListQuickAdd';
import { ComputedCell } from './ComputedCell';
import { formatDueDate, startOfDay } from './dates';
import { stageName } from './query';
import { IconButton, Modal, t } from './ui';
import { GroupCreator, GroupHeader } from './TableView';
import './listParity.css';

export function ListView(props: DatabaseViewProps & { searching?: boolean }) {
  const { database, items, config, readOnly = false, onSave, onCreate, onOpen, onDelete, onError } = props;
  const columns = [...database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
  const tint = database.colorHex.toUpperCase() === '#007AFF' ? 'var(--ws-accent)' : database.colorHex;
  const [selected, setSelected] = useState<string | null>(null), [editing, setEditing] = useState<string | null>(null);
  const [pendingDelete, setPendingDelete] = useState<WorkspaceItem | null>(null);
  const editTitle = useRef('');
  const editComposingRef = useRef(false);
  const [completedOpen, setCompletedOpen] = useState(true), [expanded, setExpanded] = useState<string[]>([]);
  const root = useRef<HTMLDivElement>(null);
  const editSession = useRef<string | null>(null);
  const advanced = props.searching || config.groupBy.field !== 'none' || config.filterGroup.rules.length > 0 || config.filterGroup.subgroups.length > 0
    || config.sortRules.length > 0 || config.formulas.length > 0 || config.relations.length > 0 || config.rollups.length > 0;
  const commitEdit = () => {
    const id = editSession.current; if (!id) return; editSession.current = null;
    const item = items.find(value => value.id === id), next = editTitle.current.trim();
    setEditing(null);
    if (item && next && next !== item.title) void onSave({ ...item, title: next }).catch(onError);
  };
  const commitEditRef = useRef(commitEdit);
  commitEditRef.current = commitEdit;
  useEffect(() => {
    if (!editing || readOnly) return;
    return registerWorkspaceFlush(() => { if (!editComposingRef.current) commitEditRef.current(); }, { priority: -5 });
  }, [editing, readOnly]);
  const beginEdit = (item: WorkspaceItem) => { if (editing && editing !== item.id) commitEdit(); setSelected(item.id); editTitle.current = item.title; editSession.current = item.id; setEditing(item.id); };
  const groups = props.groups ?? [];
  const visible = advanced ? groups.filter(group => !group.collapsed).flatMap(group => group.items)
    : [...items.filter(item => !item.isCompleted), ...(completedOpen ? items.filter(item => item.isCompleted) : [])];
  const keyboard = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.nativeEvent.isComposing || event.keyCode === 229 || event.metaKey || event.ctrlKey || event.altKey || isTextTarget(event.target)) return;
    if (event.target instanceof Element && event.target.closest('button, [role="dialog"]')) return;
    const current = visible.findIndex(item => item.id === selected), item = visible[current];
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault(); const delta = event.key === 'ArrowDown' ? 1 : -1;
      const next = visible[current < 0 ? delta > 0 ? 0 : visible.length - 1 : Math.min(visible.length - 1, Math.max(0, current + delta))];
      if (next) { setSelected(next.id); root.current?.querySelector<HTMLElement>('[data-item-id="' + CSS.escape(next.id) + '"]')?.scrollIntoView({ block: 'nearest' }); }
    } else if (!readOnly && event.key === ' ' && item) { event.preventDefault(); void onSave({ ...item, isCompleted: !item.isCompleted }).catch(onError); }
    else if (!readOnly && event.key === 'Enter' && item) { event.preventDefault(); if (props.compact || advanced) onOpen(item); else beginEdit(item); }
    else if (!readOnly && (event.key === 'Backspace' || event.key === 'Delete') && item) { event.preventDefault(); setPendingDelete(item); }
    else if (event.key === 'Escape') { event.preventDefault(); setSelected(null); }
  };
  const renderRow = (item: WorkspaceItem) => {
    const column = columns.find(value => value.id === item.columnId);
    const showColumn = column && columns.length > 1 && !(column.isCompletedStage && item.isCompleted);
    const linkedNote = item.linkedNoteId;
    const overdue = item.dueDate != null && !item.isCompleted && item.dueDate < (item.hasTime ? Date.now() / 1000 : startOfDay());
    const open = expanded.includes(item.id);
    const draggable = !readOnly && !props.compact && !item.isCompleted && !config.sortRules.length && !editing
      && (config.groupBy.field === 'none' || config.groupBy.field === 'status');
    return <div key={item.id} data-item-id={item.id} className={`ax-list-item ${!props.compact && selected === item.id ? 'is-selected' : ''} ${item.isCompleted ? 'is-completed' : ''} ${advanced ? 'is-grouped' : ''}`}
      onClick={() => { setSelected(item.id); root.current?.focus({ preventScroll: true }); }}
      draggable={draggable}
      onDragEnd={event => event.currentTarget.classList.remove('is-dragging')}
      onDragStart={event => { event.currentTarget.classList.add('is-dragging'); event.dataTransfer.setData('application/x-aexus-workspace-item', item.id); event.dataTransfer.effectAllowed = 'move'; }}
      onDragOver={event => { if (draggable && event.dataTransfer.types.includes('application/x-aexus-workspace-item')) { event.preventDefault(); event.currentTarget.classList.add('is-drop-target'); } }}
      onDragLeave={event => event.currentTarget.classList.remove('is-drop-target')}
      onDrop={event => {
        event.currentTarget.classList.remove('is-drop-target'); const id = event.dataTransfer.getData('application/x-aexus-workspace-item');
        if (!draggable || !id || id === item.id || !items.some(value => !value.isCompleted && value.id === id)) return;
        event.preventDefault(); void props.onMove(id, config.groupBy.field === 'status' ? item.columnId : null, item.id).catch(onError);
      }}>
      <div className="ax-list-main"><button type="button" disabled={readOnly} className={'ax-completion' + (item.priority === 3 ? ' is-urgent' : '')}
        role="checkbox" aria-checked={item.isCompleted} aria-label={item.isCompleted ? t('标记为未完成', 'Mark incomplete') : t('标记为已完成', 'Mark complete')}
        onClick={event => { event.stopPropagation(); if (!readOnly) void onSave({ ...item, isCompleted: !item.isCompleted }).catch(onError); }}>{item.isCompleted && <Check size={props.compact ? 11 : 12} strokeWidth={3.3} />}</button>
        <div className="ax-list-copy"><div className="ax-list-title">
          {!advanced && item.priority > 0 && <span style={{ color: priorityColors[item.priority] }}>{'!'.repeat(item.priority)}</span>}
          {!readOnly && editing === item.id ? <input autoFocus defaultValue={editTitle.current} onChange={event => { editTitle.current = event.currentTarget.value; }}
            onCompositionStart={event => { editComposingRef.current = true; event.currentTarget.dataset.imeComposing = '1'; }}
            onCompositionEnd={event => { editComposingRef.current = false; delete event.currentTarget.dataset.imeComposing; }}
            onBlur={event => { if (!editComposingRef.current && !event.currentTarget.dataset.imeComposing) commitEdit(); }}
            onClick={event => event.stopPropagation()} onKeyDown={event => {
              if (event.currentTarget.dataset.imeComposing || event.nativeEvent.isComposing || event.keyCode === 229) return;
              if (event.key === 'Enter') { event.preventDefault(); commitEdit(); root.current?.focus(); }
              if (event.key === 'Escape') { event.preventDefault(); editSession.current = null; setEditing(null); root.current?.focus(); }
            }} /> : <button disabled={readOnly} onClick={event => { event.stopPropagation(); if (readOnly) return; if (advanced || props.compact) onOpen(item);
              else if (selected === item.id) beginEdit(item);
              else { setSelected(item.id); root.current?.focus({ preventScroll: true }); } }}>{item.title || t('无标题', 'Untitled')}</button>}
        </div>{!advanced && !props.compact && item.notes.trim() && <p className="ax-list-notes">{item.notes}</p>}
          <div className="ax-list-meta" onClick={event => event.stopPropagation()}>
            {advanced && config.formulas.filter(value => value.isVisibleInCard).slice(0, 2).map(formula => <span className="ax-property-chip" key={formula.id}>
              {formula.name}: <ComputedCell fieldKey={'formula:' + formula.id} item={item} expression={formula.expression} format={formula.format} revision={config.updatedAt} />
            </span>)}
            {advanced && column && <span className="ax-list-stage-chip" style={{ color: column.colorHex }}>{stageName(column.name)}</span>}
            {item.dueDate != null && <span className={overdue ? 'is-danger' : ''}>{advanced || readOnly ? formatDueDate(item.dueDate, item.hasTime)
              : <ListDate value={item.dueDate} hasTime={item.hasTime} onChange={(date, time) => void onSave({ ...item, dueDate: date, hasTime: time }).catch(onError)} />}</span>}
            {!advanced && item.subtasks.length > 0 && <button type="button" className="ax-subtask-pill" aria-expanded={open}
              onClick={() => setExpanded(open ? expanded.filter(id => id !== item.id) : [...expanded, item.id])}>
              <ListChecks size={12} />{item.subtasks.filter(value => value.isCompleted).length}/{item.subtasks.length}<ChevronDown size={10} /></button>}
            {!advanced && showColumn && column && (readOnly
              ? <span className="ax-list-stage-chip" style={{ color: column.colorHex }}>{stageName(column.name)}</span>
              : <StagePicker current={column} columns={columns} onChange={id => void props.onMove(item.id, id).catch(onError)} />)}
            {linkedNote && props.onOpenNote && <button type="button" className="ax-list-note" onClick={() => props.onOpenNote?.(linkedNote)}>
              <FileText size={11} />{t('笔记', 'Note')}</button>}
            {!props.compact && item.tags.slice(0, 3).map(tag => <span key={tag} className="ax-tag">#{tag}</span>)}
          </div>
        </div>{!readOnly && <div className="ax-list-actions" onClick={event => event.stopPropagation()}>
          <IconButton icon={Flag} label={t('标旗', 'Flag')} active={item.isFlagged} className={item.isFlagged ? 'is-flagged' : ''} onClick={() => void onSave({ ...item, isFlagged: !item.isFlagged }).catch(onError)} />
          <IconButton icon={ListChecks} label={t('子任务', 'Subtasks')} active={open} onClick={() => setExpanded(open ? expanded.filter(id => id !== item.id) : [...expanded, item.id])} />
          <IconButton icon={Info} label={t('详情', 'Details')} onClick={() => onOpen(item)} />
          <IconButton icon={Trash2} label={t('删除', 'Delete')} onClick={() => setPendingDelete(item)} />
        </div>}
      </div>{open && <SubtaskDrawer item={item} readOnly={readOnly} onSave={onSave} onError={onError} />}
    </div>;
  };
  return <div ref={root} style={{ '--list-tint': tint } as CSSProperties} className={`ax-list-view ${props.compact ? 'is-compact' : ''} ${advanced ? 'is-advanced' : ''}`} tabIndex={0} onKeyDown={keyboard}>
    {!advanced && !readOnly && <ListQuickAdd props={props} onCreated={(id, completed) => {
      setSelected(id); if (completed) setCompletedOpen(true);
    }} onFocusFirst={() => {
      if (visible[0]) { setSelected(visible[0].id); root.current?.focus(); }
    }} />}
    <div className="ax-list-scroll">{advanced ? groups.map(group => <section className="ax-list-group" key={group.key}>
      <GroupHeader group={group} config={config} onConfig={props.onConfig} onError={onError} />
      {!group.collapsed && <>{group.items.map(renderRow)}{!readOnly && group.assignable !== false && <GroupCreator group={group} onCreate={onCreate} onError={onError} />}</>}
    </section>) : <>
      {!items.length && <div className="ax-list-empty"><ListChecks size={30} /><h3>{t('此列表中暂无项目', 'No items in this list')}</h3><p>{t('在上方输入栏键入内容并按回车即可添加。', 'Type in the bar above and press Return to add one.')}</p></div>}
      {items.filter(item => !item.isCompleted).map(renderRow)}
      {items.some(item => item.isCompleted) && <><button type="button" className="ax-completed-heading" aria-expanded={completedOpen} onClick={() => setCompletedOpen(!completedOpen)}>{completedOpen ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
        <i className="ax-color-dot" style={{ background: '#34C759' }} /><strong>{t('已完成', 'Completed')}</strong><span>{items.filter(item => item.isCompleted).length}</span></button>
        {completedOpen && items.filter(item => item.isCompleted).map(renderRow)}</>}
    </>}</div>
    {!readOnly && pendingDelete && <Modal title={t('删除这条记录？', 'Delete this record?')} onClose={() => setPendingDelete(null)} footer={<>
      <button data-autofocus className="ax-secondary-button" onClick={() => setPendingDelete(null)}>{t('取消', 'Cancel')}</button>
      <button className="ax-danger-button" onClick={() => {
        const target = pendingDelete;
        const idx = visible.findIndex(entry => entry.id === target.id);
        const fallbackSelected = visible[idx + 1]?.id ?? visible[idx - 1]?.id ?? null;
        setPendingDelete(null);
        void onDelete(target.id).then(() => {
          setSelected(prev => (prev === target.id ? fallbackSelected : prev));
        }, onError);
      }}>{t('删除', 'Delete')}</button></>}>
      <p>{pendingDelete.title || t('无标题', 'Untitled')}</p>
    </Modal>}
  </div>;
}
function SubtaskDrawer({ item, readOnly = false, onSave, onError }: { item: WorkspaceItem; readOnly?: boolean; onSave: DatabaseViewProps['onSave']; onError: DatabaseViewProps['onError'] }) {
  const [title, setTitle] = useState('');
  const imeComposing = useRef(false);
  return <div className="ax-list-subtasks" onClick={event => event.stopPropagation()}>{item.subtasks.map(task => <div className="ax-control-line" key={task.id}>
    <button disabled={readOnly} className="ax-completion" onClick={() => { if (!readOnly) void onSave({ ...item, subtasks: item.subtasks.map(value => value.id === task.id ? { ...value, isCompleted: !value.isCompleted } : value) }).catch(onError); }}>
      {task.isCompleted ? <CheckCircle2 size={14} /> : <Circle size={14} />}</button><span className={task.isCompleted ? 'is-completed' : ''}>{task.title}</span>
    {!readOnly && <IconButton icon={X} label={t('删除子任务', 'Delete subtask')} onClick={() => void onSave({ ...item, subtasks: item.subtasks.filter(value => value.id !== task.id) }).catch(onError)} />}</div>)}
    {!readOnly && <form className="ax-control-line" onSubmit={event => { event.preventDefault(); if (imeComposing.current || !title.trim()) return;
      void onSave({ ...item, subtasks: [...item.subtasks, { id: newId(), title: title.trim(), isCompleted: false, sortOrder: item.subtasks.length }] }).then(() => setTitle('')).catch(onError);
    }}><Plus size={12} /><input value={title} onChange={event => setTitle(event.target.value)}
      onCompositionStart={() => { imeComposing.current = true; }}
      onCompositionEnd={() => { imeComposing.current = false; }}
      onKeyDown={event => { if (event.key === 'Enter' && (imeComposing.current || event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
      placeholder={t('新建子任务…', 'New subtask…')} /></form>}
  </div>;
}
