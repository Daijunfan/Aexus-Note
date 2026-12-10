import { array } from './runtime.mjs';
import { button, created, exactSet, fixtureNote, inspector, note, rail, title, uiRPC } from './utility-helpers.mjs';

async function tagsUI(t, page) {
  await rail(t, page, '标签与智能文件夹', 'tags');
  await page.locator('.ax-tags-sidebar').waitFor();
}
const row = (page, name) => page.locator('.ax-tag-row').filter({ has: page.getByText(name, { exact: true }) });
const tagAction = async (page, tag, label) => {
  const value = row(page, tag);
  await value.hover(); await button(value, '标签操作：#' + tag).click();
  await page.locator('.ax-sidebar-menu').getByText(label, { exact: true }).click();
};
async function results(t, page, expected) {
  const names = expected.map(value => value.title);
  const actual = await t.until(() => page.locator('.ax-tag-result-list button span').allTextContents(),
    values => exactSet(values, names), 'Tag/Smart Folder result titles did not match the exact fixture set');
  t.evidence('actual_sidebar_result_titles', actual);
}
async function addTag(t, page, id, tag) {
  const panel = await inspector(t, page);
  await t.action('Add #' + tag + ' via the actual Inspector', async () => {
    await button(panel, '添加标签').click();
    const field = panel.getByRole('textbox', { name: '输入标签' });
    await field.fill('#' + tag); await field.press('Enter');
    await panel.getByText('#' + tag, { exact: true }).waitFor();
  });
  await t.until(() => note(t, id), value => value.tags.includes(tag), 'Tag missing from durable note');
}
const folders = async t => array(await t.rpc('smart-folder.list'));
const matchIDs = async (t, id) => array(await t.rpc('smart-folder.evaluate', { id })).map(n => n.id);
const tagName = (t, stem) => stem + t.h.runId.slice(0, 7) + t.engine;
const assign = (t, id, tags) => t.rpc('note.tags', { id, tags }, 'explicit_tagged_note_prerequisite_for_filter_UI');

export const U04 = {
  id: 'U04', title: 'Unicode nested tags, parent and intersection filters, rename propagation and removal',
  async run(t) {
    const parent = tagName(t, '研发'), leaf = parent + '/跨端', updated = parent + '/桌面', second = tagName(t, '同步');
    const base = await fixtureNote(t, 'parentOnly'), target = await fixtureNote(t, 'child');
    await assign(t, base.id, [parent]);
    const page = await t.reloadNote(target.id, target.title);
    await addTag(t, page, target.id, leaf); await addTag(t, page, target.id, second);
    await tagsUI(t, page);
    await t.action('Select the parent tag, then intersect a second tag', async () => {
      await row(page, parent).getByText(parent, { exact: true }).click(); await results(t, page, [base, target]);
      await row(page, second).getByText(second, { exact: true }).click(); await results(t, page, [target]);
    });
    const ids = array(await t.rpc('tag.notes', { tags: [parent, second], matchMode: 'all' })).map(n => n.id);
    t.assert(exactSet(ids, [target.id]), 'tag.notes intersection does not match sidebar');
    await t.action('Create a dependent Smart Folder using the child tag context menu',
      () => tagAction(page, leaf, '创建智能文件夹'));
    const saved = await t.until(async () => (await folders(t)).find(v => v.name === leaf), Boolean, 'Dependent folder absent');
    created(t, 'smart-folder', saved.id);
    // A folder and its tag can have the same visible name; address only the tag action.
    await t.action('Rename a nested tag through the sidebar and preserve existing rule linkage', async () => {
      const action = button(page, '标签操作：#' + leaf);
      await page.locator('.ax-tag-row').filter({ has: action }).hover(); await action.click();
      await page.locator('.ax-sidebar-menu').getByText('重命名标签…', { exact: true }).click();
      const field = page.locator('.ax-sidebar-dialog input');
      await field.fill(updated); await field.press('Enter'); await field.waitFor({ state: 'hidden' });
    });
    await uiRPC(t, 'tag.rename', event => event.payload.oldName === leaf && event.payload.newName === updated);
    const renamed = await note(t, target.id);
    t.assert(exactSet(renamed.tags, [updated, second]), 'Tag rename lost another tag or retained the stale leaf');
    t.assert((await folders(t)).find(f => f.id === saved.id)?.rules[0]?.tag?._0 === updated &&
      exactSet(await matchIDs(t, saved.id), [target.id]), 'Smart rules were not updated alongside tag rename');
    const fresh = await t.reloadNote(target.id, target.title); const panel = await inspector(t, fresh);
    await t.action('Remove the renamed tag from the actual reloaded Inspector',
      () => button(panel, '移除标签 ' + updated).click());
    await t.until(() => note(t, target.id), v => exactSet(v.tags, [second]), 'Inspector removed the wrong tag');
    const all = array(await t.rpc('tag.list')).map(v => v.name);
    t.assert(!all.includes(leaf) && !all.includes(updated) && all.includes(second) && all.includes(parent),
      'Tag index is stale after remove');
    t.assert((await matchIDs(t, saved.id)).length === 0, 'Dependent smart folder retained removed tag');
    await tagsUI(t, fresh); await row(fresh, parent).getByText(parent, { exact: true }).click();
    await results(t, fresh, [base]);
  },
};

async function smartMenu(page, name, command) {
  await row(page, name).hover();
  await button(page, '智能文件夹操作：' + name).click();
  await page.locator('.ax-sidebar-menu').getByText(command, { exact: true }).click();
}
export const U05 = {
  id: 'U05', title: 'Smart Folder UI creates, evaluates, edits and deletes All/Any rule sets',
  async run(t) {
    // Two unique tags yield a closed four-element population even in a shared test session.
    const lhs = tagName(t, '左'), rhs = tagName(t, '右'), name = title(t, 'rules');
    const fixtures = [];
    for (const [suffix, tags] of [['both', [lhs, rhs]], ['first', [lhs]], ['second', [rhs]], ['neither', []]]) {
      const value = await fixtureNote(t, suffix);
      if (tags.length) await assign(t, value.id, tags);
      fixtures.push(value);
    }
    const page = await t.newPage(); await tagsUI(t, page);
    const dialog = page.locator('.ax-smart-folder-dialog');
    await t.action('Create two actual Tag rules with All selected', async () => {
      await button(page.locator('.ax-tags-sidebar'), '新建智能文件夹').click();
      await dialog.getByPlaceholder('智能文件夹名称').fill(name);
      const inputs = dialog.getByRole('textbox', { name: '标签', exact: true });
      await inputs.first().fill(lhs); await button(dialog, '添加条件').click(); await inputs.nth(1).fill(rhs);
      await button(dialog, '全部条件').click(); await button(dialog, '保存').click(); await dialog.waitFor({ state: 'hidden' });
    });
    const folder = await t.until(async () => (await folders(t)).find(f => f.name === name), Boolean, 'No new Smart Folder');
    created(t, 'smart-folder', folder.id);
    t.assert(folder.matchMode === 'all' && exactSet(folder.rules.map(v => v.tag._0), [lhs, rhs]), 'Wrong rule payload');
    await row(page, name).getByText(name, { exact: true }).click();
    await results(t, page, fixtures.slice(0, 1));
    t.assert(exactSet(await matchIDs(t, folder.id), [fixtures[0].id]), 'All must match exactly the both-tags note');
    await t.action('Edit the existing folder to Any without losing either rule', async () => {
      await smartMenu(page, name, '编辑条件…');
      await button(dialog, '任一条件').click(); await button(dialog, '保存').click(); await dialog.waitFor({ state: 'hidden' });
    });
    await uiRPC(t, 'smart-folder.update', event => event.payload.id === folder.id && event.payload.matchMode === 'any');
    const expected = fixtures.slice(0, 3);
    await results(t, page, expected);
    t.assert(exactSet(await matchIDs(t, folder.id), expected.map(v => v.id)), 'Any should match exactly three fixtures');
    const fresh = await t.newPage(); await tagsUI(t, fresh);
    await row(fresh, name).getByText(name, { exact: true }).click(); await results(t, fresh, expected);
    t.assert((await folders(t)).find(f => f.id === folder.id)?.matchMode === 'any', 'Any mode did not persist');
    await t.capture(fresh, 'any-rules');
    await t.action('Delete the reloaded Smart Folder without deleting matching notes',
      () => smartMenu(fresh, name, '删除智能文件夹'));
    await uiRPC(t, 'smart-folder.delete', event => event.payload.id === folder.id);
    await row(fresh, name).waitFor({ state: 'hidden' });
    t.assert(!(await folders(t)).some(f => f.id === folder.id), 'Deleted Smart Folder still persisted');
    const remaining = array(await t.rpc('note.list')).map(n => n.id);
    t.assert(fixtures.every(v => remaining.includes(v.id)), 'Deleting a rule deleted note records');
    t.result.scope = 'Two distinct unique tag predicates exercise All/Any independently of other cases; no claim for every rule type.';
  },
};
