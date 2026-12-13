import { array, noteText, same } from './runtime.mjs';
import { newDatabase, newTableItem, database, item, items, tableRow, addView, selectView, ensureSixViews,
  reloadDatabase, dragPointer } from './workspace-helpers.mjs';

async function dragBlock(page, from, to, after = false) {
  const handle = from.locator('.ax-block-gutter [draggable=true]').first();
  await from.hover(); await handle.hover();
  const start = await handle.boundingBox(), end = await to.boundingBox();
  const x = end.x + 32, y = end.y + (after ? end.height - 4 : 5);
  await page.mouse.move(start.x + start.width / 2, start.y + start.height / 2);
  await page.mouse.down();
  try {
    await page.mouse.move(x, y, { steps: 12 });
    await page.mouse.move(x + 1, y);
  } finally { await page.mouse.up(); }
}

export const workspaceViewCases = [
  { id: 'W07', title: 'Calendar creation and Timeline move/resize dates', async run(t) {
    const { page, id } = await newDatabase(t);
    await addView(t, page, id, 'calendar');
    const today = await page.evaluate(() => { const date = new Date(); date.setHours(0, 0, 0, 0); return date.getTime() / 1000; });
    const title = t.prefix + '-scheduled';
    await t.action('Create record using actual Calendar today-cell add form', async () => {
      await page.locator('.ax-calendar-day.is-today').hover();
      await page.locator('.ax-calendar-day.is-today').getByRole('button', { name: '添加此日到期的任务', exact: true }).click();
      await page.getByRole('textbox', { name: '任务标题', exact: true }).fill(title);
      await page.getByRole('textbox', { name: '任务标题', exact: true }).press('Enter');
    });
    const created = (await t.until(() => items(t, id), values => values.some(value => value.title === title), 'Calendar task creation did not persist')).find(value => value.title === title);
    t.assert(created.dueDate === today && created.hasTime === false, 'Calendar actual day and stored dueDate differ');
    await page.locator('.ax-calendar-day.is-today .ax-calendar-task-title', { hasText: title }).waitFor();
    await addView(t, page, id, 'timeline');
    await page.locator('.ax-timeline-scale-tabs').getByRole('button', { name: '天', exact: true }).click();
    await t.until(() => database(t, id), value => value.advancedConfig.timelineScale === 'day', 'Timeline day scale was not saved');
    const bar = page.locator('.ax-timeline-bar').filter({ hasText: title });
    const dayScale = page.locator('.ax-timeline-scale-tabs').getByRole('button', { name: '天', exact: true, pressed: true });
    await dayScale.waitFor({ state: 'visible' }); await bar.waitFor({ state: 'visible' });
    const column = await page.locator('.ax-timeline-column').first().boundingBox();
    t.assert(column && column.width > 0, 'Actual Timeline date column has no width');
    const move = await t.action('Drag actual Timeline bar by two rendered date columns', () => dragPointer(page, bar, 2 * column.width));
    t.evidence('trusted_timeline_move', move);
    let db = await t.until(() => database(t, id), value => value.advancedConfig.timelineSpansByKey?.[created.id]?.startDate === today + 2 * 86400,
      'Timeline move did not persist expected start date');
    let span = db.advancedConfig.timelineSpansByKey[created.id], saved = await item(t, created.id);
    t.assert(span.endDate === today + 2 * 86400 && saved.dueDate === span.endDate, 'Timeline move failed to keep single-day duration / dueDate coherent');
    const resize = await t.action('Resize actual Timeline right handle by three rendered date columns', () =>
      dragPointer(page, page.locator('.ax-timeline-bar-wrap').filter({ has: bar }).locator('.ax-timeline-resize'), 3 * column.width));
    t.evidence('trusted_timeline_resize', resize);
    db = await t.until(() => database(t, id), value => value.advancedConfig.timelineSpansByKey?.[created.id]?.endDate === today + 5 * 86400,
      'Timeline resize did not persist expected end date');
    span = db.advancedConfig.timelineSpansByKey[created.id]; saved = await item(t, created.id);
    t.assert(span.startDate === today + 2 * 86400 && saved.dueDate === span.endDate, 'Timeline resize changed the start or lost dueDate coherence');
    const fresh = await reloadDatabase(t, id, 'timeline');
    await fresh.locator('.ax-timeline-bar', { hasText: title }).waitFor();
    const duration = fresh.locator('.ax-timeline-name-row').filter({ has: fresh.locator('.ax-timeline-name', { hasText: title }) }).locator('.ax-timeline-duration');
    t.assert(await duration.innerText() === '4天', 'Fresh Timeline duration does not represent persisted four-day span');
    await selectView(t, fresh, id, 'calendar');
    await fresh.locator('.ax-calendar-task-title', { hasText: title }).waitFor();
    t.evidence('calendar_to_timeline_persistence', { originalDue: today, item: saved, span, pointerColumnWidth: column.width });
  }},
  { id: 'W08', title: 'Shared record identity across all six views', async run(t) {
    const { page, id } = await newDatabase(t);
    const record = await newTableItem(t, page, id, t.prefix + '-shared');
    await ensureSixViews(t, page, id);
    await selectView(t, page, id, 'list');
    const listRow = page.locator('.ax-list-item[data-item-id="' + record.id + '"]');
    await t.action('Reveal the actual List row actions and flag the shared record', async () => {
      // List rows keep unflagged actions non-interactive until hover, selection or keyboard focus.
      await listRow.hover();
      const flag = listRow.getByRole('button', { name: '标旗', exact: true });
      t.assert(await flag.getAttribute('aria-pressed') === 'false', 'New List record was already flagged');
      await flag.click();
      await listRow.getByRole('button', { name: '标旗', exact: true, pressed: true }).waitFor();
    });
    await t.until(() => item(t, record.id), value => value.isFlagged === true, 'List flag did not persist on shared record');
    await selectView(t, page, id, 'gallery');
    const card = page.locator('.ax-item-card.is-gallery').filter({ has: page.locator('.ax-card-title strong', { hasText: record.title }) });
    await t.action('Complete same actual record from Gallery', async () => {
      await card.getByRole('checkbox', { name: '标记为已完成', exact: true, checked: false }).click();
      await card.getByRole('checkbox', { name: '标记为未完成', exact: true, checked: true }).waitFor();
    });
    await t.until(() => item(t, record.id), value => value.isFlagged === true && value.isCompleted === true, 'Gallery completion lost shared List flag');
    for (const type of ['table', 'board', 'timeline', 'list', 'calendar', 'gallery']) {
      await selectView(t, page, id, type);
      const region = page.locator('.ax-database-content.view-' + type);
      await t.until(() => region.innerText(), text => text.includes(record.title), 'Shared record not rendered in actual ' + type + ' view');
      const stored = await items(t, id);
      t.assert(stored.length === 1 && stored[0].id === record.id && stored[0].isFlagged && stored[0].isCompleted,
        'View switch duplicated record or lost mutations: ' + type);
      await t.capture(page, type);
    }
    const fresh = await reloadDatabase(t, id, 'gallery');
    t.assert(await fresh.locator('.ax-item-card.is-gallery.is-completed').count() === 1, 'Fresh Gallery lost completion');
    await selectView(t, fresh, id, 'table');
    t.assert(await tableRow(fresh, record.title).locator('.ax-table-title.is-completed').count() === 1, 'Fresh Table does not reflect same completion');
    t.evidence('shared_record', await item(t, record.id));
  }},
  { id: 'W09', title: 'Pages block edits and Convert to Note', async run(t) {
    const page = await t.newPage(); await t.navigate(page, 'pages', null);
    const before = new Set(array(await t.rpc('pages.list', { includeTemplates: false })).map(value => value.id));
    await t.action('Create actual block Page from the Page Tools menu', async () => {
      await t.clickVisibleCenter(page, page.getByRole('button', { name: '页面工具', exact: true }));
      await t.clickVisibleCenter(page, page.getByRole('menuitem', { name: '新建页面', exact: true }));
    });
    const id = await t.until(() => t.selected(page), value => typeof value === 'string' && !before.has(value), 'New Page UI did not select new record');
    t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'page', id });
    await page.getByRole('textbox', { name: '页面标题', exact: true }).fill(t.prefix + '-Page');
    const editor = () => page.locator('.ax-block-page [contenteditable="true"]').last();
    const command = async (text, label) => {
      await editor().fill('/' + text);
      await page.locator('.ax-slash-menu').getByRole('option').filter({ hasText: label }).click();
    };
    await t.action('Use actual Page slash commands to create heading, checked todo, and nested columns', async () => {
      await command('h1', '一级标题'); await editor().fill('页面章节中文');
      await page.locator('.ax-block-page .ax-page-bottom-insert').click();
      await command('todo', '待办事项'); await editor().fill('页面待办验收');
      await page.getByRole('button', { name: '切换待办状态', exact: true }).click();
      await page.locator('.ax-block-page .ax-page-bottom-insert').click();
      await command('columns', '两栏布局');
      const columns = page.locator('.ax-block-columns > .ax-block-column');
      await columns.nth(1).waitFor({ state: 'visible' });
      t.assert(await columns.count() === 2, 'Two-column slash command did not produce exactly two visible column containers');
      await columns.nth(0).locator('[contenteditable="true"]').fill('第一列正文');
      await columns.nth(1).locator('[contenteditable="true"]').fill('第二列正文');
    });
    await t.flush(page);
    let saved = await t.until(() => t.rpc('pages.get', { id }), value => value.blocks.some(block => block.type === 'heading1' && block.text === '页面章节中文')
      && value.blocks.some(block => block.type === 'todo' && block.text === '页面待办验收' && block.isChecked)
      && value.blocks.some(block => block.type === 'columnList' && block.columns.length === 2), 'Real block edits did not persist their types/nesting');
    const columns = saved.blocks.find(block => block.type === 'columnList').columns;
    t.assert(columns[0].blocks[0].text === '第一列正文' && columns[1].blocks[0].text === '第二列正文', 'Nested column content did not persist');
    const fresh = await t.newPage(); await t.navigate(fresh, 'pages', id);
    await fresh.locator('.ax-block-row.block-columnList').waitFor();
    t.assert((await fresh.locator('.ax-block-page').innerText()).includes('第二列正文'), 'Fresh Page lost nested content');
    const sync = async (currentPage, label) => {
      await currentPage.locator('.ax-detail').getByRole('button', { name: '页面选项', exact: true }).click();
      await currentPage.getByRole('menuitem', { name: label, exact: true }).click();
      return t.until(() => t.rpc('pages.get', { id }), value => !!value.linkedNoteId, 'Convert to Note did not persist link');
    };
    await t.action('Convert actual block Page to linked Note through Page Options', async () => { saved = await sync(fresh, '转为传统笔记'); });
    const noteId = saved.linkedNoteId;
    let note = await t.rpc('note.get', { id: noteId });
    t.assert(noteText(note).includes('页面章节中文') && noteText(note).includes('第一列正文') && noteText(note).includes('第二列正文'), 'Converted Note omitted actual block or nested column content');
    const originalNoteIds = array(await t.rpc('note.list')).map(value => value.id).sort();
    const reopened = await t.newPage(); await t.navigate(reopened, 'pages', id);
    await reopened.locator('.ax-block-row.block-heading1 [contenteditable="true"]').fill('页面章节二次更新');
    await t.flush(reopened);
    await t.action('Synchronize edited actual Page into existing linked Note again', () => sync(reopened, '重新同步内容至关联笔记'));
    note = await t.until(() => t.rpc('note.get', { id: noteId }), value => noteText(value).includes('页面章节二次更新'), 'Second Convert to Note did not update existing linked Note');
    saved = await t.rpc('pages.get', { id });
    t.assert(saved.linkedNoteId === noteId && same(array(await t.rpc('note.list')).map(value => value.id).sort(), originalNoteIds), 'Repeat conversion created duplicate linked Note');
    await t.action('Open the same linked Note using the Page Options action', async () => {
      await reopened.locator('.ax-detail').getByRole('button', { name: '页面选项', exact: true }).click();
      await reopened.getByRole('menuitem', { name: '打开关联笔记', exact: true }).click();
      await t.until(() => t.selected(reopened), value => value === noteId, 'Page Options did not open the exact linked Note');
    });
    await t.reloadNote(noteId, '页面章节二次更新');
    t.evidence('converted_page_and_note', { page: saved, noteId, document: note.document });
  }},
  { id: 'W10', title: 'Pages home recent items, daily brief reuse and a nested to-do toggle', async run(t) {
    const note = await t.rpc('note.create', { title: t.prefix + '-Note', text: t.prefix + '-Note\nRecent Notes item' });
    const taskText = t.prefix + '-Nested Page Task';
    const source = await t.rpc('pages.create', { title: t.prefix + '-Page', blocks: [
      { type: 'toggle', text: 'Audit', children: [{ type: 'todo', text: taskText, isChecked: false }] },
    ] });
    const taskId = source.blocks[0].children[0].id;
    const page = await t.newPage();
    await t.navigate(page, 'pages', null);
    const openTools = () => page.getByRole('button', { name: '页面工具', exact: true }).click();
    const goHome = () => page.getByRole('navigation', { name: '页面导航', exact: true }).getByRole('button', { name: '页面主页', exact: true }).click();
    const dailyBrief = () => page.getByRole('menuitem', { name: '今日手记', exact: true }).click();
    const recent = page.getByRole('region', { name: '最近编辑', exact: true });
    const recentRow = entry => recent.locator('.ax-pages-recent-row').filter({ hasText: entry.title });
    await t.action('Open the genuine recent Note and Page using their home rows', async () => {
      await recentRow(note).waitFor();
      await recentRow(source).waitFor();
      t.assert(await recent.locator('.ax-pages-recent-row').count() <= 8, 'Recently Edited exceeded the Swift limit');
      await recentRow(note).click();
      await t.until(() => t.selected(page), id => id === note.id, 'Recent Note row selected the wrong entity');
      await t.navigate(page, 'pages', null);
      await recentRow(source).click();
      await t.until(() => t.selected(page), id => id === source.id, 'Recent Page row selected the wrong entity');
      await goHome();
    });
    const dailyTitle = await page.evaluate(() => {
      const date = new Date();
      const key = [date.getFullYear(), date.getMonth() + 1, date.getDate()].map((value, index) => index ? String(value).padStart(2, '0') : value).join('-');
      return key + ' · 今日情报与行动手记';
    });
    await t.action('Open today’s brief twice through Page Tools', async () => {
      await openTools(); await dailyBrief();
      await t.until(() => page.getByRole('textbox', { name: '页面标题', exact: true }).inputValue(),
        value => value === dailyTitle, 'Daily Brief did not open the local-date starter page');
      const dailyId = await t.selected(page);
      const created = await t.rpc('pages.get', { id: dailyId });
      t.assert(created.blocks.filter(block => block.type === 'todo').length === 3, 'Daily Brief starter lost its three priority blocks');
      await goHome();
      await openTools(); await dailyBrief();
      await t.until(() => t.selected(page), id => id === dailyId, 'Opening the brief again did not reuse its exact ID');
      t.assert(array(await t.rpc('pages.list')).filter(value => value.title === dailyTitle).length === 1, 'Repeated Daily Brief created a duplicate');
      await goHome();
    });
    await t.action('Complete a nested todo from the Pages home checklist', async () => {
      await openTools();
      await page.getByRole('menuitem', { name: '显示页面待办', exact: true }).click();
      const row = page.getByRole('region', { name: '页面待办', exact: true }).locator('.ax-pages-todo-row').filter({ hasText: taskText });
      await row.getByRole('button', { name: '标为已完成', exact: true }).click();
      await row.getByRole('button', { name: '标为未完成', exact: true }).waitFor();
      const persisted = await t.rpc('pages.get', { id: source.id });
      const task = persisted.blocks[0].children.find(block => block.id === taskId);
      t.assert(task?.isChecked === true && task.text === taskText, 'Home checklist did not persist the exact nested block');
      await row.getByRole('button', { name: taskText, exact: true }).click();
      await t.until(() => t.selected(page), id => id === source.id, 'Home to-do text opened the wrong source Page');
    });
  }},
  { id: 'W12', title: 'Page Options copy Markdown, apply template in place and embed six views', async run(t) {
    const source = await t.rpc('pages.create', { title: t.prefix, blocks: [{ type: 'paragraph', text: 'Original page' }] });
    const templateTitle = t.prefix + '-template';
    const templateBody = t.prefix + '-template-body';
    await t.rpc('pages.create', { title: templateTitle, isTemplate: true, blocks: [{ type: 'heading1', text: templateBody }] });
    const page = await t.newPage();
    await t.navigate(page, 'pages', source.id);
    await page.evaluate(() => Object.defineProperty(navigator, 'clipboard', { configurable: true, value: {
      writeText: async content => { window.copiedPageMarkdown = content; },
    } }));
    const chooseOption = async name => {
      await page.locator('.ax-detail').getByRole('button', { name: '页面选项', exact: true }).click();
      await page.getByRole('menuitem', { name, exact: true }).click();
    };
    await t.action('Copy Markdown after an unsaved Page block edit using a page-local clipboard sink', async () => {
      const marker = t.prefix + '-clipboard';
      await page.locator('.ax-block-page [contenteditable="true"]').first().fill(marker);
      await chooseOption('复制 Markdown 到剪贴板');
      await t.until(() => page.evaluate(() => window.copiedPageMarkdown), value => typeof value === 'string' && value.includes(marker), 'Copy omitted the latest Page draft');
    });
    await t.action('Apply a saved template to the same open Page', async () => {
      await chooseOption('从模板库套用…');
      const gallery = page.getByRole('dialog', { name: '页面模板', exact: true });
      await gallery.locator('.ax-page-card').filter({ hasText: templateTitle }).click();
      await gallery.getByRole('button', { name: '套用到当前页', exact: true }).click();
      await gallery.waitFor({ state: 'hidden' });
      await t.until(() => page.getByRole('textbox', { name: '页面标题', exact: true }).inputValue(),
        value => value === templateTitle, 'Applying the template did not refresh the current editor');
      t.assert(await t.selected(page) === source.id, 'Applying the template changed the active Page ID');
      const updated = await t.rpc('pages.get', { id: source.id });
      t.assert(updated.blocks[0].type === 'heading1' && updated.blocks[0].text === templateBody, 'The accepted template did not replace the stored blocks');
    });
    await t.action('Embed a database without leaving the Page and verify its six persisted views', async () => {
      await chooseOption('嵌入新建 6 视图数据库');
      const updated = await t.until(() => t.rpc('pages.get', { id: source.id }), value => value.blocks.some(block => block.type === 'inlineDatabase'), 'Embedded database block never persisted');
      const embedded = updated.blocks.find(block => block.type === 'inlineDatabase');
      const saved = await database(t, embedded.inlineDatabaseId);
      t.assert(saved.parentPageId === source.id && same(saved.advancedConfig.viewTabs.map(view => view.viewType).sort(), ['board', 'calendar', 'gallery', 'list', 'table', 'timeline']), 'The database did not retain its Page parent and all six views');
      await page.locator('.ax-block-row.block-inlineDatabase').waitFor();
      t.assert(await t.selected(page) === source.id, 'Embedding the database switched away from its parent');
    });
  }},
  { id: 'W13', title: 'Folder home lists direct mixed children and opens the right page', async run(t) {
    const folder = await t.rpc('folder.create', { name: t.prefix });
    const note = await t.rpc('note.create', { folderId: folder.id, title: t.prefix + '-note' });
    const root = await t.rpc('pages.create', { folderId: folder.id, title: t.prefix + '-root' });
    const child = await t.rpc('pages.create', { folderId: folder.id, parentPageId: root.id, title: t.prefix + '-child' });
    const page = await t.newPage();
    await t.navigate(page, 'pages', folder.id);
    const rows = page.locator('.ax-pages-overview .ax-pages-recent-row');
    await rows.filter({ hasText: note.title }).waitFor();
    t.assert(await rows.count() === 2 && !await rows.filter({ hasText: child.title }).count(), 'A nested page leaked into its grandparent folder');
    await rows.filter({ hasText: root.title }).click();
    await t.until(() => t.selected(page), value => value === root.id, 'The folder did not open its direct child');
    await page.getByRole('textbox', { name: '页面标题', exact: true }).waitFor();
  }},
  { id: 'W14', title: 'Page typing, rich splits, joins, keyboard history and bottom-edge drops', async run(t) {
    const page = await t.newPage();
    const keys = page.keyboard, editors = page.locator('.ax-block-page [data-block-input]');
    const text = () => editors.allTextContents();
    await t.action('Create a blank page in the sidebar and type directly into its focused title', async () => {
      await page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }).click();
      await page.locator('.ax-page-title:focus').waitFor();
      await keys.insertText(t.prefix); await keys.press('Enter');
      await editors.first().waitFor();
      await keys.insertText('第一章'); await keys.press('ControlOrMeta+b'); await keys.insertText('重点');
    });
    const id = await t.selected(page);
    await t.action('Split a formatted paragraph at the caret, navigate between blocks and join at the boundary', async () => {
      await keys.press('ArrowLeft'); await keys.press('ArrowLeft');
      await page.waitForFunction(() => getSelection()?.anchorOffset === 3 || getSelection()?.anchorOffset === 0);
      await keys.press('Enter');
      await t.until(text, rows => same(rows, ['第一章','重点']), 'Enter did not split the paragraph');
      await editors.last().locator('strong').filter({ hasText: '重点' }).waitFor();
      await keys.press('ArrowUp');
      t.assert(await editors.first().evaluate(el => el === document.activeElement), 'Up did not focus the first block');
      await keys.press('ArrowDown');
      t.assert(await editors.last().evaluate(el => el === document.activeElement), 'Down did not focus the second block');
      await keys.press('ArrowLeft'); await keys.press('ArrowRight');
      await keys.press('Backspace');
      await t.until(text, rows => same(rows, ['第一章重点']), 'Backspace did not join paragraphs');
      await keys.press('ControlOrMeta+z');
      await t.until(text, rows => rows.length === 2, 'Undo did not restore the second block');
      await keys.press('ControlOrMeta+Shift+z');
      await t.until(text, rows => rows.length === 1, 'Redo did not merge the two blocks');
      await keys.insertText('★');
      await t.until(text, rows => same(rows, ['第一章★重点']), 'Redo lost the caret at the join');
      await keys.press('Enter');
    });
    await t.action('Drag the first block to the lower half of the last block', async () => {
      await dragBlock(page, page.locator('.ax-block-row').first(), page.locator('.ax-text-block').last(), true);
      await t.until(text, rows => same(rows, ['重点','第一章★']), 'The last block could not receive a drop below it');
    });
    const persisted = await t.until(() => t.rpc('pages.get', { id }), value => value.title === t.prefix &&
      same(value.blocks.map(block => block.text), ['重点','第一章★']), 'Saved block order differs from the editor');
    t.assert(persisted.blocks[0].richRuns.some(run => run.text === '重点' && run.isBold), 'Split dropped bold formatting');
    const fresh = await t.newPage(); await t.navigate(fresh, 'pages', id);
    await fresh.locator('.ax-block-page [data-block-input] strong').filter({ hasText: '重点' }).waitFor();
    t.evidence('split_join_reorder', persisted.blocks);
  }},
  { id: 'W15', title: 'Rapid row entry, Board and List downward drops preserve the correct stage', async run(t) {
    const { page, id } = await newDatabase(t);
    const creator = page.locator('.ax-table-creator input');
    await t.action('Submit two consecutive titles without waiting for the first save', async () => {
      await creator.fill('Alpha'); await page.keyboard.press('Enter');
      await page.keyboard.insertText('Bravo'); await page.keyboard.press('Enter');
      await t.until(() => items(t, id), rows => rows.length === 2 && rows.some(row => row.title === 'Bravo'), 'Fast input retained the previous title');
    });
    const charlie = await newTableItem(t, page, id, 'Charlie');
    await selectView(t, page, id, 'board');
    const card = title => page.locator('.ax-item-card').filter({ hasText: title });
    await t.action('Drag down within the same Board column, then move a different card across columns', async () => {
      const box = await card('Bravo').boundingBox();
      await card('Alpha').dragTo(card('Bravo'), { targetPosition: { x: 40, y: box.height - 5 } });
      await t.until(() => page.locator('.ax-card-title strong').allTextContents(), rows => same(rows, ['Bravo','Alpha','Charlie']), 'Downward board reorder missed the target');
      await card('Charlie').dragTo(page.locator('.ax-board-column').nth(1).locator('.ax-board-cards'));
      await t.until(() => item(t, charlie.id), row => row.columnId !== charlie.columnId, 'Stage drop did not switch columns');
    });
    await selectView(t, page, id, 'list');
    const before = await items(t, id);
    const order = () => page.locator('.ax-list-title').allTextContents();
    const row = title => page.locator('.ax-list-item').filter({ hasText: title });
    const original = await order(), expected = original.filter(title => title !== 'Bravo');
    expected.splice(original.indexOf('Charlie'), 0, 'Bravo');
    await t.action('Reorder across two status labels in a flat list', () => row('Bravo').dragTo(row('Charlie')));
    await t.until(order, values => same(values, expected), 'List reorder did not move the title next to the target');
    const saved = await items(t, id);
    t.assert(saved.every(value => before.find(row => row.id === value.id)?.columnId === value.columnId), 'List reorder changed a stage');
    const fresh = await reloadDatabase(t, id, 'list');
    t.assert(same(await fresh.locator('.ax-list-title').allTextContents(), expected), 'List order changed after reload');
    t.evidence('flat_list_order', { original, expected });
  }},
  { id: 'W16', title: 'Move a scheduled task in Calendar and clear the same Timeline date', async run(t) {
    const { page, id } = await newDatabase(t);
    const record = await newTableItem(t, page, id, 'Team meeting');
    const epoch = await page.evaluate(() => {
      const date = new Date(); date.setDate(8); date.setHours(0, 0, 0, 0); return date.getTime() / 1000;
    });
    const time = (15 * 60 + 45) * 60;
    await t.rpc('workspace.item.update', { id: record.id, dueDate: epoch + time, hasTime: true }, 'seed_timed_deadline');
    const scheduled = await t.rpc('workspace.timeline.update', { itemId: record.id, startDate: epoch, endDate: epoch }, 'seed_scheduled_row');
    t.assert(scheduled.hasTime && scheduled.dueDate === epoch + time, 'Timeline scheduling erased the time of day');
    const calendar = await reloadDatabase(t, id);
    await selectView(t, calendar, id, 'calendar');
    const target = calendar.locator('.ax-calendar-day:not(.is-adjacent)').nth(9);
    const task = calendar.locator('.ax-calendar-task').filter({ hasText: record.title });
    await t.action('Drag the scheduled task from the eighth to the tenth', () => task.dragTo(target));
    await target.locator('.ax-calendar-task-title').filter({ hasText: record.title }).waitFor();
    const day = epoch + 2 * 86400;
    const moved = await t.until(() => database(t, id), value => value.advancedConfig.timelineSpansByKey[record.id]?.startDate === day &&
      value.advancedConfig.timelineSpansByKey[record.id].endDate === day, 'Calendar drag left the old explicit Timeline date');
    const movedItem = await item(t, record.id);
    t.assert(movedItem.hasTime && movedItem.dueDate === day + time, 'Calendar drag lost the deadline date or time');
    await t.action('Remove the due date from the Calendar context menu', async () => {
      await task.click({ button: 'right' });
      await calendar.getByRole('menuitem', { name: '移除截止日期', exact: true }).click();
    });
    await t.until(() => database(t, id), value => !value.advancedConfig.timelineSpansByKey[record.id], 'Removing the due date left an explicit Timeline span');
    await selectView(t, calendar, id, 'timeline');
    await calendar.locator('.ax-timeline-name-row').filter({ hasText: record.title }).getByText('排期').waitFor();
    await t.action('Scroll a narrow Timeline away from today, then navigate back using Today', async () => {
      const original = calendar.viewportSize();
      await calendar.setViewportSize({ width: 740, height: 568 });
      const grid = calendar.locator('.ax-timeline-horizontal');
      await grid.hover(); await calendar.mouse.wheel(540, 0);
      await t.until(() => grid.evaluate(el => el.scrollLeft), left => left > 300, 'Timeline did not scroll horizontally');
      await calendar.locator('.ax-timeline-toolbar .ax-date-today-button').click();
      await t.until(() => grid.evaluate(el => {
        const bounds = el.getBoundingClientRect(), line = el.querySelector('.ax-timeline-today-line').getBoundingClientRect();
        return line.left >= bounds.left && line.right <= bounds.right;
      }), Boolean, 'Today did not bring the current date into the visible Timeline');
      await calendar.setViewportSize(original);
    });
    t.evidence('moved_day', moved.advancedConfig.timelineSpansByKey[record.id]);
  }},
  { id: 'W17', title: 'Long page autosave and immediate navigation retain the latest text', async run(t) {
    const content = Array.from({ length: 160 }, (_, index) => ({ type: 'paragraph', text: '第' + index + '段 ' + '逐字核对内容。'.repeat(18) }));
    const source = await t.rpc('pages.create', { title: t.prefix, blocks: content }, 'long_page_fixture');
    const page = await t.newPage(); await t.navigate(page, 'pages', source.id);
    const last = page.locator('.ax-block-page [data-block-input]').nth(content.length - 1);
    const text = '末段：' + '保存长文😀'.repeat(350);
    await t.action('Replace the last paragraph and wait for an actual background save', async () => {
      await last.fill(text);
      await t.until(() => t.rpc('pages.get', { id: source.id }), page => page.blocks.at(-1).text === text, 'Autosave lost the long last paragraph');
    });
    await t.action('Type a final character and immediately navigate to a new Page from the sidebar', async () => {
      await last.press('ControlOrMeta+ArrowRight'); await page.keyboard.insertText('终');
      await t.clickVisibleCenter(page, page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }));
      await t.until(() => t.selected(page), id => !!id && id !== source.id, 'Sidebar did not switch pages');
    });
    const saved = await t.rpc('pages.get', { id: source.id });
    t.assert(saved.blocks.length === content.length && saved.blocks.every((block, i) =>
      block.text === (i === content.length - 1 ? text + '终' : content[i].text)), 'Navigation lost the final edit or changed an unrelated paragraph');
    t.evidence('long_page_saved', { blocks: saved.blocks.length, length: saved.blocks.map(b => b.text).join('').length });
  }},
  { id: 'W18', title: 'Independent Page undo for replacements, rich paste, formatting and code edits', async run(t) {
    const page = await t.newPage(), key = shortcut => page.keyboard.press(shortcut);
    await t.clickVisibleCenter(page, page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }));
    await page.locator('.ax-page-title:focus').waitFor();
    const id = await t.selected(page);
    await page.keyboard.insertText(t.prefix); await key('Enter');
    const body = page.locator('.ax-block-page [data-block-input]').first();
    const assertBody = async (expected, bold = '') => {
      const actual = await body.evaluate(el => [el.textContent, el.querySelector('strong')?.textContent ?? '']);
      t.assert(same(actual, [expected, bold]), 'Unexpected undo state ' + JSON.stringify({ actual, expected, bold }));
    };
    await t.action('Replace all and undo/redo without crossing the preceding typing', async () => {
      await page.keyboard.type('Alpha'); await key('ControlOrMeta+a'); await page.keyboard.type('Beta');
      await key('ControlOrMeta+z'); await assertBody('Alpha');
      t.assert(await page.evaluate(() => getSelection()?.toString()) === 'Alpha', 'Undo did not restore the replaced selection');
      await key('ControlOrMeta+Shift+z'); await assertBody('Beta');
      await key('Control+z'); await assertBody('Alpha');
      await key('Control+y'); await assertBody('Beta');
    });
    await t.action('Paste formatted HTML through a page-local clipboard event and type a suffix', async () => {
      await body.evaluate(el => {
        const data = new DataTransfer();
        data.setData('text/plain', 'X'); data.setData('text/html', '<p><b>X</b></p>');
        el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
      });
      await page.keyboard.type('cd');
      await key('ControlOrMeta+z'); await assertBody('BetaX', 'X');
      await key('ControlOrMeta+z'); await assertBody('Beta');
      await key('ControlOrMeta+Shift+z'); await assertBody('BetaX', 'X');
      await key('ControlOrMeta+z');
    });
    await t.action('Toggle bold on a fresh selection, move the caret and undo a deletion group', async () => {
      await page.keyboard.type('12'); await key('ControlOrMeta+a'); await key('ControlOrMeta+b');
      await assertBody('Beta12', 'Beta12');
      await key('ControlOrMeta+z'); await assertBody('Beta12');
      await key('ControlOrMeta+Shift+z'); await assertBody('Beta12', 'Beta12');
      await key('ControlOrMeta+z'); await key('ArrowRight'); await key('ArrowLeft');
      await page.keyboard.type('cd'); await assertBody('Beta1cd2');
      await key('Backspace'); await key('Backspace'); await assertBody('Beta12');
      await key('ControlOrMeta+z'); await assertBody('Beta1cd2');
      await key('ControlOrMeta+z'); await assertBody('Beta12');
      await key('ArrowRight'); await key('Enter');
    });
    await t.action('Select and replace code in one gesture, then restore it with undo', async () => {
      await page.keyboard.type('```ts '); const code = page.locator('.ax-code-block textarea:focus'); await code.waitFor();
      await page.keyboard.type('Alpha'); await key('ControlOrMeta+a'); await page.keyboard.type('Beta');
      await key('ControlOrMeta+z'); t.assert(await code.inputValue() === 'Alpha', 'Code undo lost previous typing');
      await key('ControlOrMeta+Shift+z'); t.assert(await code.inputValue() === 'Beta', 'Code redo lost its replacement');
    });
    await t.flush(page);
    const saved = await t.rpc('pages.get', { id });
    t.assert(same(saved.blocks.map(block => block.text), ['Beta12', 'Beta']), 'Page history was lost on save');
    t.evidence('saved_blocks_after_redo', saved.blocks);
  }},
  { id: 'W19', title: 'Local and linked block history stay separate across reload, undo and redo', async run(t) {
    const target = await t.rpc('pages.create', { title: t.prefix + '-mirror', blocks: [{ type: 'paragraph', text: 'Destination' }] });
    let page = await t.newPage();
    const key = shortcut => page.keyboard.press(shortcut);
    const inner = () => page.locator('.ax-synced-block [data-block-input]').first();
    const outer = () => page.locator('.ax-block-page [data-block-input]').first();
    const read = id => t.rpc('pages.get', { id });
    const replace = async text => { await key('ControlOrMeta+a'); await page.keyboard.type(text); };
    const expectEditor = async text => {
      await t.until(() => inner().evaluate(el => [el.textContent, document.activeElement === el]),
        value => same(value, [text, true]), 'Wrong synchronized editor contents or focus, expected ' + text);
    };
    await t.action('Create a local sync block and undo a selection replacement before linking', async () => {
      await t.clickVisibleCenter(page, page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }));
      await page.locator('.ax-page-title:focus').waitFor();
      await page.keyboard.insertText(t.prefix); await key('Enter'); await page.keyboard.type('Outer');
      await key('Enter'); await page.keyboard.type('/sync'); await key('Enter');
      await page.locator('.ax-synced-block .ax-empty-block').click(); await page.keyboard.type('Apricot');
      await replace('Pear'); await key('ControlOrMeta+z'); await expectEditor('Apricot');
    });
    const id = await t.selected(page);
    await t.action('Enable synchronization, edit the source and undo while keeping the wrapper', async () => {
      await page.getByRole('button', { name: '启用跨页面同步', exact: true }).click();
      await page.getByRole('button', { name: '同步选项', exact: true }).waitFor();
      await inner().click(); await replace('Melon'); await t.flush(page);
      await key('ControlOrMeta+z'); await expectEditor('Apricot'); await t.flush(page);
    });
    const sourceId = (await read(id)).blocks[1].syncedSourceId;
    t.assert(sourceId && (await read(sourceId)).blocks[0].text === 'Apricot', 'Undo detached the sync block or missed the source');
    await t.action('Redo and add a mirror via Sync Options', async () => {
      await key('ControlOrMeta+Shift+z'); await expectEditor('Melon'); await t.flush(page);
      await page.getByRole('button', { name: '同步选项', exact: true }).click();
      await page.getByRole('menuitem', { name: target.title, exact: true }).click();
      await t.until(() => read(target.id), value => value.blocks.at(-1).syncedSourceId === sourceId, 'Mirror was not linked');
    });
    const check = async text => {
      await expectEditor(text); await t.flush(page);
      const [host, mirror, source] = await Promise.all([read(id), read(target.id), read(sourceId)]);
      t.assert(host.blocks[0].text === 'OuterZZ' && mirror.blocks[0].text === 'Destination' && source.blocks[0].text === text &&
        [host, mirror].every(value => value.blocks[1].syncedSourceId === sourceId && value.blocks[1].children[0].text === text),
        'Undo changed an unrelated block, detached the source or lost a mirror update');
    };
    page = await t.newPage(); await t.navigate(page, 'pages', id);
    await t.action('After reopening, undo and redo only the linked edit with host edits pending', async () => {
      await page.getByRole('button', { name: '同步选项', exact: true }).waitFor();
      await outer().click(); await replace('OuterZZ');
      await inner().click(); await replace('Peach'); await check('Peach');
      await key('ControlOrMeta+z'); await check('Melon');
      await key('ControlOrMeta+z'); await check('Melon');
      await key('ControlOrMeta+Shift+z'); await check('Peach');
      await outer().click(); await key('ControlOrMeta+z'); await t.flush(page);
      t.assert((await read(id)).blocks[0].text === 'Outer' && (await read(sourceId)).blocks[0].text === 'Peach', 'Host history lost its own undo');
      await key('ControlOrMeta+Shift+z'); await t.flush(page);
      const title = page.locator('.ax-page-title');
      await title.click(); await page.keyboard.type('!'); await key('ControlOrMeta+z'); await t.flush(page);
      t.assert((await read(id)).blocks[0].text === 'OuterZZ' && (await read(sourceId)).blocks[0].text === 'Peach', 'Title undo leaked into body history');
    });
    page = await t.newPage(); await t.navigate(page, 'pages', target.id);
    await inner().click(); await replace('Mango'); await check('Mango');
    await key('ControlOrMeta+z'); await check('Peach');
    t.evidence('synced_history_persisted', { id, sourceId, mirrorId: target.id });
  }},
  { id: 'W20', title: 'Undo of a stale sync source preserves a competing edit and its mirror', async run(t) {
    const source = await t.rpc('pages.create', { title: t.prefix, properties: { _syncedSource: 'true' },
      blocks: [{ type: 'paragraph', text: 'Alpha' }] });
    const host = await t.rpc('pages.create', { title: t.prefix + '-host', blocks: [
      { type: 'paragraph', text: 'Outer' }, { type: 'syncedBlock', syncedSourceId: source.id, children: source.blocks },
    ] });
    const page = await t.newPage(); await t.navigate(page, 'pages', host.id);
    const editor = page.locator('.ax-synced-block [data-block-input]').first();
    await t.action('Edit the loaded mirror and commit through the real source writer', async () => {
      await editor.click(); await page.keyboard.press('ControlOrMeta+a'); await page.keyboard.type('Local'); await t.flush(page);
    });
    const latest = await t.rpc('pages.get', { id: source.id });
    t.assert(latest.blocks[0].text === 'Local', 'Mirror failed to edit its source');
    const external = await t.rpc('pages.update', { id: source.id, expectedUpdatedAt: latest.updatedAt,
      blocks: [{ ...latest.blocks[0], text: 'External', richRuns: [] }] }, 'competing_source_write');
    t.expectError({ operation: 'pages.update', id: source.id, code: 'conflict' });
    await t.action('Undo the local change against a newer stored source', () => page.keyboard.press('ControlOrMeta+z'));
    await page.locator('.ax-error-banner').filter({ hasText: 'conflict:' }).waitFor();
    const saved = await t.rpc('pages.get', { id: source.id }), mirror = await t.rpc('pages.get', { id: host.id });
    t.assert(saved.updatedAt === external.updatedAt && saved.blocks[0].text === 'External' && mirror.blocks[0].text === 'Outer' &&
      mirror.blocks[1].syncedSourceId === source.id && mirror.blocks[1].children[0].text === 'External', 'Stale undo overwrote a competing edit');
    t.assert(await editor.textContent() === 'Alpha', 'The unsaved local undo was discarded');
  }},
  { id: 'W21', title: 'Synced block drops respect the owner and preserve both sides', async run(t) {
    const host = await t.rpc('pages.create', { title: t.prefix, blocks: [
      { type: 'paragraph', text: 'ImportantText' },
      { type: 'syncedBlock', children: [{ type: 'paragraph', text: 'Apricot' }, { type: 'paragraph', text: 'Pear' }] },
    ] });
    const page = await t.newPage(); await t.navigate(page, 'pages', host.id);
    const rows = page.locator('.ax-synced-block .block-paragraph');
    const outside = page.locator('.ax-page-document > .ax-block-stack > .block-paragraph').first();
    const read = id => t.rpc('pages.get', { id });
    const drag = async (from, to, after) => {
      await dragBlock(page, from, to, after);
      await t.flush(page);
    };
    const undo = async () => {
      await rows.first().locator('[data-block-input]').click();
      await page.keyboard.press('ControlOrMeta+z'); await t.flush(page);
    };
    await t.action('Move a local paragraph into the unlinked block and undo it', async () => {
      await drag(outside, rows.first());
      const local = await read(host.id);
      t.assert(same(local.blocks[0].children.map(block => block.text), ['ImportantText','Apricot','Pear']), 'Local drop failed');
      await undo();
      t.assert((await read(host.id)).blocks[0].text === 'ImportantText', 'Undo lost the local paragraph');
    });
    await page.getByRole('button', { name: '启用跨页面同步', exact: true }).click();
    await page.getByRole('button', { name: '同步选项', exact: true }).waitFor();
    await t.flush(page);
    const linked = await read(host.id), sourceId = linked.blocks[1].syncedSourceId, source = await read(sourceId);
    const check = async expected => {
      const [saved, canonical] = await Promise.all([read(host.id), read(sourceId)]);
      t.assert(saved.blocks.length === 2 && saved.blocks[0].text === 'ImportantText' && saved.blocks[1].syncedSourceId === sourceId &&
        same(saved.blocks[1].children.map(block => block.text), expected) && same(canonical.blocks.map(block => block.text), expected),
        'A drag lost, duplicated or detached content');
    };
    await t.action('Try both directions across the linked-source boundary, retaining exact data', async () => {
      await drag(outside, rows.first()); await check(['Apricot','Pear']);
      await drag(rows.first(), outside); await check(['Apricot','Pear']);
      t.assert(same((await read(host.id)).blocks, linked.blocks) && same((await read(sourceId)).blocks, source.blocks),
        'A blocked cross-source drag modified a stored block');
    });
    await t.action('Move within one source, then undo without changing the outer page', async () => {
      await drag(rows.first(), rows.last(), true); await check(['Pear','Apricot']);
      await undo(); await check(['Apricot','Pear']);
    });
    const fresh = await t.newPage(); await t.navigate(fresh, 'pages', host.id);
    await fresh.getByRole('button', { name: '同步选项', exact: true }).waitFor();
    t.assert(same(await fresh.locator('.ax-block-page [data-block-input]').allTextContents(), ['ImportantText','Apricot','Pear']),
      'A fresh context lost the outer paragraph or synced children');
  }},
  { id: 'W22', title: 'Wrap formatted text in columns, flatten without loss and continue after a slash command', async run(t) {
    const page = await t.newPage(), keys = page.keyboard;
    await t.clickVisibleCenter(page, page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }));
    await page.locator('.ax-page-title:focus').waitFor();
    await keys.insertText(t.prefix); await keys.press('Enter'); await keys.press('ControlOrMeta+b');
    await keys.type('Important');
    const id = await t.selected(page);
    const convert = async name => {
      const first = page.locator('.ax-block-row').first();
      await first.hover();
      await t.clickVisibleCenter(page, first.getByRole('button', { name: '块选项', exact: true }).first());
      await t.clickVisibleCenter(page, page.getByRole('menuitem', { name, exact: true }).first());
    };
    await convert('多栏布局');
    const columns = page.locator('.ax-block-column [data-block-input]');
    await columns.first().locator('strong').filter({ hasText: 'Important' }).waitFor();
    await columns.nth(1).click(); await keys.type('Other');
    await convert('正文');
    const editors = page.locator('.ax-block-page [data-block-input]');
    await t.until(() => editors.allTextContents(), rows => same(rows, ['Important', 'Other']), 'Flattening columns hid content');
    await editors.last().click(); await keys.press('ControlOrMeta+z');
    await t.until(() => columns.allTextContents(), rows => same(rows, ['Important', 'Other']), 'Undo did not restore both columns');
    await columns.last().click(); await keys.press('ControlOrMeta+Shift+z');
    await t.until(() => columns.count(), n => !n, 'Redo did not flatten the columns');
    await editors.last().press('ControlOrMeta+ArrowRight'); await keys.press('Enter');
    await keys.type('/columns'); await keys.press('Enter');
    await t.until(() => columns.count(), n => n === 2, '/columns chose a table instead of a column layout');
    await keys.type('Next');
    await t.flush(page);
    const saved = await t.rpc('pages.get', { id });
    t.assert(saved.blocks[0].richRuns.some(run => run.text === 'Important' && run.isBold) && saved.blocks[1].text === 'Other' &&
      saved.blocks[2].columns[0].blocks[0].text === 'Next', 'The saved text, formatting or insertion point changed');
    // Converting a populated toggle via /columns must preserve its nested children across reload.
    const toggled = await t.rpc('pages.create', {
      title: t.prefix + '-toggle-columns',
      blocks: [{ type: 'toggle', text: 'Group', isExpanded: true, children: [{ type: 'paragraph', text: 'NestedChild' }] }],
    });
    const togglePage = await t.newPage(); await t.navigate(togglePage, 'pages', toggled.id);
    const toggleHeading = togglePage.locator('.ax-block-page [data-block-input]').first();
    await toggleHeading.click();
    await togglePage.keyboard.press('ControlOrMeta+a');
    await togglePage.keyboard.type('/columns');
    await togglePage.keyboard.press('Enter');
    await t.until(() => togglePage.locator('.ax-block-column [data-block-input]').allTextContents(),
      rows => rows.some(text => text.includes('NestedChild')),
      'Converting a populated toggle via /columns dropped nested children');
    await t.flush(togglePage);
    const reloadedToggle = await t.rpc('pages.get', { id: toggled.id });
    t.assert(reloadedToggle.blocks[0].type === 'columnList' &&
      reloadedToggle.blocks[0].columns[0].blocks.some(child => child.text === 'NestedChild'),
      'Reloaded column layout did not persist the preserved toggle children');
  }},
  { id: 'W23', title: 'Duplicate and existing mirrors share unsaved text, undo history and one durable source', async run(t) {
    const target = await t.rpc('pages.create', { title: t.prefix + '-target', blocks: [{ type: 'paragraph', text: 'Destination' }] });
    let page = await t.newPage();
    const key = command => page.keyboard.press(command);
    const mirrors = () => page.locator('.ax-synced-block [data-block-input]');
    const menu = () => page.getByRole('button', { name: '同步选项', exact: true }).first();
    const read = id => t.rpc('pages.get', { id });
    const expectBoth = async text => {
      const visible = await mirrors().allTextContents();
      t.assert(same(visible, [text, text]), 'The two visible mirrors diverged: ' + JSON.stringify(visible));
    };
    const append = async (index, text) => {
      await t.clickVisibleCenter(page, mirrors().nth(index));
      await key('ControlOrMeta+a'); await key('ArrowRight'); await page.keyboard.type(text);
      t.assert(await mirrors().nth(index).evaluate(el => el === document.activeElement), 'A sibling mirror stole keyboard focus');
    };
    await t.action('Activate one synced block and duplicate the wrapper through Block Options', async () => {
      await t.clickVisibleCenter(page, page.getByRole('region', { name: '笔记与页面' }).getByRole('button', { name: '新建页面', exact: true }));
      await page.locator('.ax-page-title:focus').waitFor();
      await page.keyboard.insertText(t.prefix); await key('Enter'); await page.keyboard.type('Host');
      await key('Enter'); await page.keyboard.type('/sync'); await key('Enter');
      await page.locator('.ax-synced-block .ax-empty-block').click(); await page.keyboard.type('Original');
      await page.getByRole('button', { name: '启用跨页面同步', exact: true }).click();
      await menu().waitFor(); await t.flush(page);
      const wrapper = page.locator('.block-syncedBlock').first();
      await wrapper.hover(); await wrapper.getByRole('button', { name: '块选项', exact: true }).first().click();
      await page.getByRole('menuitem', { name: '复制块', exact: true }).click();
      await mirrors().nth(1).waitFor(); await expectBoth('Original');
    });
    const id = await t.selected(page), sourceId = (await read(id)).blocks[1].syncedSourceId;
    const checkSaved = async (pageId, text) => {
      const [host, source] = await Promise.all([read(pageId), read(sourceId)]);
      const linked = host.blocks.filter(block => block.syncedSourceId === sourceId);
      t.assert(linked.length === 2 && source.blocks[0].text === text && linked.every(block => block.children[0].text === text),
        'Source or stored mirror lost a sibling edit');
    };
    await t.action('Alternate edits before debounce and use the other mirror to undo and redo', async () => {
      await append(0, 'FIRST'); await expectBoth('OriginalFIRST');
      await append(1, 'SECOND'); await expectBoth('OriginalFIRSTSECOND');
      await t.clickVisibleCenter(page, mirrors().first());
      await key('ControlOrMeta+z'); await expectBoth('OriginalFIRST');
      await t.clickVisibleCenter(page, mirrors().nth(1));
      await key('ControlOrMeta+Shift+z'); await expectBoth('OriginalFIRSTSECOND');
      await t.flush(page); await checkSaved(id, 'OriginalFIRSTSECOND');
    });
    await t.action('Link twice to another page, open it, edit both and immediately navigate back', async () => {
      for (const count of [1, 2]) {
        await menu().click(); await page.getByRole('menuitem', { name: target.title, exact: true }).click();
        await t.until(() => read(target.id), value => value.blocks.length === count + 1, 'Target mirror was not added');
      }
      await page.locator('.ax-sidebar-tree .ax-tree-label').getByText(target.title, { exact: true }).click();
      await t.until(() => t.selected(page), value => value === target.id, 'Target page not selected');
      await mirrors().nth(1).waitFor(); await expectBoth('OriginalFIRSTSECOND');
      await append(0, 'A'); await expectBoth('OriginalFIRSTSECONDA');
      await append(1, 'B');
      // The original page may be inside a collapsed folder after navigation.
      await t.clickVisibleCenter(page, page.getByRole('button', { name: /^返回上一篇/ }));
      await t.until(() => t.selected(page), value => value === id, 'Host page not selected');
      await mirrors().nth(1).waitFor(); await expectBoth('OriginalFIRSTSECONDAB');
      await checkSaved(id, 'OriginalFIRSTSECONDAB'); await checkSaved(target.id, 'OriginalFIRSTSECONDAB');
    });
    page = await t.newPage(); await t.navigate(page, 'pages', target.id);
    await mirrors().nth(1).waitFor(); await expectBoth('OriginalFIRSTSECONDAB');
    t.evidence('duplicate_mirrors_after_reload', { id, target: target.id, sourceId });
  }},
];
