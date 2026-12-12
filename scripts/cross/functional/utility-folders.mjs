import { array } from './runtime.mjs';
import { button, created, fixtureNote, more, note, noteEditor, title, uiRPC } from './utility-helpers.mjs';

export async function treeMenu(page, label, item) {
  const row = page.locator('.ax-tree-row').filter({ has: page.locator('.ax-tree-label').getByText(label, { exact: true }) });
  await row.hover(); await button(row, '更多操作：' + label).click();
  await page.locator('.ax-sidebar-menu').getByText(item, { exact: true }).click();
}
async function folder(t, page, name, parent = null) {
  await t.action('Create and inline-rename ' + name + ' through the folder tree', async () => {
    if (parent) await treeMenu(page, parent.name, '新建子文件夹');
    else await button(page.locator('.ax-tree-sidebar'), '新建文件夹').click();
    const input = page.locator('.ax-tree-rename input');
    await input.fill(name); await input.press('Enter'); await input.waitFor({ state: 'hidden' });
  });
  const saved = await t.until(async () => array(await t.rpc('folder.list')).find(f => f.name === name),
    value => value && (value.parentId ?? null) === (parent?.id ?? null), 'Folder name/parent not durable');
  created(t, 'folder', saved.id);
  return saved;
}
async function galleryOrder(t, page, entities, pinnedId = null) {
  const cards = page.locator('.ax-gallery [data-gallery-id]');
  // The note.pin reply precedes the gallery's asynchronous catalog refresh.
  // Observe the complete projection in one read, including the actual sections.
  const expected = entities.map(({ id, title }) => ({ id, title, section: id === pinnedId ? '置顶' : '笔记' }));
  const fixtureIds = entities.map(entity => entity.id);
  const read = () => cards.evaluateAll((nodes, ids) => nodes.filter(el => ids.includes(el.dataset.galleryId)).map(el => ({
    id: el.dataset.galleryId, title: el.querySelector('.ax-gallery-title strong')?.textContent,
    section: el.closest('.ax-gallery-section')?.getAttribute('aria-label'),
  })), fixtureIds);
  t.evidence('expected_gallery_projection', expected);
  const rendered = await t.until(read, rows => rows.length === expected.length && rows.every((row, index) =>
    row.id === expected[index].id && row.title === expected[index].title && row.section === expected[index].section),
  'Actual gallery did not show the exact ordered IDs, titles and pinned sections');
  t.evidence('ordered_gallery_fixture_ids', rendered.map(row => row.id));
  t.evidence('actual_gallery_projection', rendered);
}
export const U03 = {
  id: 'U03', title: 'Nested folder, move, pin, title sort and list/gallery identity',
  async run(t) {
    const keyword = title(t, 'gallerybody');
    const z = await fixtureNote(t, 'Zulu', 'Filler text. '.repeat(25) + keyword), b = await fixtureNote(t, 'Bravo'), a = await fixtureNote(t, 'Alpha');
    const old = await t.rpc('settings.get');
    try {
      const page = await t.reloadNote(z.id, z.title);
      const parent = await folder(t, page, title(t, 'parent'));
      const child = await folder(t, page, title(t, 'child'), parent);
      await t.action('Move the existing note to the actual nested folder', () => treeMenu(page, z.title, child.name));
      await t.until(() => note(t, z.id), n => n.folderId === child.id, 'Actual tree move did not persist folder membership');
      await t.action('Set real preferences to ascending title order without date groups', async () => {
        await button(page, '偏好设置').click();
        const dialog = page.locator('.ax-settings-dialog');
        const pick = async (field, option) => {
          await dialog.getByRole('combobox', { name: field, exact: true }).click();
          await page.getByRole('listbox', { name: field, exact: true })
            .getByRole('option', { name: option, exact: true }).click();
        };
        await pick('排序方式', '标题');
        await t.until(() => t.rpc('settings.get'), v => v.defaultSort === 'title', 'Title sort did not save');
        await pick('排序方向', '升序');
        await t.until(() => t.rpc('settings.get'), v => v.sortDirection === 'ascending', 'Title direction did not save');
        await dialog.getByRole('switch', { name: '按日期分组' }).uncheck();
        await t.until(() => t.rpc('settings.get'), v => v.groupByDate === false, 'Date grouping did not clear');
        await button(dialog, '关闭').click();
      });
      await t.action('Switch to Gallery through More Actions', () => more(page, /^切换到画廊视图/));
      await galleryOrder(t, page, [a, b, z]);
      await t.action('Search the full note body, sync the toolbar and return through Open in Editor', async () => {
        const header = page.locator('.ax-gallery-header');
        const search = header.getByRole('textbox', { name: '搜索画廊' });
        await search.fill(keyword);
        const card = page.locator('.ax-gallery [data-gallery-id]');
        await t.until(() => card.evaluateAll(rows => rows.map(row => row.dataset.galleryId)), ids => ids.length === 1 && ids[0] === z.id,
          'Gallery text search did not isolate the full body match');
        await header.getByText('搜索结果', { exact: true }).waitFor();
        await header.getByText('1 篇笔记', { exact: true }).waitFor();
        await page.locator('.ax-toolbar-search').getByText(keyword, { exact: true }).waitFor();
        await button(page, '全局搜索').click();
        const omni = page.locator('.ax-search-dialog').getByRole('combobox');
        await t.until(() => omni.inputValue(), value => value === keyword, 'Gallery query did not seed the global search');
        await omni.press('Escape');
        await page.locator('.ax-search-dialog').waitFor({ state: 'hidden' });
        await button(page, '清除当前搜索与筛选').click();
        t.assert(await search.inputValue() === '', 'Toolbar did not clear the shared Gallery search');
        await card.filter({ has: page.getByText(z.title, { exact: true }) }).waitFor();
        await button(header, '在编辑器中打开').click();
        await noteEditor(page, z.id).waitFor();
        await more(page, /^切换到画廊视图/);
      });
      await galleryOrder(t, page, [a, b, z]);
      await t.action('Right-click the Zulu card and pin it', async () => {
        await page.locator('[data-gallery-id="' + z.id + '"]').click({ button: 'right' });
        await t.clickVisibleCenter(page, page.getByRole('menuitem', { name: '置顶笔记', exact: true }));
      });
      await uiRPC(t, 'note.pin', e => e.payload.id === z.id);
      await t.until(() => note(t, z.id), v => v.isPinned && v.folderId === child.id, 'Pinned note lost folder or pin');
      await galleryOrder(t, page, [z, a, b], z.id);
      const fresh = await t.reloadNote(z.id, z.title);
      await t.action('Open the gallery in a new browser context', () => more(fresh, /^切换到画廊视图/));
      await galleryOrder(t, fresh, [z, a, b], z.id);
      await t.capture(fresh, 'pinned-gallery');
      await t.action('Double click a different physical gallery card to return to the editor',
        () => fresh.locator('[data-gallery-id="' + b.id + '"]').dblclick());
      await noteEditor(fresh, b.id).waitFor();
      t.assert(await t.selected(fresh) === b.id, 'Double click did not open that exact note');
      await more(fresh, /^切换到画廊视图/);
      await galleryOrder(t, fresh, [z, a, b], z.id);
      await t.action('Trash the selected pair through the gallery toolbar More Actions', async () => {
        const card = id => fresh.locator('[data-gallery-id="' + id + '"]');
        await card(a.id).click();
        await card(b.id).click({ modifiers: ['ControlOrMeta'] });
        await more(fresh, /^删除笔记/);
        const dialog = fresh.getByRole('dialog', { name: '移到最近删除？' });
        await dialog.getByText('将 2 篇笔记及其子页面移到最近删除。', { exact: true }).waitFor();
        await button(dialog, '移到最近删除').click();
      });
      await t.until(async () => Promise.all([a, b, z].map(value => note(t, value.id))),
        ([alpha, bravo, zulu]) => alpha.isDeleted && bravo.isDeleted && !zulu.isDeleted,
        'Gallery toolbar did not trash exactly the two selected notes');
    } finally {
      await t.rpc('settings.update', { defaultSort: old.defaultSort, sortDirection: old.sortDirection, groupByDate: old.groupByDate },
        'restore_only_isolated_sort_and_group_preferences');
    }
  },
};
