import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useWorkspaceStore } from '../../store';
import type { CSSProperties } from 'react';
import {
  AlignLeft, ArrowDown, ArrowUp, CalendarDays, Check, CheckSquare2, ChevronDown, ChevronRight,
  Circle, CircleAlert, CircleCheck, CircleChevronDown, CircleDashed, ExternalLink, Flag, Hash,
  Link2, Plus, Search, SquareFunction, Tag,
} from 'lucide-react';
import type { LucideIcon } from 'lucide-react';
import type { DatabaseViewProps, KanbanColumn, PropertySchema, PropertyType, PropertyValue, WorkspaceItem } from './domain';
import { activeFilterCount, activeView, newId, object, priorityColors, propertyValue, readProperty } from './domain';
import { priorityName, stageName } from './query';
import type { ItemGroup } from './query';
import { formatDueDate, useLocalToday } from './dates';
import { MenuRow, Popover, t } from './ui';
import { PropertyEditor, RelationCell } from './ItemDetail';
import { workspaceApi } from './api';
import { DeferredField } from './DeferredField';
import { ComputedCell, computedValue } from './ComputedCell';
import { summaryName, summaryOptions } from './summaries';
import './tableParity.css';

const propertyIcons: Record<PropertyType, LucideIcon> = {
  text: AlignLeft, number: Hash, select: CircleChevronDown, multiSelect: Tag,
  date: CalendarDays, checkbox: CheckSquare2, url: Link2,
};

// DatabaseV2DisplayModels uses brief column labels and the full names in the menu.
const shortLabels: Record<string, [string, string]> = {
  count: ['计数', 'COUNT'], count_values: ['已填', 'FILLED'], count_unique: ['唯一', 'UNIQUE'],
  empty: ['空值', 'EMPTY'], percent_filled: ['已填', 'FILLED'], percent_empty: ['空值', 'EMPTY'],
  checked: ['完成', 'DONE'], unchecked: ['待办', 'OPEN'], checked_percent: ['完成', 'DONE'],
  sum: ['求和', 'SUM'], average: ['均值', 'AVG'], median: ['中位', 'MED'],
  min: ['最小', 'MIN'], max: ['最大', 'MAX'], range: ['极差', 'RANGE'],
};

function summaryLabel(fn: string, raw: unknown, narrow: boolean) {
  if (fn === 'none') return narrow ? '—' : t('统计', 'Calculate');
  const summary = object(raw);
  const value = typeof summary.formattedValue === 'string' ? summary.formattedValue : computedValue(raw);
  const formatted = value == null ? '—' : String(value);
  if (narrow) return formatted;
  const names = shortLabels[fn];
  return (names ? t(...names) : summaryName(fn)) + ' ' + formatted;
}

function CheckMark({ checked }: { checked: boolean }) {
  return <span aria-hidden="true" className={'ax-table-mark' + (checked ? ' is-checked' : '')}>
    {checked && <Check size={10} strokeWidth={3.6} />}
  </span>;
}

function StageCell({ columns, item, disabled = false, move }: {
  columns: KanbanColumn[]; item: WorkspaceItem; disabled?: boolean; move: (id: string) => void;
}) {
  const stage = columns.find(column => column.id === item.columnId);
  const color = stage?.colorHex ?? '#8E8E93';
  const name = stage ? stageName(stage.name) : t('阶段', 'Stage');
  return <Popover disabled={disabled} className="ax-table-stage" width={150} menuClassName="ax-table-menu"
    title={t('状态', 'Status') + ' · ' + name}
    label={<span className="ax-table-stage-badge" style={{ backgroundColor: 'color-mix(in srgb, ' + color + ' 13%, transparent)' }}>
      <i className="ax-color-dot" style={{ backgroundColor: color }} /><span>{name}</span>
    </span>}>
    {close => columns.map(column => <MenuRow key={column.id} selected={column.id === item.columnId}
      onClick={() => { close(); move(column.id); }}>
      <i className="ax-color-dot" style={{ backgroundColor: column.colorHex }} />{stageName(column.name)}
    </MenuRow>)}
  </Popover>;
}

function PriorityCell({ priority, disabled = false, change }: { priority: number; disabled?: boolean; change: (value: number) => void }) {
  const color = (level: number) => level === 1 ? 'var(--ws-accent)' : priorityColors[level];
  const name = priority ? priorityName(priority) : t('无', 'None');
  return <Popover disabled={disabled} className="ax-table-priority" width={132} menuClassName="ax-table-menu"
    title={t('优先级', 'Priority') + ' · ' + name}
    label={priority ? <span style={{ color: color(priority) }}>{name}</span> : '—'}>
    {close => priorityColors.map((_, level) => <MenuRow key={level} selected={priority === level}
      onClick={() => { close(); change(level); }}>
      {level !== 0 && <i className="ax-color-dot" style={{ backgroundColor: color(level) }} />}
      {level ? priorityName(level) : t('无', 'None')}
    </MenuRow>)}
  </Popover>;
}

function TableProperty({ schema, value, disabled = false, onChange }: {
  schema: PropertySchema; value?: PropertyValue; disabled?: boolean; onChange: (value: PropertyValue | undefined) => void;
}) {
  const raw = readProperty(value);
  if (schema.type === 'checkbox') return <button type="button" disabled={disabled} className="ax-table-boolean" role="checkbox"
    aria-label={schema.name} aria-checked={raw === true} onClick={() => onChange(propertyValue('checkbox', raw !== true))}>
    <CheckMark checked={raw === true} />
  </button>;
  if (schema.type === 'select') {
    const selected = schema.options.find(option => option.id === raw);
    return <Popover disabled={disabled} className="ax-table-option" width={180} menuClassName="ax-table-menu" title={schema.name}
      label={selected ? <span style={{ color: selected.colorHex }}>{selected.label}</span> : '—'}>
      {close => <>
        <MenuRow onClick={() => { close(); onChange(undefined); }}>{t('清除', 'Clear')}</MenuRow>
        <hr />
        {schema.options.map(option => <MenuRow key={option.id} selected={option.id === raw}
          onClick={() => { close(); onChange(propertyValue('select', option.id)); }}>
          <i className="ax-color-dot" style={{ backgroundColor: option.colorHex }} />{option.label}
        </MenuRow>)}
      </>}
    </Popover>;
  }
  if (schema.type === 'multiSelect') {
    const selectedIds = Array.isArray(raw) ? raw as string[] : [];
    const chosen = schema.options.filter(option => selectedIds.includes(option.id));
    return <Popover disabled={disabled} className="ax-table-option is-multi" width={196} menuClassName="ax-table-menu" title={schema.name}
      label={chosen.length ? <span className="ax-multi-pills">{chosen.map(option => (
        <span key={option.id} className="ax-multi-pill" style={{ ['--pill-color' as string]: option.colorHex }}>
          <i className="ax-multi-pill-dot" />{option.label}
        </span>
      ))}</span> : '—'}>
      {schema.options.map(option => <MenuRow key={option.id} selected={selectedIds.includes(option.id)}
        onClick={() => onChange(propertyValue('multiSelect',
          selectedIds.includes(option.id) ? selectedIds.filter(id => id !== option.id) : [...selectedIds, option.id]))}>
        <i className="ax-color-dot" style={{ backgroundColor: option.colorHex }} />{option.label}
      </MenuRow>)}
    </Popover>;
  }
  if (schema.type === 'number' || schema.type === 'url' || schema.type === 'text') {
    return <DeferredField disabled={disabled} type={schema.type === 'url' ? 'url' : 'text'} aria-label={schema.name}
      inputMode={schema.type === 'number' ? 'decimal' : undefined} value={raw == null ? '' : String(raw)}
      validate={schema.type === 'number' ? text => !text.trim() || Number.isFinite(Number(text)) : undefined}
      onCommit={text => {
        if (schema.type !== 'number') onChange(propertyValue(schema.type, text));
        else if (!text.trim()) onChange(undefined);
        else if (Number.isFinite(Number(text))) onChange(propertyValue('number', Number(text)));
      }} />;
  }
  return <PropertyEditor schema={schema} value={value} disabled={disabled} onChange={onChange} />;
}

export function TableView(props: DatabaseViewProps & { searching?: boolean; summaries?: Record<string, unknown>; allItems?: WorkspaceItem[] }) {
  const { database, config, items, allItems, compact, readOnly = false, onOpen, onSave, onCreate, onMove, onConfig, onError, summaries = {} } = props;
  const workspaceRevision = useWorkspaceStore(state => state.revision);
  const activeSection = useWorkspaceStore(state => state.section);
  const today = useLocalToday();
  const hidden = activeView(config)?.hiddenPropertyKeys ?? [];
  const properties = database.properties.filter(value => value.isVisibleInTable && !hidden.includes('prop:' + value.id));
  const formulas = config.formulas.filter(value => value.isVisibleInTable && !hidden.includes('formula:' + value.id));
  const relations = config.relations.filter(value => value.isVisibleInTable && !hidden.includes('relation:' + value.id));
  const selfDbKey = database.id.toUpperCase();
  const externalTargetsKey = [...new Set(relations.map(r => r.targetDatabaseId).filter(id => id && id.toUpperCase() !== selfDbKey))].sort().join(',');
  const [externalPools, setExternalPools] = useState<Record<string, WorkspaceItem[]>>({});
  useEffect(() => {
    if (!externalTargetsKey) { setExternalPools({}); return; }
    if (scrollRef.current?.closest('[hidden]')) return;
    let cancelled = false;
    const targets = externalTargetsKey.split(',').filter(Boolean);
    void Promise.allSettled(targets.map(async (targetId) => [targetId.toUpperCase(), await workspaceApi.items(targetId)] as const))
      .then(results => {
        if (cancelled) return;
        const entries: [string, WorkspaceItem[]][] = [];
        for (const outcome of results) {
          if (outcome.status === 'fulfilled') entries.push([outcome.value[0], outcome.value[1]]);
        }
        setExternalPools(Object.fromEntries(entries));
      });
    return () => { cancelled = true; };
  }, [externalTargetsKey, workspaceRevision, activeSection]);
  const selfPool = allItems ?? items;
  const relationPools = useMemo<Record<string, WorkspaceItem[]>>(() => ({
    ...externalPools,
    [selfDbKey]: selfPool,
  }), [externalPools, selfDbKey, selfPool]);
  const relationMaps = useMemo<Record<string, Map<string, WorkspaceItem>>>(() => {
    const maps: Record<string, Map<string, WorkspaceItem>> = {};
    for (const [dbId, pool] of Object.entries(relationPools)) {
      maps[dbId] = new Map(pool.map(entry => [entry.id, entry]));
    }
    return maps;
  }, [relationPools]);
  const rollups = config.rollups.filter(value => value.isVisibleInTable && !hidden.includes('rollup:' + value.id));
  const stages = [...database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
  // The title column takes any extra space. Narrow tables scroll at their minimum width.
  const widths = [38, compact ? 205 : 258, 128, 100, 124,
    ...properties.map(() => 148), ...[...formulas, ...relations, ...rollups].map(() => 152)];
  const tracks = widths.map(width => width + 0.5);
  const total = tracks.reduce((sum, width) => sum + width, 0);
  const rowStyle: CSSProperties = {
    gridTemplateColumns: tracks.map((width, index) => index === 1 ? '1fr' : width + 'px').join(' '),
  };
  const grouped = config.groupBy.field !== 'none';
  const groups = grouped ? props.groups ?? [] : [];
  const sort = (field: string) => {
    const current = config.sortRules.find(rule => rule.field === field);
    const rules = current ? current.ascending ? config.sortRules.map(rule => rule.id === current.id ? { ...rule, ascending: false } : rule)
      : config.sortRules.filter(rule => rule.id !== current.id) : [{ id: newId(), field, ascending: true }, ...config.sortRules];
    void onConfig({ ...config, sortRules: rules }).catch(onError);
  };
  const header = (title: string, field: string, Icon: LucideIcon, tint?: string) => {
    const rule = config.sortRules.find(value => value.field === field);
    const SortIcon = rule?.ascending ? ArrowUp : ArrowDown;
    const content = <>
      <Icon size={13} strokeWidth={2.4} color={tint} aria-hidden="true" /><span>{title}</span>
      {rule && <SortIcon className="ax-table-sort" size={10} strokeWidth={2.8} aria-hidden="true" />}
    </>;
    if (field.startsWith('relation:')) return <span className="ax-table-heading" role="columnheader" key={field}>{content}</span>;
    return <button type="button" className="ax-table-heading" role="columnheader" onClick={() => sort(field)}
      aria-sort={rule ? rule.ascending ? 'ascending' : 'descending' : undefined} key={field}>{content}</button>;
  };
  const toggle = (item: WorkspaceItem) => { void onSave({ ...item, isCompleted: !item.isCompleted }).catch(onError); };
  const renderRow = (item: WorkspaceItem) => {
    const title = item.title || t('无标题', 'Untitled');
    const overdue = item.dueDate != null && !item.isCompleted && item.dueDate < (item.hasTime ? Date.now() / 1000 : today);
    return <div role="row" key={item.id} style={rowStyle} className="ax-table-row"
      tabIndex={0} aria-label={title} aria-keyshortcuts={readOnly ? undefined : 'Space Enter'}
      onKeyDown={event => {
        if (readOnly || event.target !== event.currentTarget || event.nativeEvent.isComposing || event.keyCode === 229 || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
        if (event.key === ' ') { event.preventDefault(); toggle(item); }
        if (event.key === 'Enter') { event.preventDefault(); onOpen(item); }
      }}>
      <button type="button" disabled={readOnly} className="ax-table-check" role="checkbox" aria-checked={item.isCompleted}
        aria-label={item.isCompleted ? t('将「' + title + '」标记为未完成', 'Mark ' + title + ' incomplete')
          : t('将「' + title + '」标记为已完成', 'Mark ' + title + ' complete')} onClick={() => { if (!readOnly) toggle(item); }}>
        <CheckMark checked={item.isCompleted} />
      </button>
      <button type="button" disabled={readOnly} className={'ax-table-title' + (item.isCompleted ? ' is-completed' : '') + (config.wrapTableCells ? ' wrap' : '')}
        onClick={() => onOpen(item)}>
        {item.isFlagged && <Flag size={10} className="is-flagged" fill="currentColor" />}<span>{title}</span>
      </button>
      <div role="cell" className="ax-table-cell ax-table-picker">
        <StageCell columns={stages} item={item} disabled={readOnly} move={columnId => { void onMove(item.id, columnId).catch(onError); }} />
      </div>
      <div role="cell" className="ax-table-cell ax-table-picker">
        <PriorityCell priority={item.priority} disabled={readOnly} change={priority => { void onSave({ ...item, priority }).catch(onError); }} />
      </div>
      <button type="button" disabled={readOnly} role="cell" className={'ax-table-cell ax-date-cell' + (overdue ? ' is-danger' : item.dueDate == null ? ' is-empty' : '')}
        onClick={() => onOpen(item)}><span>{item.dueDate == null ? '—' : formatDueDate(item.dueDate, item.hasTime, today)}</span></button>
      {properties.map(schema => <div role="cell" className="ax-table-cell ax-editable-cell" key={schema.id}>
        <TableProperty schema={schema} value={item.propertyValues[schema.id]} disabled={readOnly} onChange={value => {
          const propertyValues = { ...item.propertyValues };
          if (value === undefined) delete propertyValues[schema.id]; else propertyValues[schema.id] = value;
          void onSave({ ...item, propertyValues }).catch(onError);
        }} />
      </div>)}
      {formulas.map(formula => <div className="ax-table-cell ax-table-formula" role="cell" key={formula.id} title={formula.expression}>
        <ComputedCell fieldKey={'formula:' + formula.id} item={item} expression={formula.expression} format={formula.format} revision={config.updatedAt} />
      </div>)}
      {relations.map(relation => <div className="ax-table-cell" role="cell" key={relation.id}>
        <RelationCell relation={relation} item={item} config={config} disabled={readOnly} onConfig={onConfig} onError={onError}
          itemsPool={relationPools[relation.targetDatabaseId.toUpperCase()] ?? []}
          itemsById={relationMaps[relation.targetDatabaseId.toUpperCase()]} />
      </div>)}
      {rollups.map(rollup => <div className="ax-table-cell ax-table-rollup" role="cell" key={rollup.id}>
        <ComputedCell fieldKey={'rollup:' + rollup.id} item={item} expression={'prop(' + JSON.stringify(rollup.name) + ')'} revision={config.updatedAt} />
      </div>)}
    </div>;
  };
  const footer = (field: string, fallback: string, name: string) => {
    const fn = config.columnSummaries[field] ?? fallback;
    const narrow = field === 'builtin:isCompleted';
    const label = summaryLabel(fn, summaries[field], narrow);
    return <Popover key={field} className={'ax-summary-cell' + (narrow ? ' is-narrow' : '') + (fn === 'none' ? ' is-empty' : '')}
      width={156} menuClassName="ax-table-menu" title={name + ' · ' + label} label={<span>{label}</span>}>
      {close => summaryOptions.map(option => <MenuRow key={option} selected={fn === option} onClick={() => {
        close();
        void onConfig({ ...config, columnSummaries: { ...config.columnSummaries, [field]: option } }).catch(onError);
      }}>{summaryName(option)}</MenuRow>)}
    </Popover>;
  };
  const scrollRef = useRef<HTMLDivElement>(null);
  const windowEnabled = !grouped && !config.wrapTableCells && items.length > 80;
  const ROW_HEIGHT = 36;
  const HEADER_HEIGHT = 32;
  const OVERSCAN = 15;
  const [windowRange, setWindowRange] = useState({ start: 0, end: 80 });
  useLayoutEffect(() => {
    if (!windowEnabled) return;
    const container = scrollRef.current;
    if (!container) return;
    const updateRange = () => {
      const viewport = container.clientHeight || 600;
      const totalHeight = items.length * ROW_HEIGHT;
      const trailingHeight = (readOnly ? 0 : 35) + 30;
      const maxScrollTop = Math.max(0, HEADER_HEIGHT + totalHeight + trailingHeight - viewport);
      if (container.scrollTop > maxScrollTop) {
        container.scrollTop = maxScrollTop;
      }
      const rawTop = Math.max(0, container.scrollTop - HEADER_HEIGHT);
      const maxDataTop = Math.max(0, totalHeight - viewport);
      const top = Math.min(rawTop, maxDataTop);
      const end = Math.min(items.length, Math.ceil((top + viewport) / ROW_HEIGHT) + OVERSCAN);
      const start = Math.min(end, Math.max(0, Math.floor(top / ROW_HEIGHT) - OVERSCAN));
      setWindowRange(prev => prev.start === start && prev.end === end ? prev : { start, end });
    };
    updateRange();
    container.addEventListener('scroll', updateRange, { passive: true });
    const observer = new ResizeObserver(updateRange);
    observer.observe(container);
    return () => { container.removeEventListener('scroll', updateRange); observer.disconnect(); };
  }, [windowEnabled, items.length, readOnly]);
  const safeEnd = windowEnabled ? Math.min(items.length, windowRange.end) : items.length;
  const safeStart = windowEnabled ? Math.min(safeEnd, Math.max(0, windowRange.start)) : 0;
  const visibleItems = windowEnabled ? items.slice(safeStart, safeEnd) : items;
  const topSpacer = windowEnabled ? safeStart * ROW_HEIGHT : 0;
  const bottomSpacer = windowEnabled ? Math.max(0, items.length - safeEnd) * ROW_HEIGHT : 0;
  const completed = t('完成状态', 'Completion'), title = t('标题', 'Title'), status = t('状态', 'Status');
  const priority = t('优先级', 'Priority'), dueDate = t('截止日期', 'Due Date');
  return <div ref={scrollRef} className="ax-table-scroll ax-v2-grid"><div className={'ax-table' + (config.wrapTableCells ? ' is-wrapped' : '')} role="table" aria-label={database.title} style={{ minWidth: total }}>
    <div role="row" className="ax-table-header" style={rowStyle}>
      <span className="ax-table-heading" role="columnheader" aria-label={completed}><CircleCheck size={13} strokeWidth={2.4} /></span>
      {header(title, 'builtin:title', AlignLeft)}{header(status, 'builtin:status', CircleDashed)}
      {header(priority, 'builtin:priority', CircleAlert)}{header(dueDate, 'builtin:dueDate', CalendarDays)}
      {properties.map(property => header(property.name, 'prop:' + property.id, propertyIcons[property.type] ?? AlignLeft))}
      {formulas.map(formula => header(formula.name, 'formula:' + formula.id, SquareFunction, 'var(--ws-accent)'))}
      {relations.map(relation => header(relation.name, 'relation:' + relation.id, ExternalLink, 'var(--ws-accent)'))}
      {rollups.map(rollup => header(rollup.name, 'rollup:' + rollup.id, Search, 'var(--ax-table-purple)'))}
    </div>
    {grouped ? groups.map(group => <div className="ax-table-group" key={group.key}>
      <GroupHeader group={group} config={config} onConfig={onConfig} onError={onError} />
      {!group.collapsed && <>{group.items.map(renderRow)}{!readOnly && group.assignable !== false && <GroupCreator group={group} onCreate={onCreate} onError={onError} />}</>}
    </div>) : <>
      {!items.length && <p className="ax-table-empty">
        {props.searching || activeFilterCount(config) > 0
          ? t('暂无匹配的记录，请调整搜索或筛选条件。', 'No matching records. Adjust your search or filters.')
          : readOnly ? t('暂无记录。', 'No records yet.')
          : t('暂无记录，点击下方 + 新建行 开始添加。', 'No records yet. Click + New row below to get started.')}
      </p>}
      {topSpacer > 0 && <div style={{ height: topSpacer }} aria-hidden="true" />}
      {visibleItems.map(renderRow)}
      {bottomSpacer > 0 && <div style={{ height: bottomSpacer }} aria-hidden="true" />}
      {!readOnly && <GroupCreator onCreate={onCreate} onError={onError} />}
    </>}
    <div className="ax-table-footer" role="row" style={rowStyle}>
      {footer('builtin:isCompleted', 'checked_percent', completed)}{footer('builtin:title', 'count', title)}
      {footer('builtin:status', 'none', status)}{footer('builtin:priority', 'none', priority)}{footer('builtin:dueDate', 'count_values', dueDate)}
      {properties.map(property => footer('prop:' + property.id, property.type === 'number' ? 'sum' : 'none', property.name))}
      {formulas.map(formula => footer('formula:' + formula.id, 'average', formula.name))}
      {relations.map(relation => footer('relation:' + relation.id, 'count_values', relation.name))}
      {rollups.map(rollup => footer('rollup:' + rollup.id, 'none', rollup.name))}
    </div>
  </div></div>;
}

export function GroupHeader({ group, config, onConfig, onError }: {
  group: ItemGroup; config: DatabaseViewProps['config']; onConfig: DatabaseViewProps['onConfig']; onError: DatabaseViewProps['onError'];
}) {
  const percent = group.items.length ? Math.round(group.items.filter(item => item.isCompleted).length / group.items.length * 100) : 0;
  return <button type="button" className="ax-group-header" aria-expanded={!group.collapsed} onClick={() => {
    const collapsed = config.groupBy.collapsedGroupKeys;
    void onConfig({ ...config, groupBy: { ...config.groupBy, collapsedGroupKeys: group.collapsed ? collapsed.filter(key => key !== group.key) : [...collapsed, group.key] } }).catch(onError);
  }}>{group.collapsed ? <ChevronRight size={12} /> : <ChevronDown size={12} />}<Circle size={8} fill={group.colorHex} color={group.colorHex} />
    <strong>{group.title}</strong><span className="ax-count-badge" style={{ color: group.colorHex }}>{group.items.length}</span>
    {group.items.length > 0 && <span className="ax-muted">{t('已完成 ', '')}{percent}{t('%', '% done')}</span>}</button>;
}

export function GroupCreator({ group, onCreate, onError }: { group?: ItemGroup; onCreate: DatabaseViewProps['onCreate']; onError: DatabaseViewProps['onError'] }) {
  const [title, setTitle] = useState('');
  return <form className="ax-table-creator" onSubmit={event => {
    event.preventDefault();
    if (!title.trim()) return;
    setTitle('');
    void onCreate({ ...group?.defaults, title: title.trim() }).catch(error => {
      setTitle(current => current || title);
      onError(error);
    });
  }}>
    <Plus size={12} strokeWidth={2.6} /><input value={title} onChange={event => setTitle(event.target.value)}
      onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.keyCode === 229)) event.preventDefault(); }}
      aria-label={group ? undefined : t('新记录标题', 'New record title')}
      placeholder={group ? t('在「' + group.title + '」中新建…', 'New in ' + group.title + '…') : t('新建行…', 'New row…')} />
  </form>;
}
