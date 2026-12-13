import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent, MouseEvent, ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { CalendarPlus, Check, ChevronDown, ChevronLeft, ChevronRight, Circle, Plus, Trash2 } from 'lucide-react';
import type { DatabaseViewProps, WorkspaceDatabase, WorkspaceItem } from './domain';
import { priorityColors } from './domain';
import { stageName } from './query';
import { Popover, t } from './ui';
import { addDays, addMonths, asDate, dayDistance, firstWeekday, formatCardDate, formatMonth, monthGrid, nowSeconds, sameDay, startOfDay, startOfMonth, useLocalToday, weekdayLabels } from './dates';
import './calendar-timeline.css';

export interface ContextMenuPosition { x: number; y: number }

/** A borderless, viewport-clamped menu shared by the date-based views. */
export function WorkspaceContextMenu({ position, onClose, children, label }: {
  position: ContextMenuPosition; onClose: () => void; children: ReactNode; label: string;
}) {
  const menuRef = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  const [coordinates, setCoordinates] = useState({ left: position.x, top: position.y });
  useLayoutEffect(() => {
    const menu = menuRef.current;
    if (!menu) return;
    const rect = menu.getBoundingClientRect();
    const viewport = window.visualViewport;
    const left = viewport?.offsetLeft ?? 0, top = viewport?.offsetTop ?? 0;
    const width = viewport?.width ?? window.innerWidth, height = viewport?.height ?? window.innerHeight;
    setCoordinates({
      left: Math.max(left + 8, Math.min(position.x, left + width - rect.width - 8)),
      top: Math.max(top + 8, Math.min(position.y, top + height - rect.height - 8)),
    });
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    menu.querySelector<HTMLElement>('[role="menuitem"]:not(:disabled)')?.focus();
    return () => {
      if (previous?.isConnected && (menu.contains(document.activeElement) || document.activeElement === document.body)) {
        previous.focus({ preventScroll: true });
      }
    };
  }, [position.x, position.y]);
  useEffect(() => {
    const onOutside = (event: PointerEvent) => {
      if (event.target instanceof Node && !menuRef.current?.contains(event.target)) closeRef.current();
    };
    const onScroll = (event: Event) => {
      if (event.target instanceof Node && menuRef.current?.contains(event.target)) return;
      closeRef.current();
    };
    const close = () => closeRef.current();
    document.addEventListener('pointerdown', onOutside, true);
    document.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', close);
    return () => {
      document.removeEventListener('pointerdown', onOutside, true);
      document.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', close);
    };
  }, []);
  function navigate(event: KeyboardEvent<HTMLDivElement>) {
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (event.key === 'Escape' || event.key === 'Tab') {
      if (event.key === 'Escape') event.preventDefault();
      event.stopPropagation();
      onClose();
      return;
    }
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) return;
    event.preventDefault();
    const buttons = Array.from(menuRef.current?.querySelectorAll<HTMLButtonElement>('[role="menuitem"]:not(:disabled)') ?? []);
    if (!buttons.length) return;
    const current = buttons.findIndex(button => button === document.activeElement);
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? buttons.length - 1
      : (current + (event.key === 'ArrowDown' ? 1 : -1) + buttons.length) % buttons.length;
    buttons[next]?.focus();
  }
  return createPortal(<div className="ax-workspace ax-date-menu-layer">
    <div ref={menuRef} className="ax-date-context-menu" role="menu" aria-label={label}
      style={coordinates} onKeyDown={navigate} onContextMenu={event => event.preventDefault()}>
      {children}
    </div>
  </div>, document.body);
}

export function DateCompletionButton({ item, disabled, onToggle }: {
  item: WorkspaceItem; disabled?: boolean; onToggle: () => void;
}) {
  return <button type="button" className={`ax-date-completion${item.isCompleted ? ' is-complete' : ''}`}
    disabled={disabled} aria-label={item.isCompleted ? t('标记为未完成', 'Mark Incomplete') : t('标记为已完成', 'Mark Completed')}
    aria-pressed={item.isCompleted} onClick={onToggle}>
    {item.isCompleted ? <span className="ax-date-check"><Check aria-hidden="true" /></span> : <Circle aria-hidden="true" />}
  </button>;
}

const calendarMime = 'application/x-aexus-calendar-item';

function CalendarTask({ item, database, today, disabled, onOpen, onToggle, onContext }: {
  item: WorkspaceItem; database: WorkspaceDatabase; today: number; disabled: boolean;
  onOpen: () => void; onToggle: () => void; onContext: (position: ContextMenuPosition) => void;
}) {
  const overdue = !item.isCompleted && item.dueDate != null
    && item.dueDate < (item.hasTime ? nowSeconds() : today);
  const color = overdue ? 'var(--ws-danger)' : database.columns.find(column => column.id === item.columnId)?.colorHex ?? database.colorHex;
  const openMenu = (event: MouseEvent<HTMLDivElement>) => {
    event.preventDefault();
    onContext({ x: event.clientX, y: event.clientY });
  };
  const keyboardMenu = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'ContextMenu' && !(event.shiftKey && event.key === 'F10')) return;
    event.preventDefault();
    const rect = event.currentTarget.getBoundingClientRect();
    onContext({ x: rect.left + 12, y: rect.bottom });
  };
  return <div className={`ax-calendar-task${item.isCompleted ? ' is-complete' : ''}`}
    draggable={!disabled} onDragStart={event => { event.dataTransfer.setData(calendarMime, item.id); event.dataTransfer.effectAllowed = 'move'; }}
    style={{ '--ax-task-color': color } as CSSProperties} onContextMenu={openMenu} onKeyDown={keyboardMenu}>
    <span className="ax-calendar-task-bar" />
    <DateCompletionButton item={item} disabled={disabled} onToggle={onToggle} />
    <button type="button" className="ax-calendar-task-title" disabled={disabled} onClick={onOpen} title={item.title}>{item.title}</button>
    {item.priority > 0 && <span className="ax-date-priority" style={{ color: priorityColors[Math.min(3, item.priority)] }}>
      {'!'.repeat(Math.max(1, Math.min(3, item.priority)))}
    </span>}
  </div>;
}

function DayComposer({ day, busy, close, add }: {
  day: number; busy: boolean; close: () => void; add: (title: string) => void;
}) {
  const [title, setTitle] = useState('');
  const composing = useRef(false);
  return <form className="ax-date-quick-add" onSubmit={event => {
    event.preventDefault();
    if (!composing.current && title.trim()) add(title.trim());
  }}>
    <p>{t(`为 ${formatCardDate(day)} 添加任务`, `Add Task for ${formatCardDate(day)}`)}</p>
    <input autoFocus value={title} onChange={event => setTitle(event.target.value)}
      placeholder={t('任务标题…', 'Task title…')} aria-label={t('任务标题', 'Task title')} disabled={busy}
      onCompositionStart={() => { composing.current = true; }}
      onCompositionEnd={() => { composing.current = false; }}
      onKeyDown={event => {
        if (event.nativeEvent.isComposing || event.keyCode === 229) {
          if (event.key === 'Enter') event.preventDefault();
          return;
        }
        if (event.key === 'Escape') { event.stopPropagation(); close(); }
      }} />
    <div className="ax-date-form-actions">
      <button type="button" onClick={close}>{t('取消', 'Cancel')}</button>
      <button type="submit" className="ax-date-primary" disabled={busy || !title.trim()}>{t('添加', 'Add')}</button>
    </div>
  </form>;
}

export function CalendarView(props: DatabaseViewProps) {
  const { database, items, compact = false, readOnly = false, onOpen, onSave, onCreate, onDelete, onError } = props;
  const today = useLocalToday();
  const [displayedMonth, setDisplayedMonth] = useState(() => startOfMonth(today));
  const [unscheduledExpanded, setUnscheduledExpanded] = useState(!compact);
  const [addDay, setAddDay] = useState<number | null>(null);
  const [overflowDay, setOverflowDay] = useState<number | null>(null);
  const activeAdd = useRef<number | null>(null);
  const scroll = useRef<HTMLDivElement>(null);
  const revealToday = () => scroll.current?.querySelector('.ax-calendar-day.is-today')?.scrollIntoView({ block: 'nearest' });
  activeAdd.current = addDay;
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [context, setContext] = useState<{ itemId: string; position: ContextMenuPosition } | null>(null);
  const closeContext = useCallback(() => setContext(null), []);
  const contextItem = context ? items.find(item => item.id === context.itemId) : undefined;
  const byDay = useMemo(() => {
    const result = new Map<number, WorkspaceItem[]>();
    for (const item of items) {
      if (item.dueDate == null || !Number.isFinite(item.dueDate)) continue;
      const day = startOfDay(item.dueDate);
      const existing = result.get(day);
      if (existing) existing.push(item); else result.set(day, [item]);
    }
    return result;
  }, [items]);
  const unscheduled = useMemo(() => items.filter(item => item.dueDate == null), [items]);
  const first = firstWeekday();
  const days = monthGrid(displayedMonth, first);
  const weekdays = weekdayLabels(first);
  const visibleCount = compact ? 2 : 4;

  useEffect(() => {
    setDisplayedMonth(startOfMonth());
    setAddDay(null);
    setOverflowDay(null);
    setContext(null);
  }, [database.id]);

  async function mutate(action: () => Promise<unknown>) {
    if (busyRef.current) return;
    busyRef.current = true;
    setBusy(true);
    try { await action(); } catch (error) { onError(error); }
    finally { busyRef.current = false; setBusy(false); }
  }
  function toggle(item: WorkspaceItem) {
    void mutate(() => onSave({ ...item, isCompleted: !item.isCompleted, completedAt: item.isCompleted ? null : item.completedAt ?? nowSeconds() }));
  }
  function task(item: WorkspaceItem) {
    return <CalendarTask key={item.id} item={item} database={database} today={today} disabled={busy || readOnly}
      onOpen={() => { if (!readOnly) onOpen(item); }} onToggle={() => { if (!readOnly) toggle(item); }}
      onContext={position => { if (!readOnly) setContext({ itemId: item.id, position }); }} />;
  }
  function shiftMonth(delta: number) {
    scroll.current?.scrollTo({ top: 0 });
    setDisplayedMonth(value => addMonths(value, delta));
    setAddDay(null); setOverflowDay(null);
  }

  return <section className={`ax-calendar${compact ? ' is-compact' : ''}`} aria-label={t('日历视图', 'Calendar view')} aria-busy={busy}>
    <header className="ax-calendar-toolbar">
      <h3>{formatMonth(displayedMonth)}</h3>
      <span className="ax-date-count">{t(`已排期 ${items.length - unscheduled.length} 项`, `${items.length - unscheduled.length} scheduled`)}</span>
      <div className="ax-date-period-nav">
        <button type="button" aria-label={t('上个月', 'Previous month')} title={t('上个月', 'Previous month')} onClick={() => shiftMonth(-1)}><ChevronLeft /></button>
        <button type="button" className="ax-date-today-button" onClick={() => {
          setDisplayedMonth(startOfMonth(today)); setAddDay(null); setOverflowDay(null);
          requestAnimationFrame(revealToday);
        }}>{t('今天', 'Today')}</button>
        <button type="button" aria-label={t('下个月', 'Next month')} title={t('下个月', 'Next month')} onClick={() => shiftMonth(1)}><ChevronRight /></button>
      </div>
    </header>
    <div className="ax-calendar-weekdays" aria-hidden="true">{weekdays.map((day, index) => <span key={index}>{day}</span>)}</div>
    <div ref={scroll} className="ax-calendar-scroll">
      <div className="ax-calendar-grid" role="group" aria-label={formatMonth(displayedMonth)}>
        {days.map(day => {
          const records = byDay.get(day) ?? [];
          const inMonth = asDate(day).getMonth() === asDate(displayedMonth).getMonth();
          const isToday = sameDay(day, today);
          return <div key={day} role="group" aria-label={formatCardDate(day)} aria-current={isToday ? 'date' : undefined}
            onDragOver={event => {
              if (busy || readOnly || !event.dataTransfer.types.includes(calendarMime)) return;
              event.preventDefault(); event.currentTarget.classList.add('is-drop-target');
            }}
            onDragLeave={event => { if (!event.currentTarget.contains(event.relatedTarget as Node | null)) event.currentTarget.classList.remove('is-drop-target'); }}
            onDrop={event => {
              event.currentTarget.classList.remove('is-drop-target');
              const id = event.dataTransfer.getData(calendarMime), item = items.find(value => value.id === id);
              if (!item || busy || readOnly) return;
              event.preventDefault();
              if (item.dueDate != null && sameDay(item.dueDate, day)) return;
              const dueDate = item.dueDate == null ? day : addDays(item.dueDate, dayDistance(item.dueDate, day));
              void mutate(() => onSave({ ...item, dueDate }));
            }}
            className={`ax-calendar-day${inMonth ? '' : ' is-adjacent'}${isToday ? ' is-today' : ''}`}>
            <div className="ax-calendar-day-heading">
              <span className="ax-calendar-day-number">{asDate(day).getDate()}</span>
              {!readOnly && <Popover label={<Plus aria-hidden="true" />} title={t('添加此日到期的任务', 'Add task due on this day')}
                className="ax-calendar-add" width={236} align="end" disabled={busy && addDay !== day}
                open={addDay === day} onOpenChange={open => setAddDay(open ? day : null)}>
                {close => <DayComposer day={day} busy={busy} close={close} add={title => {
                  void mutate(async () => {
                    const created = await onCreate({ title, dueDate: day, hasTime: false });
                    if (created && activeAdd.current === day) close();
                  });
                }} />}
              </Popover>}
            </div>
            {records.slice(0, visibleCount).map(task)}
            {records.length > visibleCount && <Popover
              label={t(`另有 ${records.length - visibleCount} 项`, `+${records.length - visibleCount} more`)}
              className="ax-calendar-overflow" width={230} open={overflowDay === day}
              onOpenChange={open => setOverflowDay(open ? day : null)}>
              <div className="ax-calendar-overflow-list">
                <p>{formatCardDate(day)}</p>{records.map(task)}
              </div>
            </Popover>}
          </div>;
        })}
      </div>
      <section className="ax-calendar-unscheduled">
        <button type="button" className="ax-calendar-unscheduled-heading" aria-expanded={unscheduledExpanded}
          onClick={() => setUnscheduledExpanded(value => !value)}>
          {unscheduledExpanded ? <ChevronDown /> : <ChevronRight />}
          <span>{t('未排期', 'Unscheduled')}</span><span className="ax-date-count">{unscheduled.length}</span>
          {!unscheduledExpanded && unscheduled.length > 0 && <small>{t('点击安排日期', 'Click to schedule')}</small>}
        </button>
        {unscheduledExpanded && (unscheduled.length ? <div className="ax-calendar-unscheduled-list">
          {unscheduled.map(item => {
            const column = database.columns.find(value => value.id === item.columnId);
            return <div key={item.id} draggable={!busy && !readOnly}
              onDragStart={event => { if (readOnly) return; event.dataTransfer.setData(calendarMime, item.id); event.dataTransfer.effectAllowed = 'move'; }}
              className={`ax-calendar-unscheduled-row${item.isCompleted ? ' is-complete' : ''}`}>
              <DateCompletionButton item={item} disabled={busy || readOnly} onToggle={() => { if (!readOnly) toggle(item); }} />
              <button type="button" disabled={readOnly} className="ax-calendar-unscheduled-title" onClick={() => { if (!readOnly) onOpen(item); }} aria-label={item.title}>
                <span>{item.title}</span>
                {column && <span className="ax-date-stage" style={{ '--ax-task-color': column.colorHex } as CSSProperties}>{stageName(column.name)}</span>}
              </button>
              {!readOnly && <button type="button" className="ax-calendar-schedule" disabled={busy}
                onClick={() => { void mutate(() => onSave({ ...item, dueDate: today, hasTime: false })); }}>
                <CalendarPlus /><span>{t('排到今天', 'Schedule Today')}</span>
              </button>}
            </div>;
          })}
        </div> : <p className="ax-calendar-empty-unscheduled">{items.length
          ? t(`「${database.title}」中的所有项目均已设置截止日期。`, `All items in ${database.title} have due dates.`)
          : t('暂无记录，点击上方「+ 新建」或任意日期格添加任务。', 'No items yet. Click "+ New" above or any date cell to add one.')}</p>)}
      </section>
    </div>
    {!readOnly && context && contextItem && <WorkspaceContextMenu position={context.position} onClose={closeContext} label={contextItem.title}>
      <button type="button" role="menuitem" onClick={() => { onOpen(contextItem); closeContext(); }}>{t('打开详情', 'Open Details')}</button>
      <button type="button" role="menuitem" disabled={busy} onClick={() => { toggle(contextItem); closeContext(); }}>
        {contextItem.isCompleted ? t('标记为未完成', 'Mark Incomplete') : t('标记为已完成', 'Mark Completed')}
      </button>
      <button type="button" role="menuitem" disabled={busy} onClick={() => {
        void mutate(() => onSave({ ...contextItem, dueDate: addDays(contextItem.dueDate ?? nowSeconds(), 1) })); closeContext();
      }}>{t('移至次日', 'Move to Tomorrow')}</button>
      <button type="button" role="menuitem" disabled={busy} onClick={() => {
        void mutate(() => onSave({ ...contextItem, dueDate: null, hasTime: false })); closeContext();
      }}>{t('移除截止日期', 'Remove Due Date')}</button>
      <hr />
      <button type="button" role="menuitem" className="is-danger" disabled={busy} onClick={() => {
        void mutate(() => onDelete(contextItem.id)); closeContext();
      }}><Trash2 />{t('删除', 'Delete')}</button>
    </WorkspaceContextMenu>}
  </section>;
}
