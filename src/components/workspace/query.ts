import type { DatabaseConfig, WorkspaceDatabase, WorkspaceItem, WorkspaceItemGroup } from './domain';
import type { WorkspaceGroup } from './api';
import { addDays, startOfDay } from './dates';
import { propertyText, propertyValue, readProperty, priorityColors } from './domain';
import { t } from './ui';

export type ItemGroup = WorkspaceItemGroup;
export function projectedGroups(groups: WorkspaceGroup[], items: WorkspaceItem[], config: DatabaseConfig): ItemGroup[] {
  const rows = new Map(items.map(item => [item.id, item]));
  return groups.map(group => {
    const defaults: Partial<WorkspaceItem> = {};
    if (group.stageColumnId) defaults.columnId = group.stageColumnId;
    if (group.groupPriority != null) defaults.priority = group.groupPriority;
    if (group.defaultPropertyAssignment) defaults.propertyValues = { [group.defaultPropertyAssignment.propertyId]: group.defaultPropertyAssignment.value };
    if (group.key.startsWith('tag:')) defaults.tags = group.key === 'tag:_none' ? [] : [group.key.slice(4)];
    if (group.key.startsWith('comp:')) defaults.isCompleted = group.key === 'comp:done';
    if (group.key === 'date:today') defaults.dueDate = startOfDay();
    if (group.key === 'date:tomorrow') defaults.dueDate = addDays(startOfDay(), 1);
    if (group.key === 'date:none') defaults.dueDate = null;
    const labels: Record<string, string> = { all: t('全部项目', 'All Items'), 'comp:open': t('进行中', 'In Progress'), 'comp:done': t('已完成', 'Completed'),
      'tag:_none': t('无标签', 'No Tags'), 'date:overdue': t('已逾期', 'Overdue'), 'date:today': t('今天', 'Today'), 'date:tomorrow': t('明天', 'Tomorrow'),
      'date:next7': t('未来七天', 'Next 7 Days'), 'date:later': t('以后', 'Later'), 'date:none': t('无日期', 'No Date') };
    const title = group.key.startsWith('priority:') ? priorityName(Number(group.key.slice(9))) : labels[group.key] ?? stageName(group.title);
    return { key: group.key, title, colorHex: group.colorHex, items: group.items.map(item => rows.get(item.id) ?? item),
      collapsed: config.groupBy.collapsedGroupKeys.includes(group.key), defaults };
  });
}
/** Presentation grouping only. Filtering, sorting, formulas and persistence are supplied by the core query. */
export function groupItems(items: WorkspaceItem[], database: WorkspaceDatabase, config: DatabaseConfig): ItemGroup[] {
  const spec = config.groupBy;
  const make = (key: string, title: string, colorHex: string, rows: WorkspaceItem[], defaults?: Partial<WorkspaceItem>): ItemGroup =>
    ({ key, title, colorHex, items: rows, collapsed: spec.collapsedGroupKeys.includes(key), defaults });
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
    return keys.map(key => makeProp(key || '_empty', key || t('空', 'Empty'), '#007AFF',
      items.filter(item => propertyText(item.propertyValues[id], schema) === key)));
  }
  if (spec.field.startsWith('dueDate')) {
    const scale = spec.field.split(':')[1] || 'relative';
    const today = new Date(); today.setHours(0, 0, 0, 0);
    const tomorrow = new Date(today); tomorrow.setDate(tomorrow.getDate() + 1);
    const afterTomorrow = new Date(tomorrow); afterTomorrow.setDate(afterTomorrow.getDate() + 1);
    const next8 = new Date(today); next8.setDate(next8.getDate() + 8);
    if (scale === 'relative') {
      const defs: [string, string, string, (item: WorkspaceItem) => boolean, number?][] = [
        ['overdue', t('已逾期', 'Overdue'), '#FF3B30', item => item.dueDate != null && item.dueDate < +today / 1000 && !item.isCompleted],
        ['today', t('今天', 'Today'), '#E5A900', item => item.dueDate != null && item.dueDate >= +today / 1000 && item.dueDate < +tomorrow / 1000, +today / 1000],
        ['tomorrow', t('明天', 'Tomorrow'), '#FF9500', item => item.dueDate != null && item.dueDate >= +tomorrow / 1000 && item.dueDate < +afterTomorrow / 1000, +tomorrow / 1000],
        ['next7', t('未来七天', 'Next 7 Days'), '#007AFF', item => item.dueDate != null && item.dueDate < +next8 / 1000 && (item.dueDate >= +afterTomorrow / 1000 || (item.isCompleted && item.dueDate < +today / 1000))],
        ['later', t('以后', 'Later'), '#34C759', item => item.dueDate != null && item.dueDate >= +next8 / 1000],
        ['none', t('无日期', 'No Date'), '#8E8E93', item => item.dueDate == null],
      ];
      const groups = defs.map(([key, title, color, predicate, dueDate]) => make('date:' + key, title, color, items.filter(predicate), { dueDate }));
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
    const groups = keys.map(key => make('date:' + key, key, '#007AFF', items.filter(item => dateKey(item) === key)));
    const none = items.filter(item => item.dueDate == null);
    if (none.length) groups.push(make('date:none', t('无日期', 'No Date'), '#8E8E93', none));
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
