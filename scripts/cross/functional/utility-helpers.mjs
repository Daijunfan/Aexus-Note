import * as fs from 'node:fs/promises';
import path from 'node:path';
import { array, noteText, sha } from './runtime.mjs';

export const button = (root, name) => root.getByRole('button', { name, exact: typeof name === 'string' });
export const note = (t, id) => t.rpc('note.get', { id });
export const noteEditor = (page, id) => page.locator('.ax-note-editor[data-note-id="' + id + '"]');
export const primary = page => page.evaluate(() => /Mac|iPhone|iPad/.test(navigator.platform) ? 'Meta' : 'Control');
export const title = (t, suffix) => t.prefix + '-' + suffix;
export const created = (t, kind, id) => t.h.created.push({ case: t.result.id, engine: t.engine, kind, id });
export const exactSet = (actual, wanted) => actual.length === wanted.length && new Set(actual).size === wanted.length && wanted.every(id => actual.includes(id));

export async function fixtureNote(t, suffix, body = '') {
  const label = title(t, suffix);
  const value = await t.rpc('note.create', { title: label, text: label + (body ? '\n' + body : '') },
    'explicit_prerequisite_unique_note_for_utility_UI');
  t.assert(value.id && value.title === label, 'Fixture note did not preserve unique title');
  created(t, 'note', value.id);
  return value;
}
export async function actualNote(t, page, lines) {
  const { id, editor } = await t.createNote(page);
  await t.action('Type a unique real note through the editor', async () => {
    await editor.click();
    for (const [index, line] of lines.entries()) {
      if (index) await editor.press('Enter');
      await editor.pressSequentially(line);
    }
  });
  const persisted = await t.saveNote(page, id, value => noteText(value).includes(lines.at(-1).replace(/^(?:## |\[\] )/, '')),
    'UI fixture text was not saved');
  return { id, editor, persisted };
}
export async function more(page, label) {
  await button(page, '更多操作').click();
  await page.getByRole('menuitem', { name: label, exact: typeof label === 'string' }).click();
}
export async function rail(t, page, label, section) {
  await t.action('Open ' + label + ' through the actual More Views menu', async () => {
    await button(page.locator('.ax-activity-rail'), '更多视图').click();
    const menu = page.locator('.ax-sidebar-menu');
    await menu.locator('button').filter({ has: page.getByText(label, { exact: true }) }).click();
  });
  if (section) await page.locator('.ax-app[data-section="' + section + '"]').waitFor();
}
export async function inspector(t, page) {
  const side = page.locator('.ax-note-inspector');
  if (!(await side.isVisible())) await t.action('Open the actual Inspector', () => button(page, /^(笔记检查器|切换右侧检查器)(?:\s*\(|$)/).click());
  await side.waitFor({ state: 'visible' });
  return side;
}
export async function slashCommand(t, page, editor, command, beforeChoose) {
  await t.action('Select /' + command + ' in the real editor command completion', async () => {
    await editor.press('ControlOrMeta+A'); await editor.press('ArrowRight'); await editor.press('Enter');
    await editor.pressSequentially('/' + command);
    const choice = page.locator('.ax-editor-smart-menu').getByRole('option').filter({
      has: page.locator('strong').filter({ hasText: new RegExp('/' + command + '$') }),
    });
    if (beforeChoose) {
      await choice.waitFor();
      await beforeChoose();
    }
    await choice.click();
  });
}
export async function uiRPC(t, operation, match = () => true, from = 0) {
  const found = await t.until(async () => {
    await Promise.allSettled([...t.pending]);
    return t.result.rpc.slice(from).find(entry => entry.source === 'browser_UI' && entry.operation === operation && entry.ok && match(entry));
  }, Boolean, 'No matching successful browser operation: ' + operation);
  t.evidence('observed_UI_RPC', { operation, dataId: found.dataId, sha256: found.responseSha256 });
  return found;
}
export async function upload(t, page, id, files) {
  const safe = files.map(file => ({ ...file, name: t.prefix + '-' + file.name }));
  await t.action('Supply only generated in-memory bytes through the actual note file input', () =>
    noteEditor(page, id).locator('input[type=file]').setInputFiles(safe));
  const saved = await t.until(async () => {
    try { await t.flush(page); } catch (e) {
      if (!/附件正在保存|Wait for the attachment|attachment.*saving/i.test(e.message)) throw e;
    }
    return note(t, id);
  }, value => value.document?.segments?.filter(s => s.attachment?.attachmentId).length === safe.length,
  'Generated files were not persisted as attachment references');
  const result = [];
  for (const seg of saved.document.segments.filter(s => s.attachment?.attachmentId)) {
    const value = await t.rpc('attachment.get', { id: seg.attachment.attachmentId, includeData: true });
    const input = safe.find(file => file.name === value.filename);
    t.assert(input && value.noteId === id && typeof value.dataBase64 === 'string' &&
      sha(Buffer.from(value.dataBase64, 'base64')) === sha(input.buffer), 'Attachment name, owner or exact bytes differ');
    created(t, 'attachment', value.id);
    result.push({ id: value.id, filename: value.filename, kind: value.kind, mimeType: value.mimeType, sha256: sha(input.buffer) });
  }
  t.assert(exactSet(result.map(v => v.filename), safe.map(v => v.name)), 'Upload duplicated or lost a file');
  t.evidence('verified_own_files', result);
  return result;
}
export const attachments = async t => array(await t.rpc('attachment.list'));
export async function chooseAttachmentCategory(t, page, kind, expectedId) {
  const label = { audio: '录音', image: '图片与扫描件', file: '其他文件', all: '全部附件' }[kind];
  const sidebar = page.locator('.ax-attachments-sidebar .ax-attachment-categories');
  // The accessible button name also includes size and count. Match the exact
  // title inside the category, then verify the separate badge against Rust.
  const category = sidebar.locator('button.ax-attachment-category').filter({
    has: page.locator('.ax-attachment-category-text').getByText(label, { exact: true }),
  });
  const [files, notes] = await Promise.all([attachments(t), t.rpc('note.list')]);
  const ownerIds = new Set(array(notes.notes ?? notes).filter(n => !n.isLocked && !n.isDeleted).map(n => n.id));
  const expected = files.filter(f => ownerIds.has(f.noteId) && (kind === 'all' || f.kind === kind));
  t.assert(expected.some(f => f.id === expectedId), 'Generated attachment is missing from the expected category ' + label);
  const count = await t.until(() => category.locator('.ax-attachment-count').innerText(),
    text => text.trim() === String(expected.length), 'Incorrect attachment badge count for ' + label);
  await t.action('Select the actual sidebar attachment category ' + label, () => category.click());
  await t.until(() => category.getAttribute('aria-pressed'), pressed => pressed === 'true', 'Attachment category did not become active: ' + label);
  t.assert(await sidebar.locator('button[aria-pressed=true]').count() === 1, 'Multiple active attachment categories');
  t.evidence('attachment_sidebar_filter', { kind, label, count: Number(count), expected: expected.length, expectedId });
}
export async function downloadedBytes(t, page, suffix, action) {
  t.assert(/^[a-z0-9.-]+$/.test(suffix), 'Unsafe generated export suffix');
  const [file] = await Promise.all([page.waitForEvent('download'), t.action('Save real browser export ' + suffix, action)]);
  t.assert(!(await file.failure()), 'Browser download failed');
  const dest = path.join(t.h.output, t.prefix + '-' + suffix);
  await file.saveAs(dest);
  const bytes = await fs.readFile(dest);
  t.assert(bytes.length > 0, 'Downloaded output is empty');
  t.evidence('download', { suggested: file.suggestedFilename(), dest, bytes: bytes.length, sha256: sha(bytes) });
  return { bytes, suggested: file.suggestedFilename() };
}
