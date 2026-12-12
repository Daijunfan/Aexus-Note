import { ensureMaster } from './notes.mjs';
import { button, created, exactSet, fixtureNote, note, noteEditor, primary, title, uiRPC } from './utility-helpers.mjs';

async function corpus(t, key) {
  const result = {};
  const create = async (kind, op, payload) => {
    const entity = await t.rpc(op, payload, 'explicit_unique_real_search_corpus_prerequisite');
    t.assert(entity.id, 'Missing prerequisite ' + kind);
    created(t, kind, entity.id);
    result[kind] = { id: entity.id, title: entity.title ?? entity.filename };
  };
  await create('note', 'note.create', { title: key + ' Note', text: key + ' Note\nBody ' + key + ' line' });
  await create('page', 'pages.create', { title: key + ' Page' });
  await create('database', 'workspace.database.create', { title: key + ' Database', defaultView: 'table' });
  await create('item', 'workspace.item.create', { databaseId: result.database.id, title: key + ' Record' });
  await create('topology', 'topology.create', { title: key + ' Map' });
  await create('canvas', 'canvas.create', { title: key + ' Canvas', autoBindNewNodes: false });
  const owner = await fixtureNote(t, 'attachment-owner');
  await create('attachment', 'attachment.import', { noteId: owner.id, filename: key + '-file.txt', mimeType: 'text/plain',
    appendToDocument: true, expectedUpdatedAt: owner.updatedAt,
    dataBase64: Buffer.from('Synthetic search attachment ' + t.prefix, 'utf8').toString('base64') });
  const attached = await note(t, owner.id);
  const target = attached.document.segments.find(s => s.attachment?.attachmentId === result.attachment.id);
  t.assert(target?.attachment?.id, 'Search attachment prerequisite is missing its real note segment');
  result.attachment.noteId = owner.id; result.attachment.segmentId = target.attachment.id;
  const locked = await fixtureNote(t, 'protected', key + ' hidden');
  const deleted = await fixtureNote(t, 'removed', key + ' deleted');
  await t.rpc('note.lock', { id: locked.id, password: t.h.password }, 'real_locked_search_exclusion_prerequisite');
  await t.rpc('note.delete', { id: deleted.id }, 'real_deleted_search_exclusion_prerequisite');
  const value = await note(t, locked.id);
  t.assert(value.isLocked && !JSON.stringify(value).includes(key + ' hidden'), 'Privacy fixture is not actually locked');
  t.evidence('real_search_corpus', { result, lockedId: locked.id, deletedId: deleted.id });
  return { result, excluded: [locked.id, deleted.id] };
}
const modal = page => page.locator('.ax-search-dialog');
const candidates = page => modal(page).getByRole('option');
async function query(t, page, key, shortcut = false) {
  const from = t.result.rpc.length;
  await t.action('Open real global search and type a rapidly replaced query', async () => {
    if (shortcut) await page.keyboard.press(await primary(page) + '+Shift+F');
    else await t.clickVisibleCenter(page, button(page, '全局搜索'));
    const input = modal(page).getByRole('combobox');
    await input.fill(key + 'discarded'); await input.fill(key);
  });
  await uiRPC(t, 'search', e => e.payload.query === key && e.payload.mode === 'omni', from);
  await modal(page).locator('[role=listbox][aria-busy=false]').waitFor();
}
async function category(t, page, label, entities) {
  const names = entities.map(v => v.title);
  const kind = { Notes: 'notes', Pad: 'pad', Map: 'map', 块页面: 'workspace', 'Pad 与 Map': 'canvas', 附件: 'attachments' }[label];
  const from = t.result.rpc.length;
  const term = await modal(page).getByRole('combobox').inputValue();
  await t.action('Choose the real search scope ' + label, async () => {
    const scope = button(modal(page), '搜索范围');
    // The dialog is vertically centred and moves when results change height.
    // Check stability before sending the one real pointer click in WebKit.
    await t.until(() => scope.evaluate(async element => {
      const first = element.getBoundingClientRect();
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      const last = element.getBoundingClientRect();
      return element.isConnected && first.top === last.top && first.left === last.left &&
        first.width === last.width && first.height === last.height;
    }), Boolean, 'Scope button did not settle after the results changed');
    await t.clickVisibleCenter(page, scope);
    const menu = page.getByRole('menu', { name: '搜索范围', exact: true });
    await t.clickVisibleCenter(page, menu.getByRole('menuitemcheckbox', { name: label, exact: true }));
    await modal(page).locator('.ax-omni-search[data-category="' + kind + '"]').waitFor();
  });
  await uiRPC(t, 'search', event => event.payload.query === term, from);
  await modal(page).locator('[role=listbox][aria-busy=false]').waitFor();
  const actual = await t.until(() => candidates(page).locator('strong').allTextContents(), v => exactSet(v, names),
    'Search category ' + label + ' has missing, extra or duplicate results');
  t.evidence('actual_search_category', { label, actual });
}
export const U08 = {
  id: 'U08', title: 'Global FTS seven entity types, category matching, privacy, keyboard navigation and command mode',
  async run(t) {
    t.result.scope = 'Real unscoped search, dropdown scopes, owner and attachment segment navigation, page and command activation.';
    const setup = await t.newPage(); await ensureMaster(t, setup);
    const key = 'Find' + t.h.runId.slice(0, 8) + t.engine;
    const { result: all, excluded } = await corpus(t, key);
    const page = await t.newPage();
    await query(t, page, key, true);
    const response = await t.rpc('search', { query: key, limit: 160 });
    const returned = response.results.map(v => v.kind + ':' + v.id);
    const expected = Object.entries(all).map(([kind, v]) => kind + ':' + v.id);
    t.evidence('independent_multi_entity_results', { returned, expected });
    t.assert(exactSet(returned, expected) && !response.results.some(v => excluded.includes(v.id)),
      'Real multi-entity search did not yield the exact seven expected entities, or leaked locked/deleted documents');
    const labels = await candidates(page).locator('strong').allTextContents();
    // Swift GlobalOmniSearchOverlay.hits includes these four groups in All; full FTS above must still match all seven.
    const general = ['note', 'page', 'canvas', 'topology'].map(kind => all[kind].title);
    t.assert(exactSet(labels, general), 'Unscoped search has wrong, stale or private hits');
    t.evidence('unscoped_search', { labels, expected: general });
    const fileHit = response.results.find(v => v.kind === 'attachment' && v.id === all.attachment.id);
    t.assert(fileHit?.noteId === all.attachment.noteId && fileHit.segmentId === all.attachment.segmentId,
      'Search did not identify the exact source note and attachment segment');
    t.assert(!await page.locator('.ax-toolbar-search').getByText(key, { exact: true }).count(),
      'Omni query leaked into the independent sidebar or gallery filter');
    await category(t, page, 'Notes', [all.note, all.page]);
    const noteOption = candidates(page).filter({ has: page.getByText(all.note.title, { exact: true }) });
    await noteOption.locator('small').filter({ hasText: 'Body ' + key }).waitFor();
    await category(t, page, '块页面', [all.page]);
    await category(t, page, 'Pad 与 Map', [all.canvas, all.topology]);
    await category(t, page, 'Pad', [all.canvas]); await category(t, page, 'Map', [all.topology]);
    await category(t, page, '附件', [all.attachment]);
    await t.action('Open the matching attachment from its real category',
      () => t.clickVisibleCenter(page, candidates(page).filter({ hasText: all.attachment.title })));
    const owner = noteEditor(page, fileHit.noteId);
    await owner.locator('[data-segment-id="' + fileHit.segmentId + '"]').filter({ hasText: all.attachment.title }).waitFor();
    const target = await page.evaluate(async () => (await import('/src/store/index.ts')).useWorkspaceStore.getState().activeTarget);
    t.assert(await t.selected(page) === fileHit.noteId && target.id === fileHit.noteId && target.subId === fileHit.segmentId,
      'Attachment search did not select the exact source note and file segment');
    t.evidence('attachment_search_navigation', { attachmentId: fileHit.id, target });
    const fresh = await t.newPage();
    await query(t, fresh, key); await category(t, fresh, 'Notes', [all.note, all.page]);
    await t.capture(fresh, 'search-notes');
    await t.action('Use arrow keys and Enter to open a matched block page', async () => {
      const input = modal(fresh).getByRole('combobox');
      await input.focus(); await fresh.mouse.move(2, 2);
      await input.press('ArrowDown');
      await modal(fresh).locator('[role=option][aria-selected=true] strong').filter({ hasText: all.page.title }).waitFor();
      await input.press('Enter');
    });
    const titleField = fresh.locator('textarea.ax-page-title');
    await t.until(() => titleField.inputValue(), v => v === all.page.title, 'Search did not show the matching page');
    t.assert(await t.selected(fresh) === all.page.id, 'Search keyboard navigation selected the wrong page');
    const commandPage = await t.newPage();
    await query(t, commandPage, key);
    await t.action('Choose the exact matching note, then execute >快捷键速查 in command mode', async () => {
      await t.clickVisibleCenter(commandPage, candidates(commandPage).filter({ hasText: all.note.title }));
      await noteEditor(commandPage, all.note.id).waitFor();
      await t.clickVisibleCenter(commandPage, button(commandPage, '全局搜索'));
      const input = modal(commandPage).getByRole('combobox');
      await input.waitFor();
      t.assert(await input.inputValue() === '', 'Reopening global search retained the previous query');
      await input.fill('>快捷键速查');
      await candidates(commandPage).filter({ hasText: '快捷键速查' }).waitFor();
      await input.press('Enter'); await commandPage.locator('.ax-shortcut-dialog').waitFor();
    });
  },
};
