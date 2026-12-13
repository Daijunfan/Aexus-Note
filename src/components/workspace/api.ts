import { request as sharedRequest } from '../../api';
import { assertWorkspaceGeneration, onWorkspaceReplacement, workspaceGeneration } from './lifecycle';
import type { BlockPage, CreateDatabaseInput, CreatePageInput, DatabaseConfig, PageBlock, PropertyValue, WorkspaceDatabase, WorkspaceItem } from './domain';
import { normalizeConfig, normalizeDatabase, normalizeItem, normalizePage, activeView, object, retainActiveView } from './domain';
import { acknowledgeSideEffect, acknowledged, afterWrites, applyDelta, combineSupersedeMasks, deleteEntity, deltaEmpty, entityDelta, failedWriteError, hasFailedWrite, hasInFlightWrite, inFlightSupersedeMask, payloadDelta, pruneEntities, queueWrite, reconcileClean, remember, renderSnapshot, restrictDelta, sourceSnapshot, syncEntityMetadata, token, versionedSource } from './persistence';
import type { EntityDelta, SupersedeMask } from './persistence';
import { t } from './ui';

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
export interface WorkspaceGroup { id: string; key: string; title: string; colorHex: string; items?: WorkspaceItem[]; itemIds?: string[]; isCollapsed: boolean;
  stageColumnId?: string | null; groupPriority?: number | null; defaultPropertyAssignment?: { propertyId: string; value: PropertyValue } | null }
export interface QueryResult {
  items: WorkspaceItem[]; groups: WorkspaceGroup[]; summaries: Record<string, unknown>;
  computedByItem: Record<string, Record<string, TypedCell>>; timelineSpans: Record<string, { startDate: number; endDate: number }>;
  total?: number; filteredTotal?: number;
  [key: string]: unknown;
}
export interface PageTodoSummary {
  id: string; pageId: string; targetPageId: string; text: string; checked: boolean; locked: boolean; updatedAt: number;
}
const readPage = async (id: string) => normalizePage(await request('pages.get', { id }));
const readDatabase = async (id: string) => normalizeDatabase(await request('workspace.database.get', { id }));
const readItem = async (id: string) => normalizeItem(await request('workspace.item.get', { id }));
let pageWriteQueue: Promise<void> = Promise.resolve();
onWorkspaceReplacement(() => { pageWriteQueue = Promise.resolve(); });
function sequentialPageWrite<T>(action: () => Promise<T>): Promise<T> {
  const generation = workspaceGeneration();
  const pending = pageWriteQueue.then(() => { assertWorkspaceGeneration(generation); return action(); }); pageWriteQueue = pending.then(() => undefined, () => undefined); return pending;
}
function replaceSyncedMirror(blocks: PageBlock[], sourceId: string, canonical: PageBlock[]): PageBlock[] {
  return blocks.map(block => ({
    ...block,
    children: block.type === 'syncedBlock' && block.syncedSourceId === sourceId
      ? structuredClone(canonical)
      : replaceSyncedMirror(block.children, sourceId, canonical),
    columns: block.columns.map(column => ({ ...column, blocks: replaceSyncedMirror(column.blocks, sourceId, canonical) })),
  }));
}
function jsonEqual(left: unknown, right: unknown): boolean {
  return Object.is(left, right) || JSON.stringify(left) === JSON.stringify(right);
}
function blockOwnProps(block: PageBlock): Record<string, unknown> {
  const { children: _children, columns: _columns, ...rest } = block;
  return rest;
}
function blockMergeConflict(): Error {
  return new Error(t('页面在别处被修改且与本地编辑同一内容块冲突，请复制更改后放弃或重新应用。', 'This page was modified elsewhere on the same block. Copy your changes, then discard or re-apply them.'));
}
function mergeColumnsThreeWay(base: PageBlock['columns'], local: PageBlock['columns'], server: PageBlock['columns']): PageBlock['columns'] {
  if (jsonEqual(base, local)) return server;
  if (jsonEqual(base, server) || jsonEqual(local, server)) return local;
  const baseById = new Map(base.map(col => [col.id, col]));
  const localById = new Map(local.map(col => [col.id, col]));
  const serverById = new Map(server.map(col => [col.id, col]));
  const mergedById = new Map<string, PageBlock['columns'][number]>();
  for (const [id, b] of baseById) {
    const l = localById.get(id), s = serverById.get(id);
    if (!l && !s) continue;
    if (!l && s) {
      if (!jsonEqual(b, s)) throw blockMergeConflict();
      continue;
    }
    if (l && !s) {
      if (!jsonEqual(b, l)) throw blockMergeConflict();
      continue;
    }
    if (l && s) {
      let widthRatio = s.widthRatio;
      if (l.widthRatio !== b.widthRatio) {
        if (s.widthRatio !== b.widthRatio && l.widthRatio !== s.widthRatio) throw blockMergeConflict();
        widthRatio = l.widthRatio;
      }
      mergedById.set(id, { ...s, widthRatio, blocks: mergeBlocksThreeWay(b.blocks, l.blocks, s.blocks) });
    }
  }
  const baseIds = base.map(col => col.id);
  const localIds = local.map(col => col.id);
  const serverIds = server.map(col => col.id);
  const localStructChanged = !jsonEqual(baseIds, localIds);
  const serverStructChanged = !jsonEqual(baseIds, serverIds);
  if (localStructChanged && serverStructChanged && !jsonEqual(localIds, serverIds)) throw blockMergeConflict();
  const order = localStructChanged ? local : server;
  return order.flatMap(col => {
    const merged = mergedById.get(col.id);
    if (merged) return [merged];
    return !baseById.has(col.id) ? [col] : [];
  });
}
function mergeBlocksThreeWay(base: PageBlock[], local: PageBlock[], server: PageBlock[]): PageBlock[] {
  if (jsonEqual(base, local)) return server;
  if (jsonEqual(base, server) || jsonEqual(local, server)) return local;
  const baseById = new Map(base.map(block => [block.id, block]));
  const localById = new Map(local.map(block => [block.id, block]));
  const serverById = new Map(server.map(block => [block.id, block]));
  const mergedById = new Map<string, PageBlock>();
  for (const [id, b] of baseById) {
    const l = localById.get(id), s = serverById.get(id);
    if (!l && !s) continue;
    if (!l && s) {
      if (!jsonEqual(b, s)) throw blockMergeConflict();
      continue;
    }
    if (l && !s) {
      if (!jsonEqual(b, l)) throw blockMergeConflict();
      continue;
    }
    if (l && s) {
      const ownB = blockOwnProps(b), ownL = blockOwnProps(l), ownS = blockOwnProps(s);
      const localOwnChanged = !jsonEqual(ownB, ownL);
      const serverOwnChanged = !jsonEqual(ownB, ownS);
      if (localOwnChanged && serverOwnChanged && !jsonEqual(ownL, ownS)) throw blockMergeConflict();
      const own = localOwnChanged ? ownL : ownS;
      const isSyncedMirror = own.type === 'syncedBlock' && typeof own.syncedSourceId === 'string' && own.syncedSourceId.trim() !== '';
      const children = isSyncedMirror ? s.children : mergeBlocksThreeWay(b.children, l.children, s.children);
      const columns = mergeColumnsThreeWay(b.columns, l.columns, s.columns);
      mergedById.set(id, { ...s, ...own, children, columns } as PageBlock);
    }
  }
  const baseSurviving = base.filter(block => mergedById.has(block.id)).map(block => block.id);
  const localSurviving = local.filter(block => mergedById.has(block.id)).map(block => block.id);
  const serverSurviving = server.filter(block => mergedById.has(block.id)).map(block => block.id);
  const localReordered = !jsonEqual(baseSurviving, localSurviving);
  const serverReordered = !jsonEqual(baseSurviving, serverSurviving);
  if (localReordered && serverReordered && !jsonEqual(localSurviving, serverSurviving)) throw blockMergeConflict();
  const insertAdded = (skeleton: PageBlock[], donor: PageBlock[], existingIds: Set<string>): PageBlock[] => {
    const result = [...skeleton];
    for (let i = 0; i < donor.length; i += 1) {
      const block = donor[i];
      if (baseById.has(block.id) || existingIds.has(block.id)) continue;
      existingIds.add(block.id);
      let anchorId: string | null = null;
      for (let j = i - 1; j >= 0; j -= 1) {
        if (existingIds.has(donor[j].id)) { anchorId = donor[j].id; break; }
      }
      if (!anchorId) result.unshift(block);
      else {
        const index = result.findIndex(item => item.id === anchorId);
        result.splice(index >= 0 ? index + 1 : result.length, 0, block);
      }
    }
    return result;
  };
  if (localReordered) {
    const skeleton = local.flatMap(block => mergedById.has(block.id) ? [mergedById.get(block.id)!] : !baseById.has(block.id) ? [block] : []);
    return insertAdded(skeleton, server, new Set(skeleton.map(block => block.id)));
  }
  const skeleton = server.flatMap(block => mergedById.has(block.id) ? [mergedById.get(block.id)!] : !baseById.has(block.id) ? [block] : []);
  return insertAdded(skeleton, local, new Set(skeleton.map(block => block.id)));
}
export function reconcilePageDraft(before: BlockPage, current: BlockPage, saved: BlockPage): BlockPage {
  const delta = entityDelta(before, current);
  if (deltaEmpty(delta)) return saved;
  const merged = applyDelta(saved, delta);
  if (Array.isArray(delta.fields.blocks)) {
    merged.blocks = mergeBlocksThreeWay(before.blocks, current.blocks, saved.blocks);
  }
  return merged;
}
function trackPage(value: BlockPage): BlockPage {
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
  async pages(): Promise<BlockPage[]> { return (await request<unknown[]>('pages.list', { includeTemplates: false, summaryOnly: true })).map(normalizePage); },
  async pageTodos(limit = 12): Promise<PageTodoSummary[]> {
    const rows = await request<unknown[]>('pages.todos', { limit });
    return Array.isArray(rows) ? rows as PageTodoSummary[] : [];
  },
  async page(id: string): Promise<BlockPage> { return trackPage(await readPage(id)); },
  async createPage(values: CreatePageInput): Promise<BlockPage> { return trackPage(normalizePage(await request('pages.create', { ...values }))); },
  async savePage(page: BlockPage): Promise<BlockPage> {
    const failedBefore = hasFailedWrite('page', page.id);
    const inFlight = hasInFlightWrite('page', page.id);
    const base = failedBefore ? (acknowledged<BlockPage>('page', page.id) ?? versionedSource('page', page)) : versionedSource('page', page);
    const changes = entityDelta(base, page);
    let revertMask: ReturnType<typeof inFlightSupersedeMask> = null;
    if (deltaEmpty(changes)) {
      const reconciled = reconcileClean<BlockPage>('page', page.id, page);
      if (reconciled) return reconciled;
      if (!inFlight) return renderSnapshot(acknowledged<BlockPage>('page', page.id) ?? page);
      revertMask = inFlightSupersedeMask('page', page.id);
      if (!revertMask) return renderSnapshot(acknowledged<BlockPage>('page', page.id) ?? page);
    }
    const sig = revertMask ? 'revert:' + JSON.stringify(page) : JSON.stringify(changes);
    return queueWrite<BlockPage>('page', page.id, sig, current => sequentialPageWrite(async () => {
      const ack = acknowledged<BlockPage>('page', page.id);
      const latest = ack && ack.updatedAt > current.updatedAt ? ack : current;
      const effective = revertMask ? restrictDelta(entityDelta(latest, page), revertMask) : changes;
      if (deltaEmpty(effective)) return latest;
      const fields = payloadDelta(latest, effective);
      dictionaryPatch(fields, effective, 'properties', 'propertiesPatch', 'removePropertyKeys');
      if (!revertMask && Array.isArray(fields.blocks) && latest.updatedAt !== base.updatedAt) {
        fields.blocks = mergeBlocksThreeWay(base.blocks, fields.blocks as PageBlock[], latest.blocks);
      }
      const rawSaved = await request<Record<string, unknown>>('pages.update', { id: page.id, ...fields, duringEditing: true, expectedUpdatedAt: token(latest.updatedAt) });
      const saved = normalizePage(rawSaved);
      if (saved.properties._syncedSource === 'true') {
        const mirrors = Array.isArray(rawSaved?.propagatedMirrors) ? rawSaved.propagatedMirrors : null;
        if (mirrors) {
          for (const entry of mirrors) {
            const mirror = object(entry);
            const mirrorId = typeof mirror.id === 'string' ? mirror.id : null;
            const mirrorPrevUpdatedAt = typeof mirror.previousUpdatedAt === 'number' && Number.isFinite(mirror.previousUpdatedAt) ? mirror.previousUpdatedAt : null;
            const mirrorUpdatedAt = typeof mirror.updatedAt === 'number' && Number.isFinite(mirror.updatedAt) ? mirror.updatedAt : null;
            if (!mirrorId || mirrorUpdatedAt === null || mirrorPrevUpdatedAt === null) continue;
            const existing = acknowledged<BlockPage>('page', mirrorId);
            if (existing) {
              syncEntityMetadata<BlockPage>('page', mirrorId, { blocks: replaceSyncedMirror(existing.blocks, saved.id, saved.blocks), updatedAt: mirrorUpdatedAt }, mirrorPrevUpdatedAt);
            }
          }
        } else {
          const references = await request<{ pageId: string }[]>('blocks.synced.references', { sourceId: saved.id });
          for (const id of new Set(references.map(reference => reference.pageId))) {
            acknowledgeSideEffect('page', await readPage(id));
          }
        }
      }
      return saved;
    }), { supersede: true, delta: revertMask ? undefined : changes });
  },
  async deletePage(id: string): Promise<void> {
    await deleteEntity('page', id, expectedUpdatedAt => request('pages.delete', { id, expectedUpdatedAt }).then(() => undefined));
  },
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
  async saveDatabase(database: WorkspaceDatabase, explicitChanges?: EntityDelta, precomputedRevertMask?: SupersedeMask | null): Promise<WorkspaceDatabase> {
    const failedBefore = hasFailedWrite('database', database.id);
    const inFlight = hasInFlightWrite('database', database.id) || precomputedRevertMask != null;
    let changes = explicitChanges ?? entityDelta(failedBefore ? (acknowledged<WorkspaceDatabase>('database', database.id) ?? versionedSource('database', database)) : versionedSource('database', database), database);
    if (failedBefore && explicitChanges) {
      const ack = acknowledged<WorkspaceDatabase>('database', database.id);
      if (ack) changes = entityDelta(ack, database);
    }
    let revertMask: SupersedeMask | null = null;
    if (deltaEmpty(changes)) {
      const reconciled = reconcileClean<WorkspaceDatabase>('database', database.id, database);
      if (reconciled) return reconciled;
      if (failedBefore) return Promise.reject(failedWriteError('database', database.id));
      if (!inFlight) return renderSnapshot(acknowledged<WorkspaceDatabase>('database', database.id) ?? database);
      revertMask = combineSupersedeMasks(precomputedRevertMask ?? null, inFlightSupersedeMask('database', database.id));
      if (!revertMask) return renderSnapshot(acknowledged<WorkspaceDatabase>('database', database.id) ?? database);
    }
    const sig = revertMask ? 'revert:' + JSON.stringify(database) : JSON.stringify(changes);
    return queueWrite<WorkspaceDatabase>('database', database.id, sig, async current => {
      const effective = revertMask ? restrictDelta(entityDelta(current, database), revertMask) : changes;
      if (deltaEmpty(effective)) return current;
      const saved = normalizeDatabase(await request('workspace.database.update', { id: database.id, ...payloadDelta(current, effective), expectedUpdatedAt: token(current.updatedAt) }));
      return { ...saved, advancedConfig: renderSnapshot(saved.advancedConfig) };
    }, { supersede: true, delta: revertMask ? undefined : changes });
  },
  async deleteDatabase(id: string): Promise<void> {
    await deleteEntity('database', id, expectedUpdatedAt => request('workspace.database.delete', { id, expectedUpdatedAt }).then(() => undefined));
    pruneEntities((key, value) => key.startsWith('item:') && value.databaseId === id);
  },
  async deleteColumn(databaseId: string, columnId: string, targetColumnId: string): Promise<{ database: WorkspaceDatabase; movedItems: WorkspaceItem[] }> {
    let movedItems: WorkspaceItem[] = [];
    const database = await queueWrite<WorkspaceDatabase>('database', databaseId, `delete-column:${columnId}:${targetColumnId}`, async current => {
      const response = object(await request('workspace.column.delete', {
        databaseId, columnId, targetColumnId, expectedUpdatedAt: token(current.updatedAt),
      }));
      const saved = normalizeDatabase(response.database ?? response);
      movedItems = Array.isArray(response.movedItems)
        ? response.movedItems.map(item => trackItem(normalizeItem(item)))
        : [];
      return { ...saved, advancedConfig: renderSnapshot(saved.advancedConfig) };
    });
    return { database, movedItems };
  },
  async items(databaseId: string): Promise<WorkspaceItem[]> {
    return (await request<unknown[]>('workspace.item.list', { databaseId, includeCompleted: true })).map(value => trackItem(normalizeItem(value)));
  },
  async createItem(databaseId: string, values: Partial<WorkspaceItem>): Promise<WorkspaceItem> {
    const clean = { ...values };
    if (clean.propertyValues) {
      const next: WorkspaceItem['propertyValues'] = {};
      for (const [k, v] of Object.entries(clean.propertyValues)) {
        if (v != null) next[k] = v;
      }
      clean.propertyValues = next;
    }
    return trackItem(normalizeItem(await request('workspace.item.create', { ...clean, databaseId })));
  },
  async applyTemplate(databaseId: string, templateId: string, overrides?: Partial<WorkspaceItem>): Promise<WorkspaceItem> {
    const saved = trackItem(normalizeItem(await request('workspace.template.apply', {
      databaseId, templateId, ...overrides,
    })));
    const database = await readDatabase(databaseId);
    acknowledgeSideEffect('database', { ...database, advancedConfig: renderSnapshot(database.advancedConfig) });
    return saved;
  },
  async saveItem(item: WorkspaceItem, explicitChanges?: EntityDelta, precomputedRevertMask?: SupersedeMask | null): Promise<WorkspaceItem> {
    const failedBefore = hasFailedWrite('item', item.id);
    const inFlight = hasInFlightWrite('item', item.id) || precomputedRevertMask != null;
    let changes = explicitChanges ?? entityDelta(failedBefore ? (acknowledged<WorkspaceItem>('item', item.id) ?? versionedSource('item', item)) : versionedSource('item', item), item);
    if (failedBefore && explicitChanges) {
      const ack = acknowledged<WorkspaceItem>('item', item.id);
      if (ack) changes = entityDelta(ack, item);
    }
    let revertMask: SupersedeMask | null = null;
    if (deltaEmpty(changes)) {
      const reconciled = reconcileClean<WorkspaceItem>('item', item.id, item);
      if (reconciled) return reconciled;
      if (failedBefore) return Promise.reject(failedWriteError('item', item.id));
      if (!inFlight) return renderSnapshot(acknowledged<WorkspaceItem>('item', item.id) ?? item);
      revertMask = combineSupersedeMasks(precomputedRevertMask ?? null, inFlightSupersedeMask('item', item.id));
      if (!revertMask) return renderSnapshot(acknowledged<WorkspaceItem>('item', item.id) ?? item);
    }
    const sig = revertMask ? 'revert:' + JSON.stringify(item) : JSON.stringify(changes);
    return queueWrite<WorkspaceItem>('item', item.id, sig, async current => {
      const effective = revertMask ? restrictDelta(entityDelta(current, item), revertMask) : changes;
      if (deltaEmpty(effective)) return current;
      const fields = payloadDelta(current, effective);
      dictionaryPatch(fields, effective, 'propertyValues', 'propertyValuesPatch', 'removePropertyValueKeys');
      let latest = current;
      if (typeof fields.columnId === 'string' && fields.columnId !== current.columnId) {
        const wantedCompleted = typeof fields.isCompleted === 'boolean' ? fields.isCompleted : undefined;
        latest = normalizeItem(await request('workspace.item.move', { id: item.id, columnId: fields.columnId,
          expectedUpdatedAt: token(current.updatedAt) }));
        delete fields.columnId;
        if (wantedCompleted === undefined || latest.isCompleted === wantedCompleted) {
          delete fields.isCompleted; delete fields.completedAt;
        }
      }
      if (!Object.keys(fields).length) return latest;
      return normalizeItem(await request('workspace.item.update', { id: item.id, ...fields, expectedUpdatedAt: token(latest.updatedAt) }));
    }, { supersede: true, delta: revertMask ? undefined : changes });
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
    return queueWrite<WorkspaceItem>('item', item.id, 'timeline:' + JSON.stringify(span), async current => {
      const saved = normalizeItem(await request('workspace.timeline.update', {
        itemId: item.id, ...span, expectedUpdatedAt: token(current.updatedAt),
      }));
      const database = await readDatabase(item.databaseId);
      acknowledgeSideEffect('database', { ...database, advancedConfig: renderSnapshot(database.advancedConfig) });
      return saved;
    });
  },
  async deleteItem(id: string): Promise<void> {
    await deleteEntity('item', id, expectedUpdatedAt => request('workspace.item.delete', { id, expectedUpdatedAt }).then(() => undefined));
  },
  async query(databaseId: string, config: DatabaseConfig, query: string): Promise<QueryResult> {
    const result = object(await request('workspace.query', { databaseId, config: queryConfiguration(databaseId, config), query,
      showCompleted: activeView(config)?.showCompleted ?? true, viewId: config.activeViewTabId, compactGroups: true }));
    if (!Array.isArray(result.items)) throw new Error('The workspace query did not return an items array.');
    return { ...result, items: result.items.map(value => trackItem(normalizeItem(value))),
      groups: Array.isArray(result.groups) ? result.groups as WorkspaceGroup[] : [], summaries: object(result.summaries),
      computedByItem: object(result.computedByItem) as Record<string, Record<string, TypedCell>>,
      timelineSpans: object(result.timelineSpans) as Record<string, { startDate: number; endDate: number }>,
      total: typeof result.total === 'number' ? result.total : undefined,
      filteredTotal: typeof result.filteredTotal === 'number' ? result.filteredTotal : undefined };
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
