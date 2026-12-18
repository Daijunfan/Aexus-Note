import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { CSSProperties, KeyboardEvent as ReactKeyboardEvent, MouseEvent, PointerEvent as ReactPointerEvent } from 'react';
import { ArrowLeft, BarChart3, CalendarClock, Check, ChevronDown, ChevronLeft, ChevronRight, Link2, Plus } from 'lucide-react';
import type { DatabaseConfig, DatabaseViewProps, TimelineScale, WorkspaceItem } from './domain';
import { newId } from './domain';
import type { ItemGroup } from './query';
import { Popover, t } from './ui';
import { DateCompletionButton, WorkspaceContextMenu } from './CalendarView';
import type { ContextMenuPosition } from './CalendarView';
import { addDays, asDate, dayDistance, formatMonth, formatShortDate, isWeekend, monthLabel, nowSeconds, shortWeekdayLabel, startOfDay, useLocalToday } from './dates';
import './calendar-timeline.css';

export interface TimelineSpan { startDate: number; endDate: number }
const scales: TimelineScale[] = ['day', 'week', 'month', 'quarter'];
const scaleMetrics: Record<TimelineScale, { width: number; days: number; step: number }> = {
  day: { width: 56, days: 21, step: 7 }, week: { width: 36, days: 35, step: 14 },
  month: { width: 24, days: 62, step: 30 }, quarter: { width: 11, days: 120, step: 60 },
};
function scaleLabel(scale: TimelineScale): string {
  return ({ day: t('天', 'Day'), week: t('周', 'Week'), month: t('月', 'Month'), quarter: t('季度', 'Quarter') })[scale];
}
function normalizedSpan(start: number, end: number): TimelineSpan {
  const startDate = startOfDay(start);
  return { startDate, endDate: Math.max(startDate, startOfDay(end)) };
}
export function resolvedTimelineSpan(item: WorkspaceItem, config: DatabaseConfig): TimelineSpan | null {
  const explicit = config.timelineSpansByKey[item.id];
  if (explicit && Number.isFinite(explicit.startDate) && Number.isFinite(explicit.endDate)) {
    return normalizedSpan(explicit.startDate, explicit.endDate);
  }
  const date = (id: string | null | undefined) => {
    const value = id ? item.propertyValues[id]?.date?._0 : null;
    return typeof value === 'number' && Number.isFinite(value) ? value : null;
  };
  const start = date(config.timelineStartPropertyId), end = date(config.timelineEndPropertyId);
  const due = item.dueDate != null && Number.isFinite(item.dueDate) ? item.dueDate : null;
  if (start != null) return normalizedSpan(start, end ?? due ?? start);
  return due != null ? normalizedSpan(due, end ?? due) : null;
}
export function canAddTimelineDependency(source: string, target: string, dependencies: DatabaseConfig['dependencies']): boolean {
  if (source === target || dependencies.some(edge => edge.fromItemId === source && edge.toItemId === target)) return false;
  const adjacency = new Map<string, string[]>();
  for (const edge of dependencies) {
    const next = adjacency.get(edge.fromItemId);
    if (next) next.push(edge.toItemId); else adjacency.set(edge.fromItemId, [edge.toItemId]);
  }
  const visited = new Set<string>(), pending = [target];
  while (pending.length) {
    const current = pending.pop();
    if (current === undefined) break;
    if (current === source) return false;
    if (visited.has(current)) continue;
    visited.add(current);
    pending.push(...(adjacency.get(current) ?? []));
  }
  return true;
}
type TimelineRow = { key: string; top: number; kind: 'group'; group: ItemGroup }
  | { key: string; top: number; kind: 'item'; item: WorkspaceItem };
interface BarDrag {
  itemId: string; pointerId: number; originX: number; mode: 'move' | 'resizeEnd';
  original: TimelineSpan; delta: number; started: boolean;
}
function dragSpan(drag: BarDrag): TimelineSpan {
  return normalizedSpan(drag.mode === 'move' ? addDays(drag.original.startDate, drag.delta) : drag.original.startDate,
    addDays(drag.original.endDate, drag.delta));
}
function snapDays(distance: number, width: number): number {
  const value = distance / width;
  return Math.sign(value) * Math.floor(Math.abs(value) + 0.5);
}

export function TimelineView(props: DatabaseViewProps) {
  const { database, items, config, compact = false, readOnly = false, onOpen, onSave, onCreate, onConfig, onError } = props;
  const today = useLocalToday();
  const [explicitAnchor, setExplicitAnchor] = useState<number | null>(null);
  const anchor = explicitAnchor ?? addDays(today, -5);
  const scale = scaleMetrics[config.timelineScale] ? config.timelineScale : 'month';
  const { width: dayWidth, days: dayCount, step } = scaleMetrics[scale];
  const rowHeight = compact ? 38 : 44, barHeight = compact ? 24 : 28, nameWidth = compact ? 186 : 242;
  const gridWidth = dayWidth * dayCount;
  const titleInput = useRef<HTMLInputElement>(null);
  const horizontal = useRef<HTMLDivElement>(null);
  const revealToday = useCallback(() => {
    const grid = horizontal.current;
    if (grid) grid.scrollLeft = Math.max(0, 5.5 * dayWidth - grid.clientWidth * .4);
  }, [dayWidth]);
  useLayoutEffect(() => { if (explicitAnchor === null) revealToday(); }, [explicitAnchor, revealToday]);
  const composing = useRef(false);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [drag, setDrag] = useState<BarDrag | null>(null);
  const dragRef = useRef<BarDrag | null>(null);
  const capturedRef = useRef<HTMLButtonElement | null>(null);
  const suppressClickUntil = useRef(0);
  const [hoveredItem, setHoveredItem] = useState<string | null>(null);
  const [context, setContext] = useState<{ itemId: string; position: ContextMenuPosition; dependencies: boolean } | null>(null);
  const closeContext = useCallback(() => setContext(null), []);
  const contextItem = context ? items.find(item => item.id === context.itemId) : undefined;
  const contextSpan = contextItem ? resolvedTimelineSpan(contextItem, config) : null;
  const grouped = !!config.groupBy.field && config.groupBy.field !== 'none';
  const groups = props.groups ?? [];
  const rows = useMemo(() => {
    const result: TimelineRow[] = [];
    let top = 46;
    if (!grouped) {
      for (const item of items) { result.push({ key: item.id, kind: 'item', item, top }); top += rowHeight; }
    } else {
      for (const group of groups) {
        result.push({ key: 'group:' + group.key, kind: 'group', group, top }); top += 34;
        if (!group.collapsed) for (const item of group.items) {
          result.push({ key: group.key + ':' + item.id, kind: 'item', item, top }); top += rowHeight;
        }
      }
    }
    return result;
  }, [grouped, groups, items, rowHeight]);
  const timelineHeight = (rows.length ? rows[rows.length - 1].top + (rows[rows.length - 1].kind === 'group' ? 34 : rowHeight) : 46) + 12;
  const days = useMemo(() => Array.from({ length: dayCount }, (_, index) => addDays(anchor, index)), [anchor, dayCount]);
  const bars = useMemo(() => {
    const result = new Map<string, ReturnType<typeof barLayout>>();
    for (const item of items) {
      const span = resolvedTimelineSpan(item, config);
      if (span) result.set(item.id, barLayout(span));
    }
    return result;
  }, [items, config, anchor, dayWidth, gridWidth, document.documentElement.lang]);
  const scheduled = bars.size;
  const preview = drag && drag.started ? barLayout(dragSpan(drag)) : null;
  const layoutFor = (item: WorkspaceItem) => preview && drag?.itemId === item.id ? preview : bars.get(item.id);
  const dateProperties = database.properties.filter(property => property.type === 'date');
  const todayOffset = dayDistance(anchor, today);
  const lastDay = days[days.length - 1];
  const sameMonth = asDate(anchor).getMonth() === asDate(lastDay).getMonth() && asDate(anchor).getFullYear() === asDate(lastDay).getFullYear();
  const periodTitle = sameMonth ? formatMonth(anchor) : formatMonth(anchor, true) + ' – ' + formatMonth(lastDay, true);

  useEffect(() => {
    setExplicitAnchor(null); setContext(null); setHoveredItem(null);
    if (titleInput.current) titleInput.current.value = '';
    dragRef.current = null; setDrag(null);
  }, [database.id]);
  useEffect(() => {
    const cancel = () => {
      const active = dragRef.current, element = capturedRef.current;
      dragRef.current = null; capturedRef.current = null; setDrag(null);
      if (active && element?.hasPointerCapture(active.pointerId)) element.releasePointerCapture(active.pointerId);
    };
    const escape = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && dragRef.current) { event.preventDefault(); event.stopPropagation(); cancel(); }
    };
    document.addEventListener('keydown', escape, true);
    window.addEventListener('blur', cancel);
    return () => { document.removeEventListener('keydown', escape, true); window.removeEventListener('blur', cancel); cancel(); };
  }, []);

  async function mutate(action: () => Promise<unknown>) {
    if (busyRef.current) return;
    busyRef.current = true; setBusy(true);
    try { await action(); } catch (error) { onError(error); }
    finally { busyRef.current = false; setBusy(false); }
  }
  async function persistSpan(item: WorkspaceItem, span: TimelineSpan) {
    await props.onTimeline(item, normalizedSpan(span.startDate, span.endDate));
  }
  function schedule(item: WorkspaceItem, start: number, duration = 3) {
    void mutate(() => persistSpan(item, { startDate: start, endDate: addDays(start, duration - 1) }));
  }
  function createItem(title: string) {
    const trimmed = title.trim();
    if (!trimmed) return;
    void mutate(async () => {
      const endDate = addDays(today, 3);
      const created = await onCreate({ title: trimmed, dueDate: endDate, hasTime: false });
      if (created) {
        await persistSpan(created, { startDate: today, endDate });
        if (titleInput.current?.value === title) titleInput.current.value = '';
      }
    });
  }
  function toggleCompleted(item: WorkspaceItem) {
    void mutate(() => onSave({ ...item, isCompleted: !item.isCompleted, completedAt: item.isCompleted ? null : item.completedAt ?? nowSeconds() }));
  }
  function toggleGroup(key: string) {
    const previous = config.groupBy.collapsedGroupKeys;
    const collapsedGroupKeys = previous.includes(key) ? previous.filter(value => value !== key) : [...previous, key];
    void mutate(() => onConfig({ ...config, groupBy: { ...config.groupBy, collapsedGroupKeys } }));
  }
  function barLayout(span: TimelineSpan) {
    const offset = dayDistance(anchor, span.startDate), length = dayDistance(span.startDate, span.endDate) + 1;
    const left = Math.max(0, offset * dayWidth + 2), right = Math.min(gridWidth, (offset + length) * dayWidth - 2);
    const box = right > left ? { left, width: Math.max(18, right - left) } : null;
    return { span, box, duration: t(length + '天', length + 'd'),
      startLabel: formatShortDate(span.startDate), endLabel: formatShortDate(span.endDate) };
  }
  function beginDrag(event: ReactPointerEvent<HTMLButtonElement>, item: WorkspaceItem, span: TimelineSpan, mode: BarDrag['mode']) {
    if (readOnly || event.button !== 0 || busyRef.current) return;
    event.stopPropagation();
    const next: BarDrag = { itemId: item.id, pointerId: event.pointerId, originX: event.clientX, mode, original: span, delta: 0, started: false };
    dragRef.current = next; setDrag(next); capturedRef.current = event.currentTarget;
    event.currentTarget.setPointerCapture(event.pointerId);
  }
  function moveDrag(event: ReactPointerEvent<HTMLButtonElement>) {
    const current = dragRef.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const distance = event.clientX - current.originX;
    const started = current.started || Math.abs(distance) >= (current.mode === 'move' ? 3 : 2);
    if (!started) return;
    event.preventDefault();
    const delta = snapDays(distance, dayWidth);
    if (current.started && delta === current.delta) return;
    const next = { ...current, started, delta };
    dragRef.current = next; setDrag(next);
  }
  function finishDrag(event: ReactPointerEvent<HTMLButtonElement>, cancel = false) {
    const current = dragRef.current;
    if (!current || current.pointerId !== event.pointerId) return;
    const distance = event.clientX - current.originX;
    const finished = { ...current, delta: snapDays(distance, dayWidth),
      started: current.started || Math.abs(distance) >= (current.mode === 'move' ? 3 : 2) };
    dragRef.current = null; setDrag(null); capturedRef.current = null;
    if (event.currentTarget.hasPointerCapture(event.pointerId)) event.currentTarget.releasePointerCapture(event.pointerId);
    if (finished.started) suppressClickUntil.current = Date.now() + 250;
    if (cancel || !finished.started || finished.delta === 0) return;
    const latestItem = items.find(item => item.id === finished.itemId);
    if (latestItem) void mutate(() => persistSpan(latestItem, dragSpan(finished)));
  }
  function openContext(item: WorkspaceItem, event: MouseEvent<HTMLElement>) {
    if (readOnly) return;
    event.preventDefault(); setContext({ itemId: item.id, position: { x: event.clientX, y: event.clientY }, dependencies: false });
  }
  function keyboardContext(item: WorkspaceItem, event: ReactKeyboardEvent<HTMLElement>) {
    if (readOnly) return;
    if (event.key !== 'ContextMenu' && !(event.shiftKey && event.key === 'F10')) return;
    event.preventDefault();
    const rect = event.currentTarget.getBoundingClientRect();
    setContext({ itemId: item.id, position: { x: rect.left + 12, y: rect.bottom }, dependencies: false });
  }
  function shiftSpan(item: WorkspaceItem, span: TimelineSpan, startDelta: number, endDelta: number) {
    void mutate(() => persistSpan(item, normalizedSpan(addDays(span.startDate, startDelta), addDays(span.endDate, endDelta))));
  }
  function addDependency(source: string, target: string) {
    if (!canAddTimelineDependency(source, target, config.dependencies)) {
      onError(new Error(t('无法创建循环任务依赖', 'Cannot create circular task dependency')));
      return;
    }
    void mutate(() => onConfig({ ...config, dependencies: [...config.dependencies, { id: newId(), fromItemId: source, toItemId: target }] }));
    closeContext();
  }

  const coordinates = new Map<string, { left: number; right: number; midY: number }>();
  if (config.dependencies.length) for (const row of rows) if (row.kind === 'item') {
    const box = layoutFor(row.item)?.box;
    if (box) coordinates.set(row.item.id, { left: box.left, right: box.left + box.width, midY: row.top + rowHeight / 2 });
  }

  return <section className={`ax-timeline${compact ? ' is-compact' : ''}`} aria-label={t('时间轴视图', 'Timeline view')} aria-busy={busy}
    style={{ '--ax-name-width': nameWidth + 'px', '--ax-timeline-height': timelineHeight + 'px' } as CSSProperties}>
    <header className="ax-timeline-toolbar">
      <div className="ax-date-period-nav">
        <button type="button" aria-label={t('上一周期', 'Previous period')} title={t('上一周期', 'Previous period')} onClick={() => setExplicitAnchor(addDays(anchor, -step))}><ChevronLeft /></button>
        <button type="button" className="ax-date-today-button" onClick={() => { setExplicitAnchor(null); revealToday(); }}>{t('今天', 'Today')}</button>
        <button type="button" aria-label={t('下一周期', 'Next period')} title={t('下一周期', 'Next period')} onClick={() => setExplicitAnchor(addDays(anchor, step))}><ChevronRight /></button>
      </div>
      <h3>{periodTitle}</h3>
      <span className="ax-date-count" aria-label={t(`已排期 ${scheduled} / 共 ${items.length} 项`, `${scheduled} of ${items.length} scheduled`)}>
        <span className="ax-timeline-scheduled-long">{t(`已排期 ${scheduled}/${items.length}`, `${scheduled}/${items.length} scheduled`)}</span>
        <span className="ax-timeline-scheduled-short">{scheduled}/{items.length}</span>
      </span>
      {!compact && dateProperties.length > 0 && <Popover className="ax-timeline-dates" width={200} disabled={busy}
        title={t('日期字段', 'Date fields')} label={<><CalendarClock /><span>{t('日期字段', 'Dates')}</span></>}>
        {close => <>
          <button type="button" className="ax-menu-row" onClick={() => {
            void mutate(() => onConfig({ ...config, timelineStartPropertyId: null, timelineEndPropertyId: null })); close();
          }}>{t('默认（截止日期）', 'Default (Due Date)')}{!config.timelineStartPropertyId && <Check size={13} />}</button>
          <hr />
          {dateProperties.map(property => <button type="button" key={property.id} className="ax-menu-row" onClick={() => {
            void mutate(() => onConfig({ ...config, timelineStartPropertyId: property.id })); close();
          }}>{t(`起始字段：${property.name}`, `Start by: ${property.name}`)}{config.timelineStartPropertyId === property.id && <Check size={13} />}</button>)}
        </>}
      </Popover>}
      <div className="ax-timeline-scale-tabs" role="group" aria-label={t('时间轴缩放粒度', 'Timeline scale')}>
        {scales.map(value => <button type="button" key={value} aria-pressed={value === scale} className={value === scale ? 'is-selected' : ''}
          disabled={busy || !!drag} onClick={() => { void mutate(() => onConfig({ ...config, timelineScale: value })); }}>{scaleLabel(value)}</button>)}
      </div>
      <Popover className="ax-timeline-scale-menu" title={t('时间轴缩放粒度', 'Timeline scale')} width={120} align="end" disabled={busy || !!drag}
        label={<>{scaleLabel(scale)}<ChevronDown /></>}>
        {close => scales.map(value => <button type="button" className="ax-menu-row" key={value} onClick={() => {
          void mutate(() => onConfig({ ...config, timelineScale: value })); close();
        }}>{scaleLabel(value)}{value === scale && <Check size={13} />}</button>)}
      </Popover>
    </header>
    <div className="ax-timeline-scroll">
      <div className="ax-timeline-body">
        <div className="ax-timeline-names">
          <div className="ax-timeline-name-heading"><span>{t('任务', 'TASK')}</span><span>{t('周期', 'SPAN')}</span></div>
          {rows.map(row => row.kind === 'group' ? <button key={row.key} type="button" className="ax-timeline-group-heading"
            style={{ height: 34 }} disabled={busy} aria-expanded={!row.group.collapsed} onClick={() => toggleGroup(row.group.key)}>
            {row.group.collapsed ? <ChevronRight /> : <ChevronDown />}
            <i style={{ background: row.group.colorHex }} /><span>{row.group.title}</span><small>{row.group.items.length}</small>
          </button> : <div key={row.key} className={`ax-timeline-name-row${hoveredItem === row.item.id ? ' is-hovered' : ''}${row.item.isCompleted ? ' is-complete' : ''}`}
            style={{ height: rowHeight }} onPointerEnter={() => setHoveredItem(row.item.id)} onPointerLeave={() => setHoveredItem(null)}>
            <DateCompletionButton item={row.item} disabled={busy || readOnly} onToggle={() => { if (!readOnly) toggleCompleted(row.item); }} />
            <button type="button" disabled={readOnly} className="ax-timeline-name" onClick={() => { if (!readOnly) onOpen(row.item); }}
              onContextMenu={event => openContext(row.item, event)} onKeyDown={event => keyboardContext(row.item, event)}>{row.item.title}</button>
            {layoutFor(row.item) ? <span className="ax-timeline-duration">{layoutFor(row.item)?.duration}</span>
              : !readOnly && <button type="button" className="ax-timeline-set" disabled={busy} onClick={() => schedule(row.item, today)}
                title={t('从今天开始排期（3 天）', 'Schedule starting today (3 days)')}>{t('+ 排期', '+ Set')}</button>}
          </div>)}
        </div>
        <div ref={horizontal} className="ax-timeline-horizontal">
          <div className="ax-timeline-grid" style={{ width: gridWidth }}>
            <div className="ax-timeline-columns" aria-hidden="true">
              {days.map((day, index) => {
                const number = asDate(day).getDate(), monthStart = index === 0 || number === 1;
                const isToday = dayDistance(day, today) === 0;
                return <div key={day} className={`ax-timeline-column${isWeekend(day) ? ' is-weekend' : ''}`}
                  style={{ width: dayWidth }}>
                  <div className="ax-timeline-date-heading">
                    <span className={monthStart ? 'is-month' : ''}>{monthStart ? monthLabel(day) : scale === 'quarter' ? '' : shortWeekdayLabel(day)}</span>
                    {(scale !== 'quarter' || number === 1 || number === 15) && <b className={isToday ? 'is-today' : ''}>{number}</b>}
                  </div>
                </div>;
              })}
            </div>
            {todayOffset >= 0 && todayOffset < dayCount && <div className="ax-timeline-today-line" style={{ left: (todayOffset + .5) * dayWidth }} />}
            {rows.map(row => {
              if (row.kind === 'group') return <div key={row.key} className="ax-timeline-group-lane" style={{ top: row.top, height: 34 }} />;
              const layout = layoutFor(row.item), span = layout?.span, box = layout?.box;
              const color = database.columns.find(column => column.id === row.item.columnId)?.colorHex ?? database.colorHex;
              const dragging = drag?.itemId === row.item.id && drag.started;
              return <div key={row.key} className={`ax-timeline-lane${hoveredItem === row.item.id ? ' is-hovered' : ''}`}
                style={{ top: row.top, height: rowHeight }} onPointerEnter={() => setHoveredItem(row.item.id)} onPointerLeave={() => setHoveredItem(null)}
                onDoubleClick={event => {
                  if (readOnly || span || busy) return;
                  const index = Math.floor((event.clientX - event.currentTarget.getBoundingClientRect().left) / dayWidth);
                  if (index >= 0 && index < dayCount) schedule(row.item, days[index]);
                }} title={!readOnly && !span ? t('双击空白行即可排期', 'Double-click an empty lane to schedule') : undefined}>
                {layout && span && (box || dragging) && (() => {
                  const barWidth = box?.width ?? 18;
                  const externalLabel = barWidth < 68;
                  return <div className={`ax-timeline-bar-wrap${dragging ? ' is-dragging' : ''}${row.item.isCompleted ? ' is-complete' : ''}${externalLabel ? ' is-compact-bar' : ''}`}
                    style={{ left: box?.left ?? 0, width: barWidth, height: barHeight, visibility: box ? undefined : 'hidden',
                      '--ax-task-color': color } as CSSProperties}>
                    <button type="button" className="ax-timeline-bar" disabled={busy || readOnly}
                      onPointerDown={event => beginDrag(event, row.item, span, 'move')} onPointerMove={moveDrag}
                      onPointerUp={event => finishDrag(event)} onPointerCancel={event => finishDrag(event, true)}
                      onLostPointerCapture={event => finishDrag(event, true)}
                      onClick={event => { if (!readOnly && (event.detail === 0 || Date.now() >= suppressClickUntil.current)) onOpen(row.item); }}
                      onContextMenu={event => openContext(row.item, event)} onKeyDown={event => keyboardContext(row.item, event)}
                      aria-label={row.item.title + ', ' + layout.startLabel + ' – ' + layout.endLabel}>
                      {!externalLabel && row.item.priority > 0 && <b>{'!'.repeat(Math.max(1, Math.min(3, row.item.priority)))}</b>}
                      {!externalLabel && <span>{row.item.title}</span>}
                    </button>
                    {externalLabel && <span className="ax-timeline-external-label" aria-hidden="true">{row.item.title}</span>}
                    {!readOnly && <button type="button" className="ax-timeline-resize" disabled={busy}
                      aria-label={t('调整截止日期', 'Adjust end date') + ': ' + layout.endLabel}
                      title={t('拖动或使用方向键调整截止日期', 'Drag or use arrow keys to adjust end date')}
                      onPointerDown={event => beginDrag(event, row.item, span, 'resizeEnd')} onPointerMove={moveDrag}
                      onPointerUp={event => finishDrag(event)} onPointerCancel={event => finishDrag(event, true)}
                      onLostPointerCapture={event => finishDrag(event, true)}
                      onKeyDown={event => {
                        if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
                          event.preventDefault(); event.stopPropagation(); shiftSpan(row.item, span, 0, event.key === 'ArrowLeft' ? -1 : 1);
                        }
                      }}><span /></button>}
                    {dragging && <span className="ax-timeline-drag-label">{layout.startLabel} → {layout.endLabel} · {layout.duration}</span>}
                  </div>;
                })()}
              </div>;
            })}
            <svg className="ax-timeline-dependencies" width={gridWidth} height={timelineHeight} aria-hidden="true">
              {config.dependencies.map(edge => {
                const source = coordinates.get(edge.fromItemId), target = coordinates.get(edge.toItemId);
                if (!source || !target) return null;
                const control = Math.max(18, Math.abs(target.left - source.right) * .42);
                return <g key={edge.id}>
                  <path d={`M ${source.right} ${source.midY} C ${source.right + control} ${source.midY}, ${target.left - control} ${target.midY}, ${target.left} ${target.midY}`} />
                  <polygon points={`${target.left},${target.midY} ${target.left - 5.5},${target.midY - 3.5} ${target.left - 5.5},${target.midY + 3.5}`} />
                </g>;
              })}
            </svg>
          </div>
        </div>
      </div>
      {rows.length === 0 && <div className="ax-timeline-empty"><BarChart3 /><strong>{t('暂无排期记录', 'No timeline items yet')}</strong>
        {!readOnly && <button type="button" className="ax-date-primary" disabled={busy} onClick={() => createItem(t('新任务', 'New Task'))}>
          <Plus />{t('添加第一条排期', 'Add First Timeline Item')}
        </button>}
      </div>}
    </div>
    {!compact && !readOnly && <form className="ax-timeline-composer" onSubmit={event => {
      event.preventDefault();
      if (!composing.current && titleInput.current) createItem(titleInput.current.value);
    }}>
      <Plus /><input aria-label={t('新建时间轴项目', 'New timeline item')} placeholder={t('新建时间轴项目…', 'New timeline item…')}
        ref={titleInput} disabled={busy}
        onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
        onCompositionStart={() => { composing.current = true; }} onCompositionEnd={() => { composing.current = false; }} />
      <span>{t('拖动以移动或调整周期 · 双击空白行即可排期', 'Drag to move or resize · Double-click an empty lane to schedule')}</span>
    </form>}
    {!readOnly && context && contextItem && <WorkspaceContextMenu key={context.dependencies ? 'dependencies' : 'actions'}
      position={context.position} onClose={closeContext} label={contextItem.title}>
      {context.dependencies ? <>
        <button type="button" role="menuitem" onClick={() => setContext({ ...context, dependencies: false })}><ArrowLeft />{t('返回', 'Back')}</button>
        <hr />
        {items.filter(item => item.id !== contextItem.id).map(item => <button type="button" key={item.id} role="menuitem" disabled={busy}
          onClick={() => addDependency(contextItem.id, item.id)}><Link2 /><span>{item.title}</span></button>)}
        {items.length < 2 && <p className="ax-date-menu-empty">{t('暂无其他记录', 'No other items')}</p>}
      </> : <>
        <button type="button" role="menuitem" onClick={() => { onOpen(contextItem); closeContext(); }}>{t('打开项目详情', 'Open Item Details')}</button>
        {contextSpan && <>
          <hr />
          <button type="button" role="menuitem" disabled={busy} onClick={() => { shiftSpan(contextItem, contextSpan, 1, 1); closeContext(); }}>{t('后移 (+1 天)', 'Shift Later (+1 Day)')}</button>
          <button type="button" role="menuitem" disabled={busy} onClick={() => { shiftSpan(contextItem, contextSpan, -1, -1); closeContext(); }}>{t('前移 (-1 天)', 'Shift Earlier (-1 Day)')}</button>
          <button type="button" role="menuitem" disabled={busy} onClick={() => { shiftSpan(contextItem, contextSpan, 0, 3); closeContext(); }}>{t('延长周期 (+3 天)', 'Extend Duration (+3 Days)')}</button>
          <hr />
          <button type="button" role="menuitem" disabled={busy} onClick={() => setContext({ ...context, dependencies: true })}><Link2 />{t('添加依赖至…', 'Add Dependency To…')}<ChevronRight /></button>
          {config.dependencies.some(edge => edge.fromItemId === contextItem.id || edge.toItemId === contextItem.id) && <button type="button" role="menuitem" className="is-danger" disabled={busy}
            onClick={() => {
              void mutate(() => onConfig({ ...config, dependencies: config.dependencies.filter(edge => edge.fromItemId !== contextItem.id && edge.toItemId !== contextItem.id) }));
              closeContext();
            }}>{t('清除此项的依赖关系', 'Clear Dependencies on Item')}</button>}
        </>}
      </>}
    </WorkspaceContextMenu>}
  </section>;
}
