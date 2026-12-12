import { array, noteText, paragraphs, same } from './runtime.mjs';
import { actualNote, button, created, downloadedBytes, more, note, noteEditor, title, uiRPC } from './utility-helpers.mjs';

const structure = v => paragraphs(v).map(p => [p.style, p.isChecked === true, p.runs.map(r => r.text).join('')]);
export const U09 = {
  id: 'U09', title: 'Custom template save, search, structural preview and independent note creation',
  async run(t) {
    const page = await t.newPage(); const name = title(t, 'template'), description = title(t, 'description');
    const heading = title(t, 'heading'), task = title(t, 'task');
    const source = await actualNote(t, page, [title(t, 'source'), '## ' + heading, '[] ' + task]);
    t.assert(paragraphs(source.persisted).some(p => p.style === 'heading') && paragraphs(source.persisted).some(p => p.style === 'checklist'),
      'Template source lacks real heading/checklist formatting');
    const modal = page.locator('.ax-templates-dialog');
    await t.action('Save the actual note as a custom template with a distinct icon and description', async () => {
      await more(page, /^从模板新建笔记/);
      await button(modal.locator('.ax-dialog-footer'), /^将当前笔记存为模板/).click();
      await modal.getByLabel('模板名称', { exact: true }).fill(name);
      await modal.getByLabel('简介', { exact: true }).fill(description);
      const fields = await modal.locator('.ax-template-custom-form input').evaluateAll(inputs =>
        inputs.map(input => input.value));
      t.assert(fields[0] === name && fields[1] === description,
        'Switching quickly to the description redirected input into the template name');
      await button(modal.locator('.ax-template-icon-picker'), '星标').click();
      await button(modal.locator('.ax-dialog-footer'), /^保存模板/).click();
    });
    const written = await uiRPC(t, 'template.create', e => e.payload.noteId === source.id && e.payload.name === name);
    const list = array(await t.rpc('template.list'));
    const record = list.find(tpl => tpl.id === written.dataId);
    t.assert(record && !record.isBuiltIn && record.description === description && record.icon === 'star.fill' &&
      same(structure(record), structure(source.persisted)), 'Saved template does not preserve source structure or metadata');
    created(t, 'template', record.id);
    const option = modal.locator('[data-template-id="' + record.id + '"]');
    await t.action('Filter to custom templates, search by description and preview the saved template', async () => {
      await button(modal, '自定义').click();
      await modal.getByRole('textbox', { name: '查找模板' }).fill(description);
      await option.click();
      await modal.locator('.ax-template-preview-paper').getByText(heading, { exact: true }).waitFor();
      await modal.locator('.ax-template-preview .is-checklist').getByText(task, { exact: true }).waitFor();
      t.assert(await modal.getByRole('option').count() === 1, 'Description search matched unrelated templates');
    });
    await t.capture(page, 'template-preview');
    const existing = new Set(array(await t.rpc('note.list')).map(v => v.id));
    await t.action('Double click the saved template to create an independent note', () => option.dblclick());
    const applied = await uiRPC(t, 'template.apply', e => e.payload.id === record.id);
    const id = applied.dataId;
    t.assert(id && !existing.has(id), 'Template did not create a unique note ID');
    await noteEditor(page, id).waitFor();
    created(t, 'note', id);
    const copy = await note(t, id);
    t.assert(same(structure(copy), structure(source.persisted)), 'Applied note differs in paragraph styles, checking or content');
    await t.action('Check the cloned task without affecting the source template or note',
      () => noteEditor(page, id).locator('[data-aexus-toggle=check]').click());
    await t.saveNote(page, id, v => paragraphs(v).some(p => p.style === 'checklist' && p.isChecked), 'Copied task could not be edited independently');
    const snapshot = (await note(t, source.id)).document;
    const stored = array(await t.rpc('template.list')).find(v => v.id === record.id);
    t.assert(same(snapshot, source.persisted.document) && same(stored.document, record.document), 'Editing clone mutated original source or template');
    const fresh = await t.reloadNote(id, task);
    await noteEditor(fresh, id).locator('[data-style=heading]').filter({ hasText: heading }).waitFor();
  },
};

export const U12 = {
  id: 'U12', title: 'Single-note Markdown and HTML downloads: Unicode, escaping, semantics and source integrity',
  async run(t) {
    t.result.scope = 'Actual browser single-note export fallback only. Desktop save dialog, PDF, RTF and bulk directory export are excluded.';
    const page = await t.newPage(); const heading = title(t, '中文标题'), task = title(t, 'checked');
    const body = 'A & B <x-qa> 中文 😀';
    const source = await actualNote(t, page, [title(t, 'export'), '## ' + heading, body, '[] ' + task]);
    await t.action('Check the actual exported task', () => noteEditor(page, source.id).locator('[data-aexus-toggle=check]').click());
    const before = await t.saveNote(page, source.id, v => paragraphs(v).some(p => p.isChecked), 'Export checklist was not checked');
    const md = await downloadedBytes(t, page, 'note.md', () => more(page, /^Markdown \(\.md\)/));
    const html = await downloadedBytes(t, page, 'note.html', () => more(page, /^HTML \(\.html\)/));
    await uiRPC(t, 'note.export', e => e.payload.id === source.id && e.payload.format === 'markdown');
    await uiRPC(t, 'note.export', e => e.payload.id === source.id && e.payload.format === 'html');
    t.assert(/\.md$/i.test(md.suggested) && /\.html$/i.test(html.suggested), 'Export format did not match suggested filename');
    const lines = md.bytes.toString('utf8').split(/\r?\n/);
    t.assert(lines.includes('## ' + heading) && lines.includes('- [x] ' + task) && lines.includes(body), 'Exported Markdown lost actual content or semantics');
    const parsed = await page.evaluate(text => {
      const doc = new DOMParser().parseFromString(text, 'text/html');
      return { title: doc.title, heading: doc.querySelector('h2')?.textContent, content: doc.body.textContent,
        checked: doc.querySelectorAll('input[type=checkbox][disabled][checked]').length,
        checkedLabel: doc.querySelector('.checklist span')?.textContent, unescaped: doc.querySelectorAll('x-qa,script').length };
    }, html.bytes.toString('utf8'));
    t.assert(parsed.title === before.title && parsed.heading === heading && parsed.content.includes(body) &&
      parsed.checked === 1 && parsed.checkedLabel === task && !parsed.unescaped, 'Downloaded HTML did not escape text or preserve native structure');
    t.evidence('independent_download_parse', { lines, parsed });
    const after = await note(t, source.id);
    t.assert(same(after.document, before.document) && after.updatedAt === before.updatedAt && noteText(after).includes(body),
      'Read-only exports modified the source');
    await t.reloadNote(source.id, body);
  },
};
