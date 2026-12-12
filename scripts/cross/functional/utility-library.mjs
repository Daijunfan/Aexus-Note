import { array, noteText, sha } from './runtime.mjs';
import { actualNote, attachments, button, chooseAttachmentCategory, created, downloadedBytes, more, note, noteEditor, rail, title, uiRPC, upload } from './utility-helpers.mjs';
import { treeMenu } from './utility-folders.mjs';

const library = page => page.locator('.ax-attachment-workspace');
const tile = (page, file) => library(page).locator('.ax-attachment-tile').filter({
  has: page.locator('.ax-file-info').getByText(file.filename, { exact: true }),
});
async function selectedFileFooter(t, page, file) {
  const card = tile(page, file);
  await card.locator('.ax-attachment-preview').click();
  await t.until(() => t.selected(page), id => id === file.id, 'Library did not select exact generated attachment');
  t.assert(await card.getAttribute('aria-selected') === 'true', 'Library did not mark the actual card selected');
  const footer = library(page).locator('.ax-attachment-footer').filter({ has: page.getByText(file.filename, { exact: true }) });
  await footer.waitFor();
  return footer;
}
const dialog = page => page.locator('.ax-dialog[role="dialog"]');
export const U06 = {
  id: 'U06', title: 'Attachment library categories, preview, export, owner jump and unlink integrity',
  async run(t) {
    const page = await t.newPage(), name = title(t, 'library');
    const owner = await actualNote(t, page, [name]);
    const txt = Buffer.from(title(t, '中文 text content') + '\n', 'utf8');
    // A synthetic one-pixel PNG; no local image files or user data are loaded.
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
    const files = await upload(t, page, owner.id, [
      { name: 'document.txt', mimeType: 'text/plain', buffer: txt },
      { name: 'pixel.png', mimeType: 'image/png', buffer: png },
    ]);
    const document = files.find(v => v.kind === 'file'), image = files.find(v => v.kind === 'image');
    t.assert(document && image, 'Browser upload was not classified into file and image');
    await rail(t, page, '附件中心', 'attachments');
    const root = library(page);
    await t.action('Match exactly two attachments by owner; filter by type and preview the actual image', async () => {
      await root.getByRole('textbox', { name: '搜索附件' }).fill(name);
      await t.until(() => root.locator('.ax-attachment-tile').count(), n => n === 2, 'Title search did not isolate the two owner attachments');
      await chooseAttachmentCategory(t, page, 'image', image.id);
      t.assert(await root.locator('.ax-attachment-tile').count() === 1, 'Owner image filter did not isolate one card');
      await tile(page, image).locator('.ax-attachment-preview').dblclick();
      t.assert(await t.selected(page) === image.id, 'Preview selected a different attachment');
      await t.until(() => dialog(page).locator('img').evaluate(el => el.naturalWidth + ':' + el.naturalHeight),
        size => size === '1:1', 'Preview did not decode the generated image');
      t.assert(!await tile(page, document).isVisible(), 'Image filter still shows a document');
    });
    await t.capture(page, 'image-preview');
    const output = await downloadedBytes(t, page, 'image.png', () => button(dialog(page), /^导出/).click());
    t.assert(sha(output.bytes) === image.sha256, 'Exported file bytes differ from original input');
    await button(dialog(page), '关闭').click();
    await t.action('Filter by filename, select a file and open its source note', async () => {
      await chooseAttachmentCategory(t, page, 'file', document.id);
      await tile(page, document).waitFor();
      t.assert(!await tile(page, image).isVisible(), 'File category includes an image before filename filtering');
      await root.getByRole('textbox', { name: '搜索附件' }).fill(document.filename);
      const footer = await selectedFileFooter(t, page, document);
      t.assert(!await tile(page, image).isVisible(), 'File filter still shows an image');
      await button(footer, '打开源笔记').click();
    });
    await noteEditor(page, owner.id).waitFor();
    t.assert(await t.selected(page) === owner.id, 'Open source selected another note');
    await rail(t, page, '附件中心', 'attachments');
    await t.action('Delete only the generated text attachment through the library confirmation', async () => {
      await root.getByRole('textbox', { name: '搜索附件', exact: true }).fill('');
      await chooseAttachmentCategory(t, page, 'all', document.id);
      await tile(page, image).waitFor();
      const footer = await selectedFileFooter(t, page, document);
      await button(footer, '删除附件').click();
      const confirmation = page.getByRole('dialog', { name: '删除附件？', exact: true });
      t.assert((await confirmation.innerText()).includes(document.filename), 'Delete confirmation names the wrong attachment');
      await button(confirmation, '删除附件').click(); await confirmation.waitFor({ state: 'hidden' });
    });
    await uiRPC(t, 'attachment.delete', event => event.payload.id === document.id);
    const remaining = (await attachments(t)).filter(v => v.noteId === owner.id);
    const saved = await note(t, owner.id);
    t.assert(remaining.length === 1 && remaining[0].id === image.id && !JSON.stringify(saved.document).includes(document.id) &&
      saved.document.segments.some(s => s.attachment?.attachmentId === image.id) && noteText(saved).includes(name),
      'Delete did not update source and library consistently');
    const fresh = await t.reloadNote(owner.id, name);
    await rail(t, fresh, '附件中心', 'attachments');
    await tile(fresh, image).waitFor(); t.assert(!(await tile(fresh, document).count()), 'Removed attachment returned after reload');
  },
};

const trash = async t => array(await t.rpc('trash.list'));
const trashRow = (page, name) => page.locator('.ax-trash-row').filter({ has: page.getByText(name, { exact: true }) });
const searchHits = async (t, query) => (await t.rpc('search', { query, limit: 160 })).results;
const filter = (page, label) => page.locator('.ax-trash-filters').getByText(label, { exact: true }).click();
async function openPermanentDelete(page, name) {
  const label = '页面操作：' + name;
  await button(trashRow(page, name), label).click();
  await page.getByRole('menu', { name: label, exact: true })
    .getByRole('menuitem', { name: '永久删除…', exact: true }).click();
  const confirmation = page.getByRole('dialog', { name: '永久删除页面？', exact: true });
  await confirmation.getByText('将永久删除“' + name + '”。', { exact: true }).waitFor();
  return confirmation;
}
export const U07 = {
  id: 'U07', title: 'Note and block-page trash, category isolation, recovery and confirmed permanent deletion',
  async run(t) {
    t.result.scope = 'Actual UI lifecycle for new note and page; no clock manipulation or 30-day expiry claim.';
    const pageName = title(t, 'block-page'), noteName = title(t, 'discard');
    const block = await t.rpc('pages.create', { title: pageName }, 'prerequisite_active_page_for_trash_UI');
    t.assert(block.id && !block.isDeleted && block.title === pageName, 'Active page prerequisite missing');
    created(t, 'page', block.id);
    const page = await t.newPage(), owner = await actualNote(t, page, [noteName]);
    t.assert((await searchHits(t, noteName)).some(v => v.id === owner.id), 'FTS note prerequisite missing');
    await t.action('Move the actual note to Recently Deleted with confirmation', async () => {
      await more(page, /^删除笔记/); await button(dialog(page), '移到最近删除').click();
      await dialog(page).waitFor({ state: 'hidden' });
    });
    await uiRPC(t, 'note.delete', e => e.payload.id === owner.id);
    await t.action('Move the independent block page to trash via its tree menu',
      () => treeMenu(page, pageName, '移到最近删除'));
    await uiRPC(t, 'tree.delete', e => e.payload.id === block.id && e.payload.kind === 'notion');
    const rows = await trash(t);
    t.assert(rows.some(v => v.id === owner.id && v.kind === 'notes') && rows.some(v => v.id === block.id && v.kind === 'notion'),
      'Trash lacks either the deleted note or the block page');
    t.assert(!(await searchHits(t, noteName)).some(v => v.id === owner.id), 'Deleted note still appears in normal search');
    await rail(t, page, '最近删除', 'trash');
    await t.action('Filter by block page and restore the exact page ID', async () => {
      await filter(page, '块页面'); await trashRow(page, pageName).waitFor();
      t.assert(!await trashRow(page, noteName).count(), 'Page-only trash included the note');
      await button(trashRow(page, pageName), '恢复 ' + pageName).click();
    });
    await uiRPC(t, 'trash.restore', e => e.payload.id === block.id && e.payload.kind === 'notion');
    t.assert((await t.rpc('pages.get', { id: block.id })).isDeleted === false, 'Restored block page is still deleted');
    await filter(page, '笔记');
    await t.action('Restore the note through the filtered trash, then open it', async () => {
      await t.clickVisibleCenter(page, button(trashRow(page, noteName), '恢复 ' + noteName));
      await t.clickVisibleCenter(page, page.locator('.ax-restored-notice').filter({ hasText: noteName }).getByRole('button', { name: '打开页面' }));
    });
    await noteEditor(page, owner.id).waitFor();
    t.assert((await note(t, owner.id)).isDeleted === false && (await searchHits(t, noteName)).some(v => v.id === owner.id),
      'Restored note did not re-enter normal search');
    await t.action('Move the same note back to trash and cancel its first permanent-delete attempt', async () => {
      await more(page, /^删除笔记/); await button(dialog(page), '移到最近删除').click();
      await dialog(page).waitFor({ state: 'hidden' });
      await rail(t, page, '最近删除', 'trash'); await filter(page, '笔记');
      const confirmation = await openPermanentDelete(page, noteName);
      await button(confirmation, '取消').click(); await confirmation.waitFor({ state: 'hidden' });
    });
    t.assert((await trash(t)).some(v => v.id === owner.id), 'Cancelling permanent deletion removed the note');
    await t.capture(page, 'trash-cancel');
    await t.action('Confirm permanent deletion for only that note', async () => {
      const confirmation = await openPermanentDelete(page, noteName);
      await button(confirmation, '永久删除').click(); await confirmation.waitFor({ state: 'hidden' });
    });
    await uiRPC(t, 'trash.purge', e => e.payload.id === owner.id && e.payload.kind === 'notes');
    const fresh = await t.newPage(); await rail(t, fresh, '最近删除', 'trash');
    await fresh.locator('.ax-trash-workspace').waitFor();
    await uiRPC(t, 'trash.list');
    const deleted = await trash(t);
    t.assert(!deleted.some(v => [owner.id, block.id].includes(v.id)) && !(await searchHits(t, noteName)).some(v => v.id === owner.id) &&
      !array(await t.rpc('note.list', { includeDeleted: true })).some(v => v.id === owner.id) &&
      array(await t.rpc('pages.list')).some(v => v.id === block.id && v.title === pageName),
      'Permanent purge did not remove only the selected note');
    t.assert(!(await trashRow(fresh, noteName).count()) && !(await trashRow(fresh, pageName).count()), 'Deleted rows resurfaced in fresh trash');
  },
};
