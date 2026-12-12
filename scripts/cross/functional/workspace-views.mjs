import { array, noteText, same } from './runtime.mjs';
import { newDatabase, newTableItem, database, item, items, tableRow, addView, selectView, ensureSixViews,
  reloadDatabase, dragPointer } from './workspace-helpers.mjs';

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
];
