import { useRef, useState } from 'react';
import { withWorkspaceWriteBarrier } from '../../store';
import { assertWorkspaceGeneration, workspaceGeneration } from './lifecycle';
import { writeText } from '@tauri-apps/plugin-clipboard-manager';
import { save as saveDialog } from '@tauri-apps/plugin-dialog';
import { writeTextFile } from '@tauri-apps/plugin-fs';
import { ArrowUpDown, Check, Copy, FolderTree, ListFilter, PanelsTopLeft, MoreHorizontal, Plus, Search, Settings2, Sigma, Sparkles, Trash2, X } from 'lucide-react';
import type { DatabaseConfig, FilterGroup, FilterRule, WorkspaceDatabase } from './domain';
import { activeView, emptyFilter, emptyGroup, newId } from './domain';
import { fieldOptions, priorityName, stageName } from './query';
import { IconButton, MenuRow, Popover, Select, t } from './ui';
import { workspaceApi } from './api';
import { SchemaDialog } from './SchemaDialog';
import { summaryName, summaryOptions } from './summaries';
import { DeferredField } from './DeferredField';

const operators = [
  ['contains', '包含', 'contains'], ['not_contains', '不包含', 'does not contain'], ['is', '等于', 'is'],
  ['is_not', '不等于', 'is not'], ['starts_with', '开头为', 'starts with'], ['ends_with', '结尾为', 'ends with'],
  ['empty', '为空', 'is empty'], ['not_empty', '不为空', 'is not empty'], ['gt', '大于', '>'], ['gte', '大于或等于', '≥'],
  ['lt', '小于', '<'], ['lte', '小于或等于', '≤'], ['before', '早于', 'before'], ['after', '晚于', 'after'],
  ['on_or_before', '不晚于', 'on or before'], ['on_or_after', '不早于', 'on or after'],
];
function activeRules(group: FilterGroup): number {
  return group.rules.filter(rule => rule.isEnabled).length + group.subgroups.reduce((count, child) => count + activeRules(child), 0);
}
function RuleEditor({ rule, database, config, onChange, onDelete }: {
  rule: FilterRule; database: WorkspaceDatabase; config: DatabaseConfig; onChange: (rule: FilterRule) => void; onDelete: () => void;
}) {
  const options = fieldOptions(database, config);
  const field = rule.field.replace('builtin:', '');
  const choices = field === 'status' ? database.columns.map(col => ({ value: col.name, label: stageName(col.name), color: col.colorHex }))
    : field === 'priority' ? ['None', 'Low', 'Medium', 'High'].map((value, index) => ({ value, label: priorityName(index) }))
    : ['isCompleted', 'isFlagged'].includes(field) ? [{ value: 'true', label: t('是', 'Yes') }, { value: 'false', label: t('否', 'No') }]
    : field.startsWith('prop:') ? database.properties.find(value => value.id === field.slice(5))?.options.map(option => ({ value: option.label, label: option.label })) : undefined;
  return <div className="ax-filter-rule">
    <Select value={rule.field} options={options} onChange={value => onChange({ ...rule, field: value })} label={t('字段', 'Field')} />
    <Select value={rule.op} options={operators.map(([value, zh, en]) => ({ value, label: t(zh, en) }))}
      onChange={value => onChange({ ...rule, op: value })} label={t('比较方式', 'Operator')} />
    {!['empty', 'not_empty'].includes(rule.op) && (choices?.length
      ? <Select value={rule.value} options={choices} onChange={value => onChange({ ...rule, value })} label={t('比较值', 'Value')} />
      : <DeferredField value={rule.value} placeholder={field === 'dueDate' ? 'YYYY-MM-DD / today' : t('输入值…', 'Value…')}
        onCommit={value => onChange({ ...rule, value })} />)}
    <IconButton icon={X} label={t('移除条件', 'Remove rule')} onClick={onDelete} />
  </div>;
}
function FilterEditor({ group, database, config, onChange, nested = false }: {
  group: FilterGroup; database: WorkspaceDatabase; config: DatabaseConfig; onChange: (group: FilterGroup) => void; nested?: boolean;
}) {
  return <div className={nested ? 'ax-filter-group is-nested' : 'ax-filter-group'}>
    <div className="ax-control-line"><strong>{nested ? t('规则组', 'Rule Group') : t('复合筛选', 'Compound Filters')}</strong>
      <Select value={group.conjunction} options={[{ value: 'and', label: t('全部匹配', 'Match All') }, { value: 'or', label: t('任一匹配', 'Match Any') }]}
        onChange={value => onChange({ ...group, conjunction: value as 'and' | 'or' })} /></div>
    {!group.rules.length && !group.subgroups.length && <p className="ax-muted">{t('添加条件或嵌套规则组以筛选此视图。', 'Add conditions or nested groups to filter this view.')}</p>}
    {group.rules.map(rule => <RuleEditor key={rule.id} rule={rule} database={database} config={config}
      onChange={next => onChange({ ...group, rules: group.rules.map(value => value.id === next.id ? next : value) })}
      onDelete={() => onChange({ ...group, rules: group.rules.filter(value => value.id !== rule.id) })} />)}
    {group.subgroups.map(child => <div key={child.id} className="ax-filter-subgroup"><FilterEditor nested group={child} database={database}
      config={config} onChange={next => onChange({ ...group, subgroups: group.subgroups.map(value => value.id === child.id ? next : value) })} />
      <IconButton icon={Trash2} label={t('移除规则组', 'Remove group')} onClick={() => onChange({ ...group, subgroups: group.subgroups.filter(value => value.id !== child.id) })} /></div>)}
    <div className="ax-control-line">
      <button className="ax-text-button" onClick={() => onChange({ ...group, rules: [...group.rules, { id: newId(), field: 'builtin:title', op: 'contains', value: '', isEnabled: true }] })}><Plus size={13} />{t('添加条件', 'Add Rule')}</button>
      <button className="ax-text-button" onClick={() => onChange({ ...group, subgroups: [...group.subgroups, emptyFilter()] })}><FolderTree size={13} />{t('添加规则组', 'Add Group')}</button>
    </div>
  </div>;
}
export function QueryControls({ database, config, query: initialQuery, onQuery, onConfig, onDatabase, onError, compact }: {
  database: WorkspaceDatabase; config: DatabaseConfig; query: string; onQuery: (query: string) => void;
  onConfig: (config: DatabaseConfig) => Promise<void>; onDatabase: (database: WorkspaceDatabase) => Promise<void>;
  onError: (error: unknown) => void; compact?: boolean;
}) {
  const [query, setQuery] = useState(initialQuery);
  const composing = useRef(false);
  const search = (value: string) => { setQuery(value); if (!composing.current) onQuery(value); };
  const [schemaOpen, setSchemaOpen] = useState(false);
  const owner = useRef(workspaceGeneration());
  const [schemaTab, setSchemaTab] = useState<'properties' | 'formulas' | 'relations' | 'rollups' | 'templates'>('properties');
  const current = activeView(config), filterCount = activeRules(config.filterGroup) + (current?.showCompleted === false ? 1 : 0);
  const groupOptions = [
    { value: 'none', label: t('不分组', 'No Grouping') }, { value: 'status', label: t('状态', 'Status') },
    { value: 'priority', label: t('优先级', 'Priority') }, { value: 'isCompleted', label: t('完成状态', 'Completion') },
    { value: 'tags', label: t('标签', 'Tags') }, { value: 'dueDate:relative', label: t('日期 · 相对', 'Date · Relative') },
    { value: 'dueDate:day', label: t('日期 · 日', 'Date · Day') }, { value: 'dueDate:week', label: t('日期 · 周', 'Date · Week') },
    { value: 'dueDate:month', label: t('日期 · 月', 'Date · Month') }, { value: 'dueDate:year', label: t('日期 · 年', 'Date · Year') },
    ...database.properties.map(property => ({ value: 'prop:' + property.id, label: property.name })),
  ];
  const currentGroup = groupOptions.find(option => option.value === config.groupBy.field)?.label;
  const grouped = config.groupBy.field !== 'none';
  const advancedCount = config.formulas.length + config.relations.length + config.rollups.length;
  const summaryCount = Object.values(config.columnSummaries).filter(value => value !== 'none').length;
  const save = (patch: Partial<DatabaseConfig>) => { void onConfig({ ...config, ...patch }).catch(onError); };
  const summaryEditor = () => <div className="ax-control-popover">
    <strong>{t('列底统计汇总', 'Column Footer Summaries')}</strong>
    {fieldOptions(database, config).map(field => <label className="ax-field" key={field.value}>{field.label}<Select
      value={config.columnSummaries[field.value] ?? 'none'} options={summaryOptions.map(value => ({ value, label: summaryName(value) }))}
      onChange={value => save({ columnSummaries: { ...config.columnSummaries, [field.value]: value } })} /></label>)}
  </div>;
  const openSchema = (tab: typeof schemaTab) => { setSchemaTab(tab); setSchemaOpen(true); };
  const exportView = async (format: 'csv' | 'markdown', copy = false) => {
    try {
      const content = await withWorkspaceWriteBarrier(() => {
        assertWorkspaceGeneration(owner.current); return workspaceApi.export(database.id, format, config, query);
      });
      assertWorkspaceGeneration(owner.current);
      if (copy) {
        if ('__TAURI_INTERNALS__' in window) { await writeText(content); }
        else await navigator.clipboard.writeText(content);
        return;
      }
      const extension = format === 'csv' ? 'csv' : 'md';
      const name = database.title.replace(/[\\/:*?"<>|]/g, '_') + '.' + extension;
      if ('__TAURI_INTERNALS__' in window) {
        const path = await saveDialog({ defaultPath: name, filters: [{ name: format, extensions: [extension] }] });
        assertWorkspaceGeneration(owner.current);
        if (path) await writeTextFile(path, content);
      } else {
        const url = URL.createObjectURL(new Blob([content], { type: format === 'csv' ? 'text/csv;charset=utf-8' : 'text/markdown;charset=utf-8' }));
        const a = document.createElement('a'); a.href = url; a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(url), 0);
      }
    } catch (error) { onError(error); }
  };
  return <>
    <div className="ax-query-strip">
      <label className="ax-query-search"><Search size={12} /><input value={query} onChange={event => search(event.target.value)}
        onCompositionStart={() => { composing.current = true; }}
        onCompositionEnd={event => { composing.current = false; search(event.currentTarget.value); }}
        onBlur={event => { if (composing.current) { composing.current = false; search(event.currentTarget.value); } }}
        onKeyDown={event => {
          if (event.key !== 'Escape' || event.nativeEvent.isComposing || event.keyCode === 229) return;
          event.preventDefault(); event.stopPropagation();
          if (query) search(''); else event.currentTarget.blur();
        }}
        placeholder={t('搜索记录…', 'Search rows…')} aria-label={t('搜索记录', 'Search rows')} />
        {query && <button aria-label={t('清除搜索', 'Clear search')} onClick={() => search('')}><X size={11} /></button>}</label>
      <Popover width={520} className={`ax-control-pill ${filterCount ? 'is-active' : ''}`} title={t('复合筛选', 'Compound Filters')}
        label={<><ListFilter size={12} />{t('筛选', 'Filter')}{filterCount > 0 && ' · ' + filterCount}</>}>
        <div className="ax-control-popover"><label className="ax-check-line"><input type="checkbox" checked={current?.showCompleted ?? true}
          onChange={event => save({ viewTabs: config.viewTabs.map(tab => tab.id === current?.id ? { ...tab, showCompleted: event.target.checked } : tab) })} />{t('包含已完成项目', 'Include completed items')}</label>
          <FilterEditor group={config.filterGroup} database={database} config={config} onChange={filterGroup => save({ filterGroup })} />
        </div>
      </Popover>
      <Popover width={390} className={`ax-control-pill ${config.sortRules.length ? 'is-active' : ''}`} title={t('多级排序', 'Multi-level Sort')}
        label={<><ArrowUpDown size={12} />{t('排序', 'Sort')}{config.sortRules.length > 0 && ' · ' + config.sortRules.length}</>}>
        <div className="ax-control-popover"><strong>{t('排序规则', 'Sort Rules')}</strong>
          {config.sortRules.map((rule, index) => <div className="ax-control-line" key={rule.id}><span className="ax-muted">{index + 1}</span>
            <Select value={rule.field} options={fieldOptions(database, config)} onChange={field => save({ sortRules: config.sortRules.map(value => value.id === rule.id ? { ...value, field } : value) })} />
            <Select value={rule.ascending ? 'asc' : 'desc'} options={[{ value: 'asc', label: t('升序', 'Ascending') }, { value: 'desc', label: t('降序', 'Descending') }]}
              onChange={value => save({ sortRules: config.sortRules.map(item => item.id === rule.id ? { ...item, ascending: value === 'asc' } : item) })} />
            <IconButton icon={X} label={t('移除排序', 'Remove sort')} onClick={() => save({ sortRules: config.sortRules.filter(value => value.id !== rule.id) })} /></div>)}
          <button className="ax-text-button" onClick={() => save({ sortRules: [...config.sortRules, { id: newId(), field: 'builtin:title', ascending: true }] })}><Plus size={13} />{t('添加排序', 'Add Sort')}</button>
        </div>
      </Popover>
      <Popover width={250} className={`ax-control-pill ${grouped ? 'is-active' : ''}`} title={t('分组', 'Group')}
        label={<><PanelsTopLeft size={12} />{grouped && currentGroup ? t('分组：', 'Group: ') + currentGroup : t('分组', 'Group')}</>}>
        <div className="ax-control-popover"><Select value={config.groupBy.field} options={groupOptions}
          onChange={field => save({ groupBy: { ...config.groupBy, field } })} />
          <label className="ax-check-line"><input type="checkbox" checked={config.groupBy.ascending} onChange={event => save({ groupBy: { ...config.groupBy, ascending: event.target.checked } })} />{t('升序排列', 'Ascending')}</label>
          <label className="ax-check-line"><input type="checkbox" checked={config.groupBy.hideEmptyGroups} onChange={event => save({ groupBy: { ...config.groupBy, hideEmptyGroups: event.target.checked } })} />{t('隐藏空分组', 'Hide empty groups')}</label>
          <button className="ax-text-button" onClick={() => save({ groupBy: emptyGroup() })}>{t('移除分组', 'Remove grouping')}</button>
        </div>
      </Popover>
      {advancedCount > 0 && <button type="button" className="ax-control-pill is-active" onClick={() => openSchema('formulas')}>
        <Sigma size={12} />{t('公式', 'Formulas')} · {advancedCount}</button>}
      {!compact && summaryCount > 0 && <Popover width={280} className="ax-control-pill is-active" title={t('配置列底统计汇总', 'Configure column footer summaries')}
        label={<><Sigma size={12} />{t('汇总', 'Summary')} · {summaryCount}</>}>{summaryEditor}</Popover>}
      <Popover width={268} title={t('数据库工具', 'Database Tools')} className="ax-control-pill ax-db-more" label={<><MoreHorizontal size={12} />{!compact && t('工具', 'Tools')}</>}>
        {close => <><span className="ax-menu-heading">{t('结构与自动化', 'Schema & Automation')}</span>
          <MenuRow icon={Settings2} onClick={() => { close(); openSchema('properties'); }}>{t('属性、公式与关联', 'Properties, Formulas & Relations')}</MenuRow>
          <MenuRow icon={Sparkles} onClick={() => { close(); openSchema('templates'); }}>{t('行模板', 'Row Templates')}</MenuRow>
          <Popover className="ax-menu-row" width={280} label={<><Sigma size={14} />{t('列底汇总', 'Column Summaries')}</>}>{summaryEditor}</Popover>
          <MenuRow icon={Check} selected={config.wrapTableCells} onClick={() => save({ wrapTableCells: !config.wrapTableCells })}>{t('表格单元格换行', 'Wrap Table Cells')}</MenuRow>
          <div className="ax-menu-divider" />
          <MenuRow icon={Copy} onClick={() => { close(); void exportView('markdown', true); }}>{t('复制为 Markdown 表格', 'Copy as Markdown Table')}</MenuRow>
          <MenuRow onClick={() => { close(); void exportView('csv'); }}>{t('导出 CSV…', 'Export CSV…')}</MenuRow>
          <MenuRow onClick={() => { close(); void exportView('markdown'); }}>{t('导出 Markdown…', 'Export Markdown…')}</MenuRow>
        </>}
      </Popover>
      {(filterCount > 0 || query) && <button className="ax-text-button is-danger" onClick={() => {
        search(''); save({ filterGroup: emptyFilter(), viewTabs: config.viewTabs.map(tab => tab.id === current?.id ? { ...tab, showCompleted: true } : tab) });
      }}>{t('重置', 'Reset')}</button>}
    </div>
    {schemaOpen && <SchemaDialog database={database} config={config} initialTab={schemaTab} onClose={() => setSchemaOpen(false)}
      onDatabase={onDatabase} onConfig={onConfig} onError={onError} />}
  </>;
}
