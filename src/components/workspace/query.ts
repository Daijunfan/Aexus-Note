import type { DatabaseConfig, WorkspaceDatabase, WorkspaceItem, WorkspaceItemGroup } from './domain';
import type { WorkspaceGroup } from './api';
import { addDays, startOfDay } from './dates';
import { propertyText, propertyValue, readProperty, priorityColors } from './domain';
import { t } from './ui';

export type ItemGroup = WorkspaceItemGroup;
function parseExactDateKey(key: string): number | null {
  const match = /^date:(\d{4})-(\d{2})-(\d{2})$/.exec(key);
  if (!match) return null;
  const year = Number(match[1]), month = Number(match[2]), day = Number(match[3]);
  const parsed = new Date(year, month - 1, day);
  if (parsed.getFullYear() !== year || parsed.getMonth() !== month - 1 || parsed.getDate() !== day) return null;
  return +parsed / 1000;
}
function hasDefaults(defaults: Partial<WorkspaceItem>): boolean {
  return Object.keys(defaults).length > 0;
}
export function projectedGroups(groups: WorkspaceGroup[], items: WorkspaceItem[], config: DatabaseConfig, database?: WorkspaceDatabase): ItemGroup[] {
  const rows = new Map(items.map(item => [item.id, item]));
  return groups.map(group => {
    const defaults: Partial<WorkspaceItem> = {};
    if (group.stageColumnId) defaults.columnId = group.stageColumnId;
    if (group.groupPriority != null) defaults.priority = group.groupPriority;
    if (group.defaultPropertyAssignment) defaults.propertyValues = { [group.defaultPropertyAssignment.propertyId]: group.defaultPropertyAssignment.value };
    if (group.key.startsWith('tag:')) defaults.tags = group.key === 'tag:_none' ? [] : [group.key.slice(4)];
    if (group.key.startsWith('comp:')) defaults.isCompleted = group.key === 'comp:done';
    if (group.key === 'date:today') defaults.dueDate = startOfDay();
    else if (group.key === 'date:tomorrow') defaults.dueDate = addDays(startOfDay(), 1);
    else if (group.key === 'date:next7') defaults.dueDate = addDays(startOfDay(), 2);
    else if (group.key === 'date:later') defaults.dueDate = addDays(startOfDay(), 8);
    else if (group.key === 'date:none') defaults.dueDate = null;
    else {
      const exact = parseExactDateKey(group.key);
      if (exact !== null) defaults.dueDate = exact;
    }
    let isEmptyPropertyAssignable = false;
    if (group.key.startsWith('prop:') && group.key.endsWith(':_empty')) {
      const propId = group.key.slice(5, -7);
      const schema = database?.properties.find(property => property.id === propId);
      isEmptyPropertyAssignable = schema?.type === 'select' || schema?.type === 'multiSelect';
    }
    const assignable = group.key === 'all' || hasDefaults(defaults) || isEmptyPropertyAssignable;
    const labels: Record<string, string> = { all: t('全部项目', 'All Items'), 'comp:open': t('进行中', 'In Progress'), 'comp:done': t('已完成', 'Completed'),
      'tag:_none': t('无标签', 'No Tags'), 'date:overdue': t('已逾期', 'Overdue'), 'date:today': t('今天', 'Today'), 'date:tomorrow': t('明天', 'Tomorrow'),
      'date:next7': t('未来七天', 'Next 7 Days'), 'date:later': t('以后', 'Later'), 'date:earlier': t('更早', 'Earlier'), 'date:none': t('无日期', 'No Date') };
    const formatPropertyGroupTitle = (key: string, fallback: string): string => {
      if (!key.startsWith('prop:')) return fallback;
      if (key.endsWith(':_empty')) {
        if (fallback === 'Empty') return t('空', 'Empty');
        if (fallback.startsWith('No ')) return t('无' + fallback.slice(3), fallback);
      }
      if (key.endsWith(':true') && fallback.endsWith(': Yes')) return fallback.slice(0, -5) + ': ' + t('是', 'Yes');
      if (key.endsWith(':false') && fallback.endsWith(': No')) return fallback.slice(0, -4) + ': ' + t('否', 'No');
      return fallback;
    };
    const title = group.key.startsWith('priority:')
      ? priorityName(Number(group.key.slice(9)))
      : labels[group.key] ?? (group.key.startsWith('prop:') ? formatPropertyGroupTitle(group.key, group.title) : stageName(group.title));
    const groupRows = Array.isArray(group.itemIds)
      ? group.itemIds.map(id => rows.get(id)).filter((item): item is WorkspaceItem => !!item)
      : (group.items ?? []).map(item => rows.get(item.id) ?? item);
    return { key: group.key, title, colorHex: group.colorHex, items: groupRows,
      collapsed: config.groupBy.collapsedGroupKeys.includes(group.key), defaults, assignable };
  });
}
/** Presentation grouping only. Filtering, sorting, formulas and persistence are supplied by the core query. */
export function groupItems(items: WorkspaceItem[], database: WorkspaceDatabase, config: DatabaseConfig): ItemGroup[] {
  const spec = config.groupBy;
  const make = (key: string, title: string, colorHex: string, rows: WorkspaceItem[], defaults?: Partial<WorkspaceItem>, assignable = true): ItemGroup =>
    ({ key, title, colorHex, items: rows, collapsed: spec.collapsedGroupKeys.includes(key), defaults, assignable });
  const visible = (groups: ItemGroup[]) => groups.filter(group => !spec.hideEmptyGroups || group.items.length > 0);
  if (!spec.field || spec.field === 'none') return [make('all', t('全部项目', 'All Items'), database.colorHex, items)];
  if (spec.field === 'status') {
    const cols = [...database.columns].sort((a, b) => a.sortOrder - b.sortOrder);
    if (!spec.ascending) cols.reverse();
    return visible(cols.map(col => make('status:' + col.id, stageName(col.name), col.colorHex,
      items.filter(item => item.columnId === col.id), { columnId: col.id, isCompleted: col.isCompletedStage })));
  }
  if (spec.field === 'priority') {
    const levels = spec.ascending ? [3, 2, 1, 0] : [0, 1, 2, 3];
    return visible(levels.map(level => make('priority:' + level, priorityName(level), priorityColors[level],
      items.filter(item => item.priority === level), { priority: level })));
  }
  if (spec.field === 'isCompleted') {
    const groups = [
      make('comp:open', t('进行中', 'In Progress'), '#007AFF', items.filter(item => !item.isCompleted), { isCompleted: false }),
      make('comp:done', t('已完成', 'Completed'), '#34C759', items.filter(item => item.isCompleted), { isCompleted: true }),
    ];
    return visible(spec.ascending ? groups : groups.reverse());
  }
  if (spec.field === 'tags') {
    const tags = [...new Set(items.flatMap(item => item.tags))].sort((a, b) => a.localeCompare(b));
    if (!spec.ascending) tags.reverse();
    const groups = tags.map(tag => make('tag:' + tag, '#' + tag, '#5856D6', items.filter(item => item.tags.includes(tag)), { tags: [tag] }));
    const empty = items.filter(item => !item.tags.length);
    if (empty.length) groups.push(make('tag:_none', t('无标签', 'No Tags'), '#8E8E93', empty));
    return groups;
  }
  if (spec.field.startsWith('prop:')) {
    const id = spec.field.slice(5), schema = database.properties.find(value => value.id === id);
    if (!schema) return [make('all', t('全部项目', 'All Items'), database.colorHex, items)];
    const makeProp = (key: string, label: string, color: string, rows: WorkspaceItem[], value?: string | boolean | string[]) =>
      make('prop:' + id + ':' + key, label, color, rows, value === undefined ? {} : { propertyValues: { [id]: propertyValue(schema.type, value) } });
    if (schema.type === 'select' || schema.type === 'multiSelect') {
      const options = spec.ascending ? schema.options : [...schema.options].reverse();
      const groups = options.map(option => makeProp(option.id, option.label, option.colorHex, items.filter(item => {
        const value = readProperty(item.propertyValues[id]); return Array.isArray(value) ? value.includes(option.id) : value === option.id;
      }), schema.type === 'multiSelect' ? [option.id] : option.id));
      groups.push(makeProp('_empty', t('未选择', 'Unassigned'), '#8E8E93', items.filter(item => {
        const value = readProperty(item.propertyValues[id]); return value === null || (Array.isArray(value) && !value.length);
      })));
      return visible(groups);
    }
    if (schema.type === 'checkbox') {
      const groups = [true, false].map(flag => makeProp(String(flag), schema.name + ': ' + (flag ? t('是', 'Yes') : t('否', 'No')),
        flag ? '#34C759' : '#8E8E93', items.filter(item => Boolean(readProperty(item.propertyValues[id])) === flag), flag));
      return visible(spec.ascending ? groups : groups.reverse());
    }
    const keys = [...new Set(items.map(item => propertyText(item.propertyValues[id], schema)))].sort();
    if (!spec.ascending) keys.reverse();
    return keys.map(key => make('prop:' + id + ':' + (key || '_empty'), key || t('空', 'Empty'), '#007AFF',
      items.filter(item => propertyText(item.propertyValues[id], schema) === key), {}, false));
  }
  if (spec.field.startsWith('dueDate')) {
    const scale = spec.field.split(':')[1] || 'relative';
    const today = new Date(); today.setHours(0, 0, 0, 0);
    const tomorrow = new Date(today); tomorrow.setDate(tomorrow.getDate() + 1);
    const afterTomorrow = new Date(tomorrow); afterTomorrow.setDate(afterTomorrow.getDate() + 1);
    const next8 = new Date(today); next8.setDate(next8.getDate() + 8);
    if (scale === 'relative') {
      const defs: [string, string, string, (item: WorkspaceItem) => boolean, number | null | undefined, boolean, boolean][] = [
        ['overdue', t('已逾期', 'Overdue'), '#FF3B30', item => item.dueDate != null && item.dueDate < +today / 1000 && !item.isCompleted, undefined, false, false],
        ['today', t('今天', 'Today'), '#E5A900', item => item.dueDate != null && item.dueDate >= +today / 1000 && item.dueDate < +tomorrow / 1000, +today / 1000, false, true],
        ['tomorrow', t('明天', 'Tomorrow'), '#FF9500', item => item.dueDate != null && item.dueDate >= +tomorrow / 1000 && item.dueDate < +afterTomorrow / 1000, +tomorrow / 1000, false, true],
        ['next7', t('未来七天', 'Next 7 Days'), '#007AFF', item => item.dueDate != null && item.dueDate >= +afterTomorrow / 1000 && item.dueDate < +next8 / 1000, +afterTomorrow / 1000, false, true],
        ['later', t('以后', 'Later'), '#34C759', item => item.dueDate != null && item.dueDate >= +next8 / 1000, +next8 / 1000, false, true],
        ['earlier', t('更早', 'Earlier'), '#8E8E93', item => item.dueDate != null && item.dueDate < +today / 1000 && item.isCompleted, undefined, true, false],
        ['none', t('无日期', 'No Date'), '#8E8E93', item => item.dueDate == null, null, false, true],
      ];
      const groups = defs.flatMap(([key, title, color, predicate, dueDate, onlyNonEmpty, assignable]) => {
        const rows = items.filter(predicate);
        return onlyNonEmpty && !rows.length ? [] : [make('date:' + key, title, color, rows, dueDate === undefined ? {} : { dueDate }, assignable)];
      });
      return visible(spec.ascending ? groups : groups.reverse());
    }
    const dateKey = (item: WorkspaceItem) => {
      if (item.dueDate == null) return '';
      const date = new Date(item.dueDate * 1000), y = date.getFullYear(), m = String(date.getMonth() + 1).padStart(2, '0');
      if (scale === 'year') return String(y);
      if (scale === 'month') return y + '-' + m;
      if (scale === 'week') {
        const first = new Date(y, 0, 1), current = new Date(y, date.getMonth(), date.getDate());
        const day = (Date.UTC(current.getFullYear(), current.getMonth(), current.getDate()) - Date.UTC(y, 0, 1)) / 86400000;
        return y + '-W' + String(Math.ceil((day + first.getDay() + 1) / 7)).padStart(2, '0');
      }
      return y + '-' + m + '-' + String(date.getDate()).padStart(2, '0');
    };
    const keys = [...new Set(items.map(dateKey).filter(Boolean))].sort();
    if (!spec.ascending) keys.reverse();
    const groups = keys.map(key => {
      const exact = parseExactDateKey('date:' + key);
      return make('date:' + key, key, '#007AFF', items.filter(item => dateKey(item) === key), exact !== null ? { dueDate: exact } : {}, exact !== null);
    });
    const none = items.filter(item => item.dueDate == null);
    if (none.length) groups.push(make('date:none', t('无日期', 'No Date'), '#8E8E93', none, { dueDate: null }, true));
    return groups;
  }
  return [make('all', t('全部项目', 'All Items'), database.colorHex, items)];
}
export function stageName(name: string): string {
  const labels: Record<string, string> = { 'To Do': t('待办', 'To Do'), 'In Progress': t('进行中', 'In Progress'), Done: t('已完成', 'Done') };
  return labels[name] ?? name;
}
export function priorityName(priority: number): string {
  return [t('无优先级', 'No Priority'), t('低', 'Low'), t('中', 'Medium'), t('高', 'High')][priority] ?? '';
}
export function fieldOptions(database: WorkspaceDatabase, config: DatabaseConfig): { value: string; label: string }[] {
  return [
    { value: 'builtin:title', label: t('标题', 'Title') }, { value: 'builtin:status', label: t('状态', 'Status') },
    { value: 'builtin:priority', label: t('优先级', 'Priority') }, { value: 'builtin:dueDate', label: t('截止日期', 'Due Date') },
    { value: 'builtin:isCompleted', label: t('已完成', 'Completed') }, { value: 'builtin:isFlagged', label: t('标旗', 'Flagged') },
    { value: 'builtin:tags', label: t('标签', 'Tags') }, { value: 'builtin:createdAt', label: t('创建时间', 'Created') },
    { value: 'builtin:updatedAt', label: t('更新时间', 'Updated') },
    ...database.properties.map(property => ({ value: 'prop:' + property.id, label: property.name })),
    ...config.formulas.map(formula => ({ value: 'formula:' + formula.id, label: formula.name })),
    ...config.relations.map(relation => ({ value: 'relation:' + relation.id, label: relation.name })),
    ...config.rollups.map(rollup => ({ value: 'rollup:' + rollup.id, label: rollup.name })),
  ];
}
