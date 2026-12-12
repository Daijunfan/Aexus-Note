import { request as sharedRequest } from '../../api';
import { assertWorkspaceGeneration, onWorkspaceReplacement, workspaceGeneration } from './lifecycle';
import type { BlockPage, CreateDatabaseInput, CreatePageInput, DatabaseConfig, PageBlock, PropertyValue, WorkspaceDatabase, WorkspaceItem } from './domain';
import { normalizeConfig, normalizeDatabase, normalizeItem, normalizePage, activeView, object, retainActiveView } from './domain';
import { acknowledgeSideEffect, acknowledged, afterWrites, applyDelta, deltaEmpty, entityDelta, payloadDelta, queueWrite, remember, renderSnapshot, sourceSnapshot, token, versionedSource } from './persistence';
import type { EntityDelta } from './persistence';

export async function workspaceRequest<T = unknown>(operation: string, payload: Record<string, unknown> = {}): Promise<T> {
  const generation = workspaceGeneration();
  try {
    const value = await sharedRequest<T>(operation, payload); assertWorkspaceGeneration(generation); return value;
  } catch (error) { assertWorkspaceGeneration(generation); throw error; }
}
const request = workspaceRequest;
function dictionaryPatch(fields: Record<string, unknown>, delta: EntityDelta, key: string, patchKey: string, removeKey: string): void {
  const change = delta.dictionaries[key]; if (!change) return;
  delete fields[key];
  if (Object.keys(change.values).length) fields[patchKey] = change.values;
  if (change.deleted.length) fields[removeKey] = change.deleted;
}

export interface TypedCell { type: 'null' | 'boolean' | 'number' | 'text' | 'date' | 'list' | 'error'; kind: string; value: unknown; displayText: string; formatted: string; isError: boolean }
export interface WorkspaceGroup { id: string; key: string; title: string; colorHex: string; items: WorkspaceItem[]; isCollapsed: boolean;
  stageColumnId?: string | null; groupPriority?: number | null; defaultPropertyAssignment?: { propertyId: string; value: PropertyValue } | null }
export interface QueryResult {
  items: WorkspaceItem[]; groups: WorkspaceGroup[]; summaries: Record<string, unknown>;
  computedByItem: Record<string, Record<string, TypedCell>>; timelineSpans: Record<string, { startDate: number; endDate: number }>;
  [key: string]: unknown;
}
const readPage = async (id: string) => normalizePage(await request('pages.get', { id }));
const readDatabase = async (id: string) => normalizeDatabase(await request('workspace.database.get', { id }));
const readItem = async (id: string) => normalizeItem(await request('workspace.item.get', { id }));
const syncedContent = new Map<string, PageBlock[]>();
let pageWriteQueue: Promise<void> = Promise.resolve();
onWorkspaceReplacement(() => { syncedContent.clear(); pageWriteQueue = Promise.resolve(); });
function sequentialPageWrite<T>(action: () => Promise<T>): Promise<T> {
  const generation = workspaceGeneration();
  const pending = pageWriteQueue.then(() => { assertWorkspaceGeneration(generation); return action(); }); pageWriteQueue = pending.then(() => undefined, () => undefined); return pending;
}
function canonicalMirrors(blocks: PageBlock[]): PageBlock[] {
  return blocks.map(block => ({ ...block,
    children: block.syncedSourceId && syncedContent.has(block.syncedSourceId) ? structuredClone(syncedContent.get(block.syncedSourceId)!)
      : canonicalMirrors(block.children),
    columns: block.columns.map(column => ({ ...column, blocks: canonicalMirrors(column.blocks) })),
  }));
}
function trackPage(value: BlockPage): BlockPage {
  if (value.properties._syncedSource === 'true') syncedContent.set(value.id, value.blocks);
  return remember('page', value, () => readPage(value.id));
}
function trackDatabase(value: WorkspaceDatabase): WorkspaceDatabase {
  const marked = { ...value, advancedConfig: renderSnapshot(value.advancedConfig) };
  return remember('database', marked, () => readDatabase(value.id));
}
function trackItem(value: WorkspaceItem): WorkspaceItem { return remember('item', value, () => readItem(value.id)); }
function queryConfiguration(databaseId: string, config: DatabaseConfig): DatabaseConfig {
  if (config.activeViewType !== 'table') return config;
  const database = acknowledged<WorkspaceDatabase>('database', databaseId);
  const defaults: Record<string, string> = { 'builtin:title': 'count', 'builtin:isCompleted': 'checked_percent', 'builtin:dueDate': 'count_values' };
  for (const property of database?.properties ?? []) if (property.type === 'number') defaults['prop:' + property.id] = 'sum';
  for (const formula of config.formulas) defaults['formula:' + formula.id] = 'average';
  for (const relation of config.relations) defaults['relation:' + relation.id] = 'count_values';
  const summaries = { ...defaults, ...config.columnSummaries };
  return { ...config, columnSummaries: summaries,
    viewTabs: config.viewTabs.map(tab => tab.id === config.activeViewTabId ? { ...tab, columnSummaries: summaries } : tab) };
}
export const workspaceApi = {
  async pages(): Promise<BlockPage[]> { return (await request<unknown[]>('pages.list', { includeTemplates: false })).map(normalizePage); },
  async page(id: string): Promise<BlockPage> { return trackPage(await readPage(id)); },
  async createPage(values: CreatePageInput): Promise<BlockPage> { return trackPage(normalizePage(await request('pages.create', { ...values }))); },
  async savePage(page: BlockPage): Promise<BlockPage> {
    const changes = entityDelta(versionedSource('page', page), page);
    if (deltaEmpty(changes)) return renderSnapshot(acknowledged<BlockPage>('page', page.id) ?? page);
    return queueWrite<BlockPage>('page', page.id, JSON.stringify(changes), current => sequentialPageWrite(async () => {
      const latest = acknowledged<BlockPage>('page', page.id) ?? current;
      const fields = payloadDelta(latest, changes);
      dictionaryPatch(fields, changes, 'properties', 'propertiesPatch', 'removePropertyKeys');
      if (Array.isArray(fields.blocks)) fields.blocks = canonicalMirrors(fields.blocks as PageBlock[]);
      const saved = normalizePage(await request('pages.update', { id: page.id, ...fields, duringEditing: true, expectedUpdatedAt: token(latest.updatedAt) }));
      if (saved.properties._syncedSource === 'true') {
        syncedContent.set(saved.id, saved.blocks);
        const references = await request<{ pageId: string }[]>('blocks.synced.references', { sourceId: saved.id });
        for (const id of new Set(references.map(reference => reference.pageId))) {
          acknowledgeSideEffect('page', await readPage(id));
        }
      }
      return saved;
    }));
  },
  async deletePage(id: string): Promise<void> { await afterWrites('page', id, current => request('pages.delete', { id, expectedUpdatedAt: token(current.updatedAt) })); },
  async embedDatabase(id: string, title: string): Promise<BlockPage> {
    await afterWrites('page', id, current => request('pages.embedDatabase', { pageId: id, title, expectedUpdatedAt: token(current.updatedAt) }));
    return trackPage(await readPage(id));
  },
  async convertPage(id: string): Promise<{ id: string }> { return afterWrites('page', id, current => request('pages.convertToNote', { id, expectedUpdatedAt: token(current.updatedAt) })); },
  async duplicatePage(id: string): Promise<BlockPage> { return trackPage(normalizePage(await afterWrites('page', id, current => request('tree.duplicate', { id, kind: 'notion', expectedUpdatedAt: token(current.updatedAt) })))); },
  async databases(): Promise<WorkspaceDatabase[]> { return (await request<unknown[]>('workspace.database.list')).map(value => trackDatabase(normalizeDatabase(value))); },
  async database(id: string): Promise<WorkspaceDatabase> { return trackDatabase(await readDatabase(id)); },
  async createDatabase(values: CreateDatabaseInput): Promise<WorkspaceDatabase> {
    return trackDatabase(normalizeDatabase(await request('workspace.database.create', { ...values, defaultView: values.defaultViewType ?? 'table' })));
  },
  async saveDatabase(database: WorkspaceDatabase, changes = entityDelta(versionedSource('database', database), database)): Promise<WorkspaceDatabase> {
    if (deltaEmpty(changes)) return renderSnapshot(acknowledged<WorkspaceDatabase>('database', database.id) ?? database);
    return queueWrite<WorkspaceDatabase>('database', database.id, JSON.stringify(changes), async current => {
      const saved = normalizeDatabase(await request('workspace.database.update', { id: database.id, ...payloadDelta(current, changes), expectedUpdatedAt: token(current.updatedAt) }));
      return { ...saved, advancedConfig: renderSnapshot(saved.advancedConfig) };
    });
  },
  async deleteDatabase(id: string): Promise<void> { await afterWrites('database', id, current => request('workspace.database.delete', { id, expectedUpdatedAt: token(current.updatedAt) })); },
  async items(databaseId: string): Promise<WorkspaceItem[]> {
    return (await request<unknown[]>('workspace.item.list', { databaseId, includeCompleted: true })).map(value => trackItem(normalizeItem(value)));
  },
  async createItem(databaseId: string, values: Partial<WorkspaceItem>): Promise<WorkspaceItem> {
    return trackItem(normalizeItem(await request('workspace.item.create', { ...values, databaseId })));
  },
  async saveItem(item: WorkspaceItem, changes: EntityDelta = entityDelta(versionedSource('item', item), item)): Promise<WorkspaceItem> {
    if (deltaEmpty(changes)) return renderSnapshot(acknowledged<WorkspaceItem>('item', item.id) ?? item);
    return queueWrite<WorkspaceItem>('item', item.id, JSON.stringify(changes), async current => {
      const fields = payloadDelta(current, changes);
      dictionaryPatch(fields, changes, 'propertyValues', 'propertyValuesPatch', 'removePropertyValueKeys');
      let latest = current;
      if (typeof fields.columnId === 'string' && fields.columnId !== current.columnId) {
        latest = normalizeItem(await request('workspace.item.move', { id: item.id, columnId: fields.columnId,
          expectedUpdatedAt: token(current.updatedAt) }));
        delete fields.columnId; delete fields.isCompleted; delete fields.completedAt;
      }
      if (!Object.keys(fields).length) return latest;
      return normalizeItem(await request('workspace.item.update', { id: item.id, ...fields, expectedUpdatedAt: token(latest.updatedAt) }));
    });
  },
  async moveItem(id: string, columnId: string, sortOrder?: number): Promise<WorkspaceItem> {
    return queueWrite<WorkspaceItem>('item', id, JSON.stringify({ columnId, sortOrder }), async current =>
      normalizeItem(await request('workspace.item.move', { id, columnId, ...(sortOrder === undefined ? {} : { sortOrder }), expectedUpdatedAt: token(current.updatedAt) })));
  },
  async reorderItems(databaseId: string, columnId: string | null, items: WorkspaceItem[]) {
    const expectedUpdatedAts = Object.fromEntries(items.map(item => [item.id, token(item.updatedAt)]));
    const saved = await request<WorkspaceItem[]>('workspace.items.reorder', {
      databaseId, ...(columnId ? { columnId } : {}), ids: items.map(item => item.id), expectedUpdatedAts,
    });
    for (const item of saved) trackItem(normalizeItem(item));
  },
  async timeline(item: WorkspaceItem, span: { startDate: number; endDate: number }): Promise<WorkspaceItem> {
    versionedSource('item', item);
    let saved: WorkspaceItem | undefined;
    await queueWrite<WorkspaceDatabase>('database', item.databaseId, 'timeline:' + item.id + ':' + JSON.stringify(span), async () => {
      saved = await queueWrite<WorkspaceItem>('item', item.id, 'timeline:' + JSON.stringify(span), async current =>
        normalizeItem(await request('workspace.timeline.update', { itemId: item.id, ...span, expectedUpdatedAt: token(current.updatedAt) })));
      const database = await readDatabase(item.databaseId);
      return { ...database, advancedConfig: renderSnapshot(database.advancedConfig) };
    });
    if (!saved) throw new Error('The timeline operation did not return its saved record.');
    return saved;
  },
  async deleteItem(id: string): Promise<void> { await afterWrites('item', id, current => request('workspace.item.delete', { id, expectedUpdatedAt: token(current.updatedAt) })); },
  async query(databaseId: string, config: DatabaseConfig, query: string): Promise<QueryResult> {
    const result = object(await request('workspace.query', { databaseId, config: queryConfiguration(databaseId, config), query,
      showCompleted: activeView(config)?.showCompleted ?? true, viewId: config.activeViewTabId }));
    if (!Array.isArray(result.items)) throw new Error('The workspace query did not return an items array.');
    return { ...result, items: result.items.map(value => trackItem(normalizeItem(value))),
      groups: Array.isArray(result.groups) ? result.groups as WorkspaceGroup[] : [], summaries: object(result.summaries),
      computedByItem: object(result.computedByItem) as Record<string, Record<string, TypedCell>>,
      timelineSpans: object(result.timelineSpans) as Record<string, { startDate: number; endDate: number }> };
  },
  async saveConfig(databaseId: string, config: DatabaseConfig, changes = entityDelta(sourceSnapshot(config), config)): Promise<DatabaseConfig> {
    const saved = await queueWrite<WorkspaceDatabase>('database', databaseId, 'config:' + JSON.stringify(changes), async current => {
      const merged = retainActiveView(applyDelta(current.advancedConfig, changes));
      const result = normalizeConfig(await request('workspace.view.update', { databaseId, config: merged, expectedUpdatedAt: token(current.updatedAt) }));
      return { ...current, updatedAt: token(result.updatedAt), advancedConfig: renderSnapshot(result) };
    });
    return saved.advancedConfig;
  },
  async formula(expression: string, item: WorkspaceItem): Promise<unknown> {
    return request('workspace.formula.evaluate', { expression, item, itemId: item.id, databaseId: item.databaseId });
  },
  async export(databaseId: string, format: 'csv' | 'markdown', config: DatabaseConfig, query = ''): Promise<string> {
    const result = await request<{ content: string }>('workspace.export', { databaseId, format, config, query, viewId: config.activeViewTabId,
      showCompleted: activeView(config)?.showCompleted ?? true });
    return result.content;
  },
};
