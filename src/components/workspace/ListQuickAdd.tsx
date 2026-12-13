import { useRef, useState } from 'react';
import { CalendarDays, ChevronDown, CircleAlert, Clock, Flag, Plus, Star } from 'lucide-react';
import type { DatabaseViewProps, KanbanColumn } from './domain';
import { priorityColors } from './domain';
import { formatDueDate } from './dates';
import { priorityName, stageName } from './query';
import { MenuRow, Popover, t } from './ui';
import { DueDateControl } from './ItemDetail';

export function ListDate({ value, hasTime, onChange, onCommit }: {
  onCommit?: () => void;
  value?: number | null; hasTime: boolean; onChange: (date: number | null, timed: boolean) => void;
}) {
  const Icon = hasTime ? Clock : CalendarDays;
  return <DueDateControl onCommit={onCommit} value={value} hasTime={hasTime} onChange={onChange}
    trigger={<><Icon size={12} /><span>{value == null ? t('日期', 'Date') : formatDueDate(value, hasTime)}</span><ChevronDown size={10} /></>} />;
}

export function StagePicker({ current, columns, onChange, onDefault }: {
  current: KanbanColumn; columns: KanbanColumn[]; onChange: (id: string) => void; onDefault?: () => void;
}) {
  const tint = current.colorHex.toUpperCase() === '#007AFF' ? 'var(--ws-accent)' : current.colorHex;
  return <span className="ax-list-stage" style={{ color: tint }}>
    <Popover title={t('切换阶段', 'Switch stage')} width={onDefault ? 232 : 204}
      label={<><i /><span>{stageName(current.name)}</span><ChevronDown size={10} /></>}>
      {close => <>
        {columns.map(column => <MenuRow key={column.id} selected={column.id === current.id}
          onClick={() => { close(); onChange(column.id); }}>
          <i className="ax-color-dot" style={{ background: column.colorHex }} />{stageName(column.name)}
          {column.isDefaultNewItemStage && onDefault ? ' ★' : column.isCompletedStage ? t(' · 完成', ' · Done') : ''}
        </MenuRow>)}
        {onDefault && <><div className="ax-menu-divider" />
          <MenuRow icon={Star} onClick={() => { close(); onDefault(); }}>{current.isDefaultNewItemStage
            ? t('清除默认阶段', 'Clear Default Stage') : t('将「' + stageName(current.name) + '」设为默认', "Set '" + stageName(current.name) + "' as Default")}</MenuRow>
        </>}
      </>}
    </Popover>
  </span>;
}

export function ListQuickAdd({ props, onCreated, onFocusFirst }: {
  props: DatabaseViewProps; onCreated: (id: string, completed: boolean) => void; onFocusFirst: () => void;
}) {
  const { database, onCreate, onDatabase, onError, compact } = props;
  const [title, setTitle] = useState(''), [columnId, setColumnId] = useState('');
  const [dueDate, setDueDate] = useState<number | null>(null), [hasTime, setHasTime] = useState(false);
  const [priority, setPriority] = useState(0), [flagged, setFlagged] = useState(false);
  const input = useRef<HTMLInputElement>(null), submitting = useRef(false);
  const [busy, setBusy] = useState(false);
  const columns = [...database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
  const stage = columns.find(column => column.id === columnId) ?? columns.find(column => column.isDefaultNewItemStage)
    ?? columns.find(column => !column.isCompletedStage) ?? columns[0];
  const focus = () => input.current?.focus({ preventScroll: true });
  const create = async () => {
    if (submitting.current) return;
    if (!title.trim()) { focus(); return; }
    submitting.current = true; setBusy(true);
    try {
      const item = await onCreate({ title: title.trim(), columnId: stage?.id, dueDate, hasTime: dueDate != null && hasTime,
        priority, isFlagged: flagged, ...(stage?.isCompletedStage ? { isCompleted: true } : {}) });
      if (!item) return;
      setTitle(''); setDueDate(null); setHasTime(false); setPriority(0); setFlagged(false);
      if (stage?.isCompletedStage) setColumnId('');
      onCreated(item.id, item.isCompleted); focus();
    } catch (error) { onError(error); } finally { submitting.current = false; setBusy(false); }
  };
  return <div className="ax-list-quick">
    <form className="ax-list-quick-title" onSubmit={event => { event.preventDefault(); void create(); }}>
      <button type="button" className="ax-list-plus" aria-label={t('快速添加', 'Quick add')} disabled={busy}
        onClick={() => void create()}><Plus strokeWidth={3} /></button>
      <input ref={input} value={title} onChange={event => setTitle(event.target.value)} readOnly={busy}
        placeholder={t('在「' + database.title + '」中新建项目…', 'New Item in ' + database.title + '…')}
        aria-label={t('新建项目', 'New item')} onKeyDown={event => {
          if (event.nativeEvent.isComposing || event.keyCode === 229) {
            if (event.key === 'Enter') event.preventDefault();
            return;
          }
          if (event.key === 'Escape') {
            event.preventDefault(); event.stopPropagation(); if (title) setTitle(''); else input.current?.blur();
          } else if (!compact && !title && event.key === 'ArrowDown') { event.preventDefault(); onFocusFirst(); }
        }} />
      <fieldset className="ax-quick-options" disabled={busy}>
        {stage && <StagePicker current={stage} columns={columns} onChange={id => { setColumnId(id); focus(); }}
          onDefault={() => {
            void onDatabase({ ...database, columns: database.columns.map(column => ({ ...column,
              isDefaultNewItemStage: !stage.isDefaultNewItemStage && column.id === stage.id })) }).catch(onError);
            setColumnId(''); focus();
          }} />}
        <span className={dueDate == null ? '' : 'has-date'}><ListDate onCommit={focus} value={dueDate} hasTime={hasTime}
          onChange={(date, timed) => { setDueDate(date); setHasTime(date != null && timed); }} /></span>
        <span className={priority ? 'has-priority' : ''} style={priority ? { color: priorityColors[priority] } : undefined}>
          <Popover title={t('优先级', 'Priority')} width={180} label={<>
            {priority ? <><b>{'!'.repeat(priority)}</b>{priorityName(priority)}</> : <CircleAlert size={12} />}<ChevronDown size={10} />
          </>}>
            {close => priorityColors.map((color, level) => <MenuRow key={level} selected={priority === level}
              onClick={() => { close(); setPriority(level); focus(); }}>
              <i className="ax-color-dot" style={{ background: color }} />{priorityName(level)}
            </MenuRow>)}
          </Popover>
        </span>
        <button type="button" aria-label={t('标旗新建项目', 'Flag new item')} aria-pressed={flagged}
          className="ax-list-flag" onClick={() => { setFlagged(!flagged); focus(); }}>
          <Flag fill={flagged ? 'currentColor' : 'none'} size={12} />
        </button>
      </fieldset>
      <button type="submit" className="ax-list-submit" disabled={!title.trim() || busy}>{t('添加', 'Add')}</button>
    </form>
  </div>;
}
