import { array, paragraphs, runs, noteText } from './runtime.mjs';
import { actualNote, button, created, fixtureNote, inspector, noteEditor, title, uiRPC } from './utility-helpers.mjs';
import { padReady } from './pad-helpers.mjs';

async function outline(t, page, panel, source, heading, stored) {
  const id = paragraphs(stored).find(p => p.style === 'heading' && p.runs.some(r => r.text === heading))?.id;
  t.assert(id, 'Inspector fixture has no durable heading ID');
  const element = noteEditor(page, source.id).locator('[data-paragraph-id="' + id + '"]');
  const visible = () => element.evaluate(node => {
    const box = node.getBoundingClientRect(), area = node.closest('.ax-note-editor-scroll').getBoundingClientRect();
    return box.top >= area.top && box.bottom <= area.bottom;
  });
  await t.action('Scroll away from the heading with real wheel input', async () => {
    await page.locator('.ax-note-editor-scroll').hover();
    await page.mouse.wheel(0, 2200);
  });
  await t.until(visible, value => !value, 'Outline fixture did not scroll outside the viewport');
  await t.action('Navigate to the offscreen stored paragraph from its Inspector outline button',
    () => button(panel.locator('.ax-inspector-outline'), heading).click());
  await t.until(visible, Boolean, 'Outline did not bring the expected heading back into view');
  const atHeading = () => element.evaluate(el => {
    const caret = getSelection();
    return document.activeElement === el.closest('.ProseMirror') && caret?.isCollapsed &&
      el.contains(caret.focusNode) && caret.focusOffset === 0;
  });
  await t.until(atHeading, Boolean, 'The outline scrolled but left the insertion point behind');
  await t.action('Open the nested heading from the gallery and type at its start', async () => {
    await page.keyboard.press('ControlOrMeta+2');
    await page.locator('.ax-gallery-card').first().waitFor();
    await button(panel.locator('.ax-inspector-outline'), heading).click();
    await page.locator('.ax-gallery-card').first().waitFor({ state: 'hidden' });
    await t.until(atHeading, Boolean, 'Gallery outline did not focus the requested heading');
    await page.keyboard.insertText('!');
    await t.until(() => element.textContent(), value => value.includes('!' + heading), 'Typing after the jump missed the heading');
    await page.keyboard.press('ControlOrMeta+z');
    await t.saveNote(page, source.id, n => noteText(n) === noteText(stored), 'Undo after outline navigation changed other text');
  });
  await t.action('Narrow drawer releases the underlying editor before an outline jump', async () => {
    const viewport = page.viewportSize();
    await page.setViewportSize({ width: 920, height: 620 });
    const drawer = page.locator('.ax-inspector-drawer');
    await drawer.waitFor();
    await t.clickVisibleCenter(page, button(drawer.locator('.ax-inspector-outline'), heading));
    await drawer.waitFor({ state: 'detached' });
    await t.until(atHeading, Boolean, 'Drawer did not release focus to the heading');
    await page.keyboard.insertText('X');
    await t.until(() => element.textContent(), value => value.includes('X' + heading), 'Drawer jump lost typing');
    await page.keyboard.press('ControlOrMeta+z');
    await t.saveNote(page, source.id, n => noteText(n) === noteText(stored), 'Undo after drawer jump changed content');
    await page.setViewportSize(viewport);
    await inspector(t, page);
  });
  t.evidence('actual_heading_scroll', { paragraphId: id, heading, wasOffscreen: true });
}
async function metrics(t, panel, stored) {
  const text = noteText(stored);
  const chars = [...new Intl.Segmenter('zh', { granularity: 'grapheme' }).segment(text)].length;
  const words = text.trim().split(/\s+/u).length;
  const values = await t.until(() => panel.locator('.ax-inspector-stat-grid strong').allTextContents(),
    v => Number(v[0]) === words && Number(v[1]) === chars, 'Inspector word/character counts differ from independently counted stored text');
  const progress = panel.getByRole('progressbar', { name: '待办进度' });
  await t.until(() => progress.evaluate(el => [el.value, el.max]), v => v[0] === 1 && v[1] === 2, 'Inspector progress must be 1/2');
  t.evidence('inspector_statistics', { actual: values, expected: { words, chars, checked: 1, total: 2 } });
}
export const U10 = {
  id: 'U10', title: 'Inspector outline jump, live counts, links, local graph, Pad compilation and block-page conversion',
  async run(t) {
    t.result.scope = 'Inspect actual sections by behavior, not a fixed count. Tag editing is U04; history restore is N09.';
    const target = await fixtureNote(t, 'link-destination'), page = await t.newPage();
    const heading = title(t, 'section');
    const source = await actualNote(t, page, ['# ' + title(t, 'source'), '## ' + heading,
      ...Array.from({ length: 40 }, (_, index) => 'line ' + index), 'link ']);
    await t.action('Create an outgoing wiki link and two real checklist tasks', async () => {
      await source.editor.pressSequentially('[[' + target.title);
      await page.locator('.ax-editor-smart-menu').getByRole('option').filter({ hasText: target.title }).click();
      await source.editor.press('Enter'); await source.editor.pressSequentially('[] One');
      await source.editor.press('Enter'); await source.editor.pressSequentially('Two');
      await noteEditor(page, source.id).locator('[data-aexus-toggle=check]').first().click();
    });
    const stored = await t.saveNote(page, source.id, v => runs(v).some(r => r.link?.note?.noteId === target.id) &&
      paragraphs(v).filter(p => p.style === 'checklist').length === 2 && paragraphs(v).some(p => p.isChecked),
    'Persisted note lacks wiki target or expected checklist state');
    const panel = await inspector(t, page);
    const sections = await panel.locator('.ax-inspector-section-heading').allTextContents();
    t.evidence('actual_inspector_section_titles', sections);
    for (const group of ['大纲', '统计', '标签', '双向链接', 'Pad 节点流图', '局部图谱', '版本历史']) {
      t.assert(sections.some(s => s.trim() === group), 'Missing actual inspector group ' + group);
    }
    t.assert(!sections.includes('关联工作区'), 'Empty Connected Studios section should be hidden');
    await t.action('Collapse and reopen the statistics group without leaving offscreen controls focusable', async () => {
      const stats = button(panel, '统计');
      await stats.click();
      await panel.locator('.ax-inspector-section-body[inert] .ax-inspector-stat-grid').waitFor({ state: 'attached' });
      await stats.click();
      await panel.locator('.ax-inspector-section-body:not([inert]) .ax-inspector-stat-grid').waitFor();
    });
    await metrics(t, panel, stored);
    await outline(t, page, panel, source, heading, stored);
    t.assert(array(await t.rpc('note.links', { id: source.id })).some(link => link.targetNoteId === target.id) &&
      array(await t.rpc('note.backlinks', { id: target.id })).some(link => link.sourceNoteId === source.id),
      'Independent link indexes are incomplete');
    await panel.locator('.ax-inspector-link-row').filter({ hasText: target.title }).waitFor();
    await t.capture(page, 'inspector');
    await t.action('Follow the local graph neighbor and return by its Inspector backlink', async () => {
      await button(panel.locator('.ax-inspector-local-graph'), target.title).click();
      await noteEditor(page, target.id).waitFor();
      const other = await inspector(t, page);
      await other.locator('.ax-inspector-link-row').filter({ hasText: stored.title }).click();
      await noteEditor(page, source.id).waitFor();
    });
    await inspector(t, page);
    await t.action('Compile the structured note through the actual Inspector', () => button(panel, '生成 Pad 节点流图').click());
    const output = await uiRPC(t, 'note.compileToCanvas', e => e.payload.id === source.id);
    t.assert(output.dataId, 'Inspector compilation returned no diagram');
    created(t, 'canvas', output.dataId);
    const diagram = await t.rpc('canvas.get', { id: output.dataId });
    const links = array(await t.rpc('canvas.binding.list', { noteId: source.id }));
    t.assert(diagram.nodeCount >= 2 && links.some(v => v.diagramId === diagram.id && v.noteId === source.id),
      'New diagram lacks real heading nodes or a corresponding root binding');
    await padReady(t, page, diagram.title);
    t.assert(await t.selected(page) === diagram.id, 'Compilation did not open the new Pad diagram');
    const reload = await t.reloadNote(source.id, heading);
    const reloadedInspector = await inspector(t, reload);
    const binding = reloadedInspector.locator('.ax-inspector-link-row').filter({ hasText: diagram.title }).filter({ has: reload.locator('small') }).first();
    await binding.waitFor({ state: 'visible' });
    await t.action('Open the actual compiled diagram again via its reloaded Inspector node binding', () => binding.click());
    await padReady(t, reload, diagram.title);
    t.assert(await t.selected(reload) === diagram.id, 'Reloaded binding navigated to another diagram');
    const convert = await t.reloadNote(source.id, heading), summary = await inspector(t, convert);
    await t.action('Convert this exact note to a block page with the Inspector button', () => button(summary, '转为块页面').click());
    const generated = await uiRPC(t, 'pages.fromNote', e => e.payload.noteId === source.id);
    t.assert(generated.dataId, 'No generated page ID');
    created(t, 'page', generated.dataId);
    const block = await t.rpc('pages.get', { id: generated.dataId });
    t.assert(block.linkedNoteId === source.id && block.title === stored.title && JSON.stringify(block.blocks).includes(heading),
      'Converted page has a different title, source link or missing heading');
    await convert.locator('.ax-block-page').waitFor();
    t.assert(await t.selected(convert) === block.id, 'Conversion did not open the new page');
    const reopened = await t.newPage(); await t.navigate(reopened, 'pages', block.id);
    await reopened.locator('.ax-block-page [contenteditable=true]').filter({ hasText: heading }).first().waitFor();
    t.evidence('source_diagram_page_linkage', { source: source.id, diagram: diagram.id, page: block.id, links });
  },
};
