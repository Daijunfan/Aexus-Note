export type ViewType = 'list' | 'board' | 'table' | 'calendar' | 'gallery' | 'timeline';
export type TimelineScale = 'day' | 'week' | 'month' | 'quarter';
export type PropertyType = 'text' | 'number' | 'select' | 'multiSelect' | 'date' | 'checkbox' | 'url';
export interface PropertyValue {
  text?: { _0: string }; number?: { _0: number }; select?: { _0?: string | null };
  multiSelect?: { _0: string[] }; date?: { _0?: number | null }; checkbox?: { _0: boolean }; url?: { _0: string };
  [key: string]: unknown;
}
export interface PropertyOption { id: string; label: string; colorHex: string }
export interface PropertySchema {
  id: string; name: string; type: PropertyType; options: PropertyOption[];
  isVisibleInTable: boolean; isVisibleInCard: boolean;
}
export interface KanbanColumn {
  id: string; name: string; colorHex: string; sortOrder: number;
  wipLimit?: number | null; isCompletedStage: boolean; isDefaultNewItemStage: boolean;
}
export interface TaskSubtask { id: string; title: string; isCompleted: boolean; sortOrder: number }
export interface WorkspaceItem {
  id: string; databaseId: string; title: string; notes: string; columnId: string; sortOrder: number;
  isCompleted: boolean; completedAt?: number | null; dueDate?: number | null; hasTime: boolean;
  priority: number; isFlagged: boolean; tags: string[]; coverColorHex?: string | null;
  subtasks: TaskSubtask[]; propertyValues: Record<string, PropertyValue>;
  linkedNoteId?: string | null; linkedChecklistItemId?: string | null; createdAt: number; updatedAt: number;
  [key: string]: unknown;
}
export interface FilterRule { id: string; field: string; op: string; value: string; isEnabled: boolean }
export interface FilterGroup { id: string; conjunction: 'and' | 'or'; rules: FilterRule[]; subgroups: FilterGroup[] }
export interface SortRule { id: string; field: string; ascending: boolean }
export interface GroupSpec { field: string; ascending: boolean; hideEmptyGroups: boolean; collapsedGroupKeys: string[] }
export interface FormulaSpec {
  id: string; name: string; expression: string; format: Record<string, unknown> | string;
  isVisibleInTable: boolean; isVisibleInCard: boolean; [key: string]: unknown;
}
export interface RelationSpec {
  id: string; name: string; targetDatabaseId: string; allowMultiple: boolean; isBidirectional: boolean; reversePropertyName?: string | null;
  isVisibleInTable: boolean; isVisibleInCard: boolean; [key: string]: unknown;
}
export interface RollupSpec {
  id: string; name: string; relationPropertyId: string; targetField: string; aggregation: string;
  isVisibleInTable: boolean; isVisibleInCard: boolean; [key: string]: unknown;
}
export interface RowTemplate {
  id: string; name: string; icon: string; colorHex: string; defaultTitle: string; defaultNotes: string;
  defaultColumnId?: string | null; defaultPriority: number; defaultIsFlagged: boolean;
  defaultTags: string[]; defaultSubtasks: string[]; defaultPropertyValuesByKey: Record<string, PropertyValue>;
  dueDateOffsetDays?: number | null; defaultDurationDays?: number | null;
}
export interface SavedView {
  id: string; name: string; viewType: ViewType; filterGroup: FilterGroup; sortRules: SortRule[];
  groupBy: GroupSpec; columnSummaries: Record<string, string>; timelineScale: TimelineScale;
  showCompleted: boolean; hiddenPropertyKeys: string[]; columnWidths: Record<string, number>;
}
export interface DatabaseConfig {
  activeViewTabId?: string | null; activeViewType: ViewType; viewTabs: SavedView[];
  filterGroup: FilterGroup; sortRules: SortRule[]; groupBy: GroupSpec; columnSummaries: Record<string, string>;
  formulas: FormulaSpec[]; relations: RelationSpec[]; rollups: RollupSpec[];
  itemRelationsByKey: Record<string, Record<string, string[]>>;
  timelineScale: TimelineScale; timelineStartPropertyId?: string | null; timelineEndPropertyId?: string | null;
  timelineSpansByKey: Record<string, { startDate: number; endDate: number }>;
  dependencies: { id: string; fromItemId: string; toItemId: string; label?: string | null }[];
  templates: RowTemplate[]; defaultTemplateId?: string | null; columnWidths: Record<string, number>;
  wrapTableCells: boolean; updatedAt: number; [key: string]: unknown;
}
export interface WorkspaceDatabase {
  id: string; title: string; icon: string; colorHex: string; folderId?: string | null; parentPageId?: string | null; parentNoteId?: string | null;
  columns: KanbanColumn[]; properties: PropertySchema[]; views: Record<string, unknown>[];
  defaultViewType: Exclude<ViewType, 'timeline'>; advancedConfig: DatabaseConfig;
  createdAt: number; updatedAt: number; [key: string]: unknown;
}
export interface WorkspaceItemGroup {
  key: string; title: string; colorHex: string; items: WorkspaceItem[]; collapsed: boolean; defaults?: Partial<WorkspaceItem>; assignable?: boolean;
}
export interface DatabaseViewProps {
  database: WorkspaceDatabase; items: WorkspaceItem[]; config: DatabaseConfig; compact?: boolean; readOnly?: boolean; groups?: WorkspaceItemGroup[];
  onOpen: (item: WorkspaceItem) => void; onOpenNote?: (id: string) => void;
  onSave: (item: WorkspaceItem) => Promise<WorkspaceItem | void>;
  onCreate: (values: Partial<WorkspaceItem>) => Promise<WorkspaceItem | undefined>;
  onDelete: (id: string) => Promise<void>; onConfig: (config: DatabaseConfig) => Promise<void>;
  onMove: (itemId: string, columnId: string | null, targetId?: string, after?: boolean) => Promise<void>;
  onTimeline: (item: WorkspaceItem, span: { startDate: number; endDate: number }) => Promise<void>;
  onDatabase: (database: WorkspaceDatabase) => Promise<void>;
  onDeleteColumn?: (columnId: string, targetColumnId: string) => Promise<void>;
  onError: (error: unknown) => void;
}
export type BlockType = 'paragraph' | 'heading1' | 'heading2' | 'heading3' | 'todo' | 'bulletList'
  | 'numberedList' | 'toggle' | 'callout' | 'quote' | 'codeBlock' | 'equation' | 'divider'
  | 'columnList' | 'subpageLink' | 'syncedBlock' | 'inlineDatabase' | 'mindMapEmbed'
  | 'tableOfContents' | 'bookmark' | 'simpleTable';
export interface TextRun {
  id: string; text: string; isBold: boolean; isItalic: boolean; isUnderline: boolean; isStrikethrough: boolean;
  isInlineCode: boolean; highlight?: string | null; highlightHex?: string | null; textColorHex?: string | null;
  fontSizeDelta: number; link?: { url?: { _0: string }; note?: { noteId: string; title: string } } | null;
  tagName?: string | null; mathResult?: string | null; latexExpression?: string | null; [key: string]: unknown;
}
export interface PageColumn { id: string; widthRatio: number; blocks: PageBlock[] }
export interface PageBlock {
  id: string; type: BlockType; text: string; richRuns: TextRun[]; isChecked: boolean; isExpanded: boolean;
  indentLevel: number; calloutIcon: string; colorTone: string; textColorTone: string; codeLanguage: string;
  showLineNumbers: boolean; wrapCode: boolean; columns: PageColumn[]; children: PageBlock[];
  targetPageId?: string | null; syncedSourceId?: string | null; inlineDatabaseId?: string | null;
  embeddedEntityId?: string | null; embeddedDocumentId?: string | null; embeddedPageIndex?: number | null;
  bookmarkURL?: string | null; metadata: Record<string, string>; [key: string]: unknown;
}
export interface BlockPage {
  id: string; parentPageId?: string | null; folderId?: string | null; linkedNoteId?: string | null;
  title: string; icon: string; coverStyle?: string | null; isFavorite: boolean; isTemplate: boolean;
  isFullWidth: boolean; isDeleted: boolean; blocks: PageBlock[]; properties: Record<string, string>;
  sortOrder: number; createdAt: number; updatedAt: number; [key: string]: unknown;
}
export interface PagesWorkspaceProps {
  selectedId?: string | null; folderId?: string | null; onSelect?: (id: string | null) => void; onOpenNote?: (id: string) => void;
  onNotice?: (message: string) => void;
}

export const newId = () => crypto.randomUUID().toUpperCase();
export const nowSeconds = () => Date.now() / 1000;
export const viewTypes: ViewType[] = ['table', 'board', 'timeline', 'list', 'calendar', 'gallery'];
export const swatches = ['#007AFF', '#5856D6', '#AF52DE', '#FF2D55', '#FF3B30', '#FF9500', '#E5A900', '#34C759', '#00C7BE', '#8E8E93'];
export const priorityColors = ['#8E8E93', '#007AFF', '#FF9500', '#FF3B30'];
export function emptyFilter(): FilterGroup { return { id: newId(), conjunction: 'and', rules: [], subgroups: [] }; }
export function emptyGroup(): GroupSpec { return { field: 'none', ascending: true, hideEmptyGroups: false, collapsedGroupKeys: [] }; }
export function makeView(type: ViewType, name = type[0].toUpperCase() + type.slice(1)): SavedView {
  return { id: newId(), name, viewType: type, filterGroup: emptyFilter(), sortRules: [], groupBy: emptyGroup(),
    columnSummaries: {}, timelineScale: 'month', showCompleted: true, hiddenPropertyKeys: [], columnWidths: {} };
}
export function defaultConfig(): DatabaseConfig {
  const viewTabs = viewTypes.map(type => makeView(type));
  const table = viewTabs[0];
  // Only the initial Table tab receives the native saved summaries. A custom tab starts empty.
  table.columnSummaries = { 'builtin:title': 'count', 'builtin:isCompleted': 'checked_percent' };
  return { activeViewTabId: table.id, activeViewType: table.viewType, viewTabs, filterGroup: table.filterGroup,
    sortRules: [], groupBy: table.groupBy, columnSummaries: { ...table.columnSummaries }, formulas: [], relations: [], rollups: [],
    itemRelationsByKey: {}, timelineScale: table.timelineScale, timelineSpansByKey: {}, dependencies: [], templates: [],
    columnWidths: {}, wrapTableCells: false, updatedAt: nowSeconds() };
}
export function defaultColumns(): KanbanColumn[] {
  return [['To Do', '#007AFF'], ['In Progress', '#FF9500'], ['Done', '#34C759']].map(([name, colorHex], index) =>
    ({ id: newId(), name, colorHex, sortOrder: index, isCompletedStage: index === 2, isDefaultNewItemStage: index === 0 }));
}
export const BLOCK_CODE_LANGUAGES: ReadonlyArray<readonly [string, string]> = [
  ['text', 'Plain Text'], ['swift', 'Swift'], ['python', 'Python'],
  ['typescript', 'TypeScript'], ['javascript', 'JavaScript'], ['rust', 'Rust'],
  ['go', 'Go'], ['sql', 'SQL'], ['json', 'JSON'], ['yaml', 'YAML'],
  ['html', 'HTML'], ['css', 'CSS'], ['shellscript', 'Shell'],
  ['markdown', 'Markdown'], ['mermaid', 'Mermaid'],
];
const BLOCK_CODE_LANGUAGE_ALIASES: Record<string, string> = {
  js: 'javascript', jsx: 'javascript', ts: 'typescript', tsx: 'typescript',
  py: 'python', sh: 'shellscript', bash: 'shellscript', zsh: 'shellscript',
  shell: 'shellscript', yml: 'yaml', md: 'markdown', rs: 'rust',
  golang: 'go', txt: 'text', plaintext: 'text', plain: 'text',
};
export function normalizeBlockCodeLanguage(raw?: string | null): string {
  const lowered = (raw ?? '').trim().toLowerCase();
  if (!lowered) return 'text';
  return BLOCK_CODE_LANGUAGE_ALIASES[lowered] ?? lowered;
}
export function makeBlock(type: BlockType = 'paragraph', text = ''): PageBlock {
  const block: PageBlock = { id: newId(), type, text, richRuns: [], isChecked: false, isExpanded: true,
    indentLevel: 0, calloutIcon: '💡', colorTone: 'default', textColorTone: 'default', codeLanguage: 'swift',
    showLineNumbers: true, wrapCode: false, columns: [], children: [], metadata: {} };
  if (type === 'columnList') block.columns = [0, 1].map(() => ({ id: newId(), widthRatio: .5, blocks: [makeBlock()] }));
  if (type === 'toggle') block.children = [makeBlock()];
  if (type === 'simpleTable') block.metadata = { tableRowsJSON: JSON.stringify([['', '', ''], ['', '', ''], ['', '', '']]), tableHasHeaderRow: '1' };
  return block;
}
export function object(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
}
function jsonObject(value: unknown): Record<string, unknown> {
  if (typeof value !== 'string') return object(value);
  try { return object(JSON.parse(value)); } catch { return {}; }
}
function normalizedFilter(value: unknown): FilterGroup {
  const raw = object(value);
  return { ...raw, id: typeof raw.id === 'string' ? raw.id : '', conjunction: raw.conjunction === 'or' ? 'or' : 'and',
    rules: Array.isArray(raw.rules) ? raw.rules as FilterRule[] : [],
    subgroups: Array.isArray(raw.subgroups) ? raw.subgroups.map(normalizedFilter) : [] };
}
export function normalizeConfig(value: unknown): DatabaseConfig {
  const raw = jsonObject(value);
  const base: DatabaseConfig = { activeViewTabId: null, activeViewType: 'table', viewTabs: [],
    filterGroup: normalizedFilter(null), sortRules: [], groupBy: emptyGroup(), columnSummaries: {}, formulas: [], relations: [], rollups: [],
    itemRelationsByKey: {}, timelineScale: 'month', timelineSpansByKey: {}, dependencies: [], templates: [], columnWidths: {},
    wrapTableCells: false, updatedAt: 0 };
  const tabs: SavedView[] = Array.isArray(raw.viewTabs) ? raw.viewTabs.map(value => {
    const tab = object(value);
    return { ...tab, id: persistentId(tab.id, 'view id'), name: typeof tab.name === 'string' ? tab.name : '',
      viewType: viewTypes.includes(tab.viewType as ViewType) ? tab.viewType as ViewType : 'table',
      filterGroup: normalizedFilter(tab.filterGroup), sortRules: Array.isArray(tab.sortRules) ? tab.sortRules as SortRule[] : [],
      groupBy: { ...emptyGroup(), ...object(tab.groupBy) } as GroupSpec, columnSummaries: object(tab.columnSummaries) as Record<string, string>,
      timelineScale: (['day', 'week', 'month', 'quarter'].includes(String(tab.timelineScale)) ? tab.timelineScale : 'month') as TimelineScale,
      showCompleted: tab.showCompleted !== false, hiddenPropertyKeys: Array.isArray(tab.hiddenPropertyKeys) ? tab.hiddenPropertyKeys as string[] : [],
      columnWidths: object(tab.columnWidths) as Record<string, number> };
  }) : [];
  const config = { ...base, ...raw, viewTabs: tabs, filterGroup: normalizedFilter(raw.filterGroup),
    groupBy: { ...emptyGroup(), ...object(raw.groupBy) } } as DatabaseConfig;
  config.updatedAt = persistentTime(raw.updatedAt);
  if (!config.activeViewTabId) config.activeViewTabId = tabs.find(tab => tab.viewType === config.activeViewType)?.id ?? tabs[0]?.id;
  if (!viewTypes.includes(config.activeViewType)) config.activeViewType = tabs[0]?.viewType ?? 'table';
  return config;
}
function persistentTime(value: unknown): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) throw new Error('Missing finite persisted updatedAt in workspace response.');
  return value;
}
function persistentId(value: unknown, field: string): string {
  if (typeof value !== 'string' || !value) throw new Error(`Missing persisted ${field} in workspace response.`);
  return value;
}
export type CreateDatabaseInput = Partial<Pick<WorkspaceDatabase, 'title' | 'icon' | 'colorHex' | 'folderId' | 'parentPageId' | 'parentNoteId'
  | 'columns' | 'properties' | 'views' | 'defaultViewType' | 'advancedConfig'>>;
export type CreatePageInput = Partial<Pick<BlockPage, 'title' | 'icon' | 'folderId' | 'parentPageId' | 'blocks' | 'properties'
  | 'coverStyle' | 'isFavorite' | 'isTemplate' | 'isFullWidth'>>;
export function normalizeDatabase(value: unknown): WorkspaceDatabase {
  const raw = object(value);
  const legacy = raw.defaultViewType;
  return { ...raw, id: persistentId(raw.id, 'database id'), title: typeof raw.title === 'string' ? raw.title : '',
    icon: typeof raw.icon === 'string' ? raw.icon : 'tablecells', colorHex: typeof raw.colorHex === 'string' ? raw.colorHex : '#007AFF',
    columns: Array.isArray(raw.columns) ? raw.columns as KanbanColumn[] : [], properties: Array.isArray(raw.properties) ? raw.properties as PropertySchema[] : [],
    views: Array.isArray(raw.views) ? raw.views as Record<string, unknown>[] : [],
    defaultViewType: legacy === 'table' || legacy === 'list' || legacy === 'calendar' || legacy === 'gallery' ? legacy : 'board',
    createdAt: typeof raw.createdAt === 'number' ? raw.createdAt : 0, updatedAt: persistentTime(raw.updatedAt),
    advancedConfig: normalizeConfig(raw.advancedConfig ?? raw.advancedConfigJSON ?? raw.advanced_config_json) };
}
export function normalizeItem(value: unknown): WorkspaceItem {
  const raw = object(value);
  return { ...raw, id: persistentId(raw.id, 'item id'), databaseId: persistentId(raw.databaseId, 'database id'),
    columnId: persistentId(raw.columnId, 'column id'), title: typeof raw.title === 'string' ? raw.title : '', notes: typeof raw.notes === 'string' ? raw.notes : '',
    sortOrder: typeof raw.sortOrder === 'number' ? raw.sortOrder : 0, isCompleted: raw.isCompleted === true, hasTime: raw.hasTime === true,
    priority: typeof raw.priority === 'number' ? raw.priority : 0, isFlagged: raw.isFlagged === true,
    tags: Array.isArray(raw.tags) ? raw.tags as string[] : [], subtasks: Array.isArray(raw.subtasks) ? raw.subtasks as TaskSubtask[] : [],
    propertyValues: object(raw.propertyValues) as Record<string, PropertyValue>,
    createdAt: typeof raw.createdAt === 'number' ? raw.createdAt : 0, updatedAt: persistentTime(raw.updatedAt) };
}
export function normalizeBlock(value: unknown): PageBlock {
  const raw = object(value);
  const base = { type: 'paragraph', text: '', richRuns: [], isChecked: false, isExpanded: true, indentLevel: 0,
    calloutIcon: '💡', colorTone: 'default', textColorTone: 'default', codeLanguage: 'swift', showLineNumbers: true, wrapCode: false,
    columns: [], children: [], metadata: {}, ...raw, id: persistentId(raw.id, 'block id') } as PageBlock;
  base.children = Array.isArray(raw.children) ? raw.children.map(normalizeBlock) : [];
  base.columns = Array.isArray(raw.columns) ? raw.columns.map(value => {
    const col = object(value);
    return { ...col, id: persistentId(col.id, 'column id'), widthRatio: Number(col.widthRatio ?? .5),
      blocks: Array.isArray(col.blocks) ? col.blocks.map(normalizeBlock) : [] };
  }) : [];
  return base;
}
export function normalizePage(value: unknown): BlockPage {
  const raw = object(value);
  return { title: '', icon: '', isFavorite: false, isTemplate: false, isFullWidth: false, isDeleted: false,
    properties: {}, sortOrder: 0, createdAt: 0, ...raw, id: persistentId(raw.id, 'page id'), updatedAt: persistentTime(raw.updatedAt),
    blocks: Array.isArray(raw.blocks) ? raw.blocks.map(normalizeBlock) : [] } as BlockPage;
}
export function propertyValue(type: PropertyType, value: string | number | boolean | string[] | null): PropertyValue {
  return { [type]: { _0: value } };
}
export function readProperty(value: PropertyValue | undefined): unknown {
  if (!value) return null;
  for (const key of ['text', 'number', 'select', 'multiSelect', 'date', 'checkbox', 'url']) {
    if (key in value) return object(value[key])._0 ?? null;
  }
  return null;
}
export function propertyText(value: PropertyValue | undefined, schema?: PropertySchema): string {
  const raw = readProperty(value);
  if (raw === null || raw === undefined) return '';
  if (schema?.type === 'select') return schema.options.find(option => option.id === raw)?.label ?? String(raw);
  if (schema?.type === 'multiSelect' && Array.isArray(raw)) return raw.map(id => schema.options.find(option => option.id === id)?.label ?? id).join(', ');
  if (schema?.type === 'date' && typeof raw === 'number') return new Date(raw * 1000).toLocaleDateString();
  if (typeof raw === 'boolean') return raw ? 'Yes' : 'No';
  return Array.isArray(raw) ? raw.join(', ') : String(raw);
}
export function activeView(config: DatabaseConfig): SavedView | undefined {
  return config.viewTabs.find(tab => tab.id === config.activeViewTabId) ?? config.viewTabs.find(tab => tab.viewType === config.activeViewType);
}
function activeRules(group: FilterGroup): number {
  return group.rules.filter(rule => rule.isEnabled).length + group.subgroups.reduce((count, child) => count + activeRules(child), 0);
}
export function activeFilterCount(config: DatabaseConfig): number {
  return activeRules(config.filterGroup) + (activeView(config)?.showCompleted === false ? 1 : 0);
}
export function retainActiveView(config: DatabaseConfig): DatabaseConfig {
  return { ...config, updatedAt: nowSeconds(), viewTabs: config.viewTabs.map(tab => tab.id !== config.activeViewTabId ? tab : {
    ...tab, viewType: config.activeViewType, filterGroup: config.filterGroup, sortRules: config.sortRules,
    groupBy: config.groupBy, columnSummaries: config.columnSummaries, timelineScale: config.timelineScale,
    columnWidths: config.columnWidths }) };
}
export function selectView(config: DatabaseConfig, id: string): DatabaseConfig {
  const saved = retainActiveView(config);
  const tab = saved.viewTabs.find(value => value.id === id);
  return tab ? { ...saved, activeViewTabId: id, activeViewType: tab.viewType, filterGroup: tab.filterGroup,
    sortRules: tab.sortRules, groupBy: tab.groupBy, columnSummaries: tab.columnSummaries,
    timelineScale: tab.timelineScale, columnWidths: tab.columnWidths } : saved;
}
export function isTextTarget(target: EventTarget | null): boolean {
  return target instanceof Element && !!target.closest('input,textarea,select,[contenteditable="true"],[role="textbox"]');
}
