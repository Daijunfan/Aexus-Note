import type { DatabaseConfig, WorkspaceDatabase, WorkspaceItem, WorkspaceItemGroup } from './domain';
import type { WorkspaceGroup } from './api';
import { addDays, startOfDay } from './dates';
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
      if (isEmptyPropertyAssignable) {
        defaults.propertyValues = { ...(defaults.propertyValues ?? {}), [propId]: null as never };
      }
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
