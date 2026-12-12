import { same } from './runtime.mjs';
import { newDatabase, newTableItem, database, item, items, tableRow, addNumberProperty, openSchema, choose,
  addView, selectView, ensureSixViews, configTab, rename, reloadDatabase, rowsMatch, query } from './workspace-helpers.mjs';

export const workspaceDataCases = [
  { id: 'W01', title: 'Table typed property and record detail persistence', async run(t) {
    const { page, id } = await newDatabase(t);
    const schema = await addNumberProperty(t, page, id);
    const record = await newTableItem(t, page, id, t.prefix + '-record');
    await t.action('Edit actual typed Table number cell', () => tableRow(page, record.title).getByRole('textbox', { name: 'Points', exact: true }).fill('37.5'));
    await t.clickVisibleCenter(page, page.locator('.ax-database-title')); await t.flush(page);
    let saved = await t.until(() => item(t, record.id), value => value.propertyValues?.[schema.property.id]?.number?._0 === 37.5, 'Number cell did not save the typed number variant');
    const notes = [];
    for (let i = 0; i < 7; i++) notes.push(await t.rpc('note.create', { text: t.prefix + '-link-' + i }));
    await t.action('Edit actual record detail title and notes', async () => {
      await tableRow(page, record.title).locator('.ax-table-title').click();
      const detail = page.locator('.ax-item-detail');
      await detail.getByRole('textbox', { name: '记录标题', exact: true }).fill(record.title + '-renamed');
      await detail.locator('textarea.ax-item-notes').fill('真实详情备注 中文 😀');
      await detail.getByRole('button', { name: '关联笔记', exact: true }).click();
      const filter = page.getByPlaceholder('搜索笔记…', { exact: true });
      await filter.fill(notes[2].title.toUpperCase());
      await filter.press('ArrowDown'); await page.keyboard.press('Enter');
      await detail.getByRole('button', { name: '打开笔记', exact: true }).waitFor();
      await detail.locator('footer').getByRole('button', { name: '完成', exact: true }).click();
    });
    saved = await t.until(() => item(t, record.id), value => value.title === record.title + '-renamed' && value.notes === '真实详情备注 中文 😀', 'Record detail changes did not persist');
    t.assert(saved.linkedNoteId === notes[2].id, 'Linked Note search picked the wrong note');
    t.assert(saved.propertyValues[schema.property.id].number._0 === 37.5, 'Unrelated detail save lost typed Table property');
    const fresh = await reloadDatabase(t, id, 'table');
    const row = tableRow(fresh, saved.title); await row.waitFor();
    t.assert(await row.getByRole('textbox', { name: 'Points', exact: true }).inputValue() === '37.5', 'Fresh table lost number property');
    await row.locator('.ax-table-title').click();
    t.assert(await fresh.locator('.ax-item-notes').inputValue() === saved.notes, 'Fresh detail lost saved notes');
    await fresh.locator('.ax-item-detail').getByText(notes[2].title, { exact: true }).waitFor();
    await fresh.getByRole('button', { name: '打开笔记', exact: true }).click();
    await t.until(() => t.selected(fresh), value => value === notes[2].id, 'Linked note did not open');
    await fresh.locator('.ax-item-detail').waitFor({ state: 'hidden' });
    t.evidence('persisted_record', saved);
  }},
  { id: 'W02', title: 'Six independent saved views and unrelated title save', async run(t) {
    const { page, id } = await newDatabase(t);
    await ensureSixViews(t, page, id);
    await selectView(t, page, id, 'table');
    await t.action('Configure the Table saved view through actual filter and summary menus', async () => {
      await page.getByRole('button', { name: '复合筛选', exact: true }).click();
      await page.getByRole('checkbox', { name: '包含已完成项目', exact: true }).uncheck();
      await page.keyboard.press('Escape');
      // Both Table renderers put the title summary immediately after the completion summary.
      await page.locator('.ax-table-footer .ax-summary-cell').nth(1).click();
      const menu = page.locator('.ax-floating-menu:visible');
      const unique = { name: '计数唯一值', exact: true };
      await menu.getByRole('menuitem', unique).or(menu.getByRole('button', unique)).click();
    });
    await t.flush(page);
    let saved = await database(t, id), table = configTab(saved, 'table');
    t.assert(table.showCompleted === false, 'Table visibility setting did not persist in its own tab');
    t.assert(['count_unique', 'countUnique'].includes(table.columnSummaries?.['builtin:title']), 'Table title summary did not persist in its own tab');
    await selectView(t, page, id, 'timeline');
    await t.action('Set actual independent Timeline scale to week', () =>
      page.locator('.ax-timeline-scale-tabs').getByRole('button', { name: '周', exact: true }).click());
    saved = await t.until(() => database(t, id), value => configTab(value, 'timeline').timelineScale === 'week', 'Timeline scale did not persist');
    t.assert(configTab(saved, 'timeline').showCompleted !== false, 'Table completed-row filter leaked into new Timeline view');
    const before = structuredClone(saved.advancedConfig.viewTabs);
    saved = await rename(t, page, id, t.prefix + '-renamed');
    t.assert(same(saved.advancedConfig.viewTabs, before), 'Unrelated database title save overwrote saved view configuration');
    const fresh = await reloadDatabase(t, id, 'timeline');
    for (const type of ['table', 'board', 'timeline', 'list', 'calendar', 'gallery']) {
      await selectView(t, fresh, id, type); await t.capture(fresh, type);
    }
    const final = await database(t, id);
    t.assert(final.advancedConfig.viewTabs.length === 6, 'View navigation changed independent view count');
    t.assert(configTab(final, 'table').showCompleted === false && configTab(final, 'timeline').timelineScale === 'week',
      'Fresh context navigation lost independent saved view settings');
    t.evidence('saved_views', final.advancedConfig.viewTabs);
  }},
  { id: 'W03', title: 'Compound filters and three-state real row sorting', async run(t) {
    const created = await newDatabase(t), id = created.id;
    const fixture = [
      { title: t.prefix + '-keep-B', priority: 3, isCompleted: false },
      { title: t.prefix + '-keep-A', priority: 1, isCompleted: true },
      { title: t.prefix + '-skip-C', priority: 3, isCompleted: false },
      { title: t.prefix + '-keep-D', priority: 1, isCompleted: false },
    ];
    for (const value of fixture) await t.rpc('workspace.item.create', { databaseId: id, ...value }, 'prerequisite_fixture_for_filter_UI');
    const page = await reloadDatabase(t, id, 'table');
    await t.action('Construct actual title AND (priority OR completed) compound filter', async () => {
      await page.getByRole('button', { name: '复合筛选', exact: true }).click();
      const root = page.locator('.ax-filter-group').first();
      await root.getByRole('button', { name: '添加条件', exact: true }).click();
      await root.locator('.ax-filter-rule').first().locator('input').fill('-keep-');
      await root.getByRole('button', { name: '添加规则组', exact: true }).click();
      const nested = page.locator('.ax-filter-group.is-nested');
      await choose(page, nested.locator(':scope > .ax-control-line button.ax-select').first(), '任一匹配');
      await nested.getByRole('button', { name: '添加条件', exact: true }).click();
      const first = nested.locator('.ax-filter-rule').first();
      await choose(page, first.getByRole('button', { name: '字段', exact: true }), '优先级');
      await choose(page, first.getByRole('button', { name: '比较方式', exact: true }), '等于');
      await choose(page, first.getByRole('button', { name: '比较值', exact: true }), '高');
      await nested.getByRole('button', { name: '添加条件', exact: true }).click();
      const second = nested.locator('.ax-filter-rule').nth(1);
      await choose(page, second.getByRole('button', { name: '字段', exact: true }), '已完成');
      await choose(page, second.getByRole('button', { name: '比较方式', exact: true }), '等于');
      await choose(page, second.getByRole('button', { name: '比较值', exact: true }), '是');
      await page.keyboard.press('Escape');
    });
    await t.flush(page);
    const expected = fixture.slice(0, 2).map(value => value.title);
    await rowsMatch(t, page, expected);
    let db = await database(t, id);
    const group = db.advancedConfig.filterGroup;
    t.assert(group.conjunction === 'and' && group.subgroups[0].conjunction === 'or' && group.subgroups[0].rules.length === 2, 'Nested filter structure did not persist');
    t.assert(same((await query(t, id, db)).items.map(value => value.title).sort(), expected.slice().sort()), 'Independent Rust query disagrees with filter UI');
    const titleHeader = page.getByRole('columnheader', { name: '标题', exact: true });
    for (const [direction, ascending] of [['ascending', true], ['descending', false], ['none', null]]) {
      await t.action('Cycle actual Table title sort to ' + direction, () => titleHeader.click());
      db = await t.until(() => database(t, id), value => ascending === null ? !value.advancedConfig.sortRules.some(rule => rule.field === 'builtin:title')
        : value.advancedConfig.sortRules.some(rule => rule.field === 'builtin:title' && rule.ascending === ascending), 'Three-state Table sort failed: ' + direction);
      const observed = (await query(t, id, db)).items.map(value => value.title);
      if (ascending !== null) t.assert(same(observed, expected.slice().sort().sort((a, b) => ascending ? a.localeCompare(b) : b.localeCompare(a))), 'Actual backend sort order differs from independent lexical expectation');
      await rowsMatch(t, page, observed, true);
    }
    const fresh = await reloadDatabase(t, id, 'table'); await rowsMatch(t, fresh, expected);
    t.evidence('compound_filter', group);
  }},
  { id: 'W04', title: 'Actual Board drag and completed-stage semantics', async run(t) {
    const { page, id } = await newDatabase(t);
    const first = await newTableItem(t, page, id, t.prefix + '-first');
    const second = await newTableItem(t, page, id, t.prefix + '-second');
    await addView(t, page, id, 'board');
    const db = await database(t, id), columns = db.columns.slice().sort((a, b) => a.sortOrder - b.sortOrder);
    const doneIndex = columns.findIndex(value => value.isCompletedStage), openIndex = columns.findIndex(value => !value.isCompletedStage);
    t.assert(doneIndex >= 0 && openIndex >= 0, 'Database must provide both open and completed stages');
    const card = title => page.locator('.ax-item-card').filter({ has: page.locator('.ax-card-title strong', { hasText: title }) });
    const cards = index => page.locator('.ax-board-column').nth(index).locator('.ax-board-cards');
    // Drag from card padding through intermediate positions. A single jump over two
    // columns gives WebKit no intermediate dragover, and a column's center may hit a card.
    const drag = { sourcePosition: { x: 40, y: 6 }, steps: 12 };
    await t.action('Perform native browser drag of actual Board card into completed stage', () =>
      card(first.title).dragTo(cards(doneIndex), drag));
    let saved = await t.until(() => item(t, first.id), value => value.columnId === columns[doneIndex].id && value.isCompleted === true && Number.isFinite(value.completedAt), 'Board drop did not persist completed stage and timestamp');
    await cards(doneIndex).getByText(first.title, { exact: true }).waitFor();
    await t.action('Drag same actual Board card back into open stage', async () => {
      const target = cards(openIndex), bounds = await target.boundingBox();
      await card(first.title).dragTo(target, { ...drag, targetPosition: { x: 40, y: bounds.height - 4 } });
    });
    saved = await t.until(() => item(t, first.id), value => value.columnId === columns[openIndex].id && value.isCompleted === false && value.completedAt == null, 'Board reverse drop did not clear completion');
    await t.until(() => cards(openIndex).locator('.ax-card-title strong').allTextContents(), titles => same(titles, [second.title, first.title]), 'Open column did not append the returned card');
    await t.action('Drag actual Board card before its sibling to reorder', () =>
      card(first.title).dragTo(card(second.title), { ...drag, targetPosition: { x: 80, y: 18 } }));
    const ordered = await t.until(() => items(t, id), values => values.find(value => value.id === first.id).sortOrder < values.find(value => value.id === second.id).sortOrder, 'Board sibling drop did not persist ordering');
    t.assert(new Set(ordered.map(value => value.id)).size === 2 && ordered.length === 2, 'Board move duplicated records');
    const fresh = await reloadDatabase(t, id, 'board');
    const visible = await fresh.locator('.ax-board-column').nth(openIndex).locator('.ax-card-title strong').allTextContents();
    t.assert(visible.indexOf(first.title) < visible.indexOf(second.title), 'Fresh Board lost drag order');
    t.evidence('persisted_board_items', ordered);
  }},
  { id: 'W05', title: 'Formula schema and edited numeric property recalculation', async run(t) {
    const { page, id } = await newDatabase(t);
    const record = await newTableItem(t, page, id, t.prefix + '-formula');
    const schema = await addNumberProperty(t, page, id, 'Points', true);
    for (const [input, expected] of [['3', 6], ['4', 8]]) {
      await t.action('Edit actual typed property to ' + input + ' and observe real formula recalculation', async () => {
        await tableRow(page, record.title).getByRole('textbox', { name: 'Points', exact: true }).fill(input);
        await t.clickVisibleCenter(page, page.locator('.ax-database-title'));
      });
      const saved = await t.until(() => item(t, record.id), value => value.propertyValues[schema.property.id]?.number?._0 === Number(input), 'Formula input did not persist');
      const result = await t.until(() => query(t, id), value => value.computedByItem?.[record.id]?.['formula:' + schema.formula.id]?.value === expected, 'Independent Rust query did not recalculate formula');
      const cell = result.computedByItem[record.id]['formula:' + schema.formula.id];
      t.assert(cell.isError === false && cell.type === 'number', 'Formula result lost its numeric typed cell');
      await t.until(() => tableRow(page, record.title).innerText(), text => text.split(/\s+/).includes(String(expected)), 'Actual Table formula cell did not show updated result');
      t.evidence('typed_formula_result', { input: saved.propertyValues, cell });
    }
    const fresh = await reloadDatabase(t, id, 'table');
    await t.until(() => tableRow(fresh, record.title).innerText(), text => text.split(/\s+/).includes('8'), 'Fresh Table lost formula calculation');
  }},
  { id: 'W06', title: 'Competing Workspace writes and field preservation', async run(t) {
    const { page, id } = await newDatabase(t);
    const record = await newTableItem(t, page, id, t.prefix + '-base');
    await tableRow(page, record.title).locator('.ax-table-title').click();
    const externalTitle = t.prefix + '-external', localNotes = '真实 UI 尚未提交的备注';
    const external = await t.rpc('workspace.item.update', { id: record.id, title: externalTitle, expectedUpdatedAt: record.updatedAt },
      'genuine_competing_external_write_for_CAS_test');
    t.expectError({ operation: 'workspace.item.update', id: record.id, code: 'conflict', message: /^conflict: .* changed \(expected /, minimum: 1 });
    await t.action('Edit a genuinely stale actual record detail, causing a real CAS conflict', async () => {
      await page.locator('.ax-item-notes').fill(localNotes);
      await page.locator('.ax-item-detail h2').click();
    });
    await t.until(() => page.locator('.ax-error-banner').allTextContents(), values => values.some(value => value.includes('conflict:')), 'Genuine stale item edit did not report CAS conflict');
    const conflicted = await item(t, record.id);
    t.assert(conflicted.title === externalTitle && conflicted.notes !== localNotes && conflicted.updatedAt === external.updatedAt,
      'Conflicting UI write overwrote the competing persistent record');
    t.assert(await page.locator('.ax-item-notes').inputValue() === localNotes, 'CAS conflict discarded local UI notes');
    await t.action('Use actual recovery control to reload and retry local intent', () =>
      page.locator('.ax-item-detail footer').getByRole('button', { name: '重新载入并重试编辑', exact: true }).click());
    const recovered = await t.until(() => item(t, record.id), value => value.title === externalTitle && value.notes === localNotes, 'Recovery failed to preserve both external title and local notes');
    await page.locator('.ax-item-detail footer').getByRole('button', { name: '完成', exact: true }).click();
    const fresh = await reloadDatabase(t, id, 'table');
    await tableRow(fresh, recovered.title).locator('.ax-table-title').click();
    const finalTitle = t.prefix + '-rapid', finalNotes = '第二轮快速编辑保留两字段';
    await t.action('Rapidly edit two actual detail fields before one debounce commit', async () => {
      await fresh.getByRole('textbox', { name: '记录标题', exact: true }).fill(finalTitle);
      await fresh.locator('.ax-item-notes').fill(finalNotes);
      await fresh.locator('.ax-item-detail footer').getByRole('button', { name: '完成', exact: true }).click();
    });
    const final = await t.until(() => item(t, record.id), value => value.title === finalTitle && value.notes === finalNotes, 'Rapid legitimate edits lost one field');
    const secondReload = await reloadDatabase(t, id, 'table'); await tableRow(secondReload, final.title).waitFor();
    t.evidence('CAS_external_conflicted_recovered_final', { external, conflicted, recovered, final });
  }},
  { id: 'W11', title: 'Database New waits for submission and honors the default row template', async run(t) {
    const { page, id } = await newDatabase(t);
    const newRecord = () => page.locator('.ax-new-split').getByRole('button', { name: '新建', exact: true }).click();
    const quick = page.getByRole('dialog', { name: '新建', exact: true });
    const titleInput = quick.getByRole('textbox', { name: '记录标题', exact: true });
    const recordTitle = t.prefix + '-title-first';
    await t.action('Cancel a draft record and then submit a new title using the header popover', async () => {
      await newRecord();
      await titleInput.fill('Unsubmitted draft');
      t.assert((await items(t, id)).length === 0, 'Opening the record form inserted an unsubmitted record');
      await titleInput.press('Escape');
      await quick.waitFor({ state: 'hidden' });
      t.assert((await items(t, id)).length === 0, 'Cancelling the record form inserted a record');
      await newRecord();
      await titleInput.fill('  ' + recordTitle + '  ');
      await titleInput.press('Enter');
      await quick.waitFor({ state: 'hidden' });
    });
    const saved = await t.until(() => items(t, id), values => values.length === 1 && values[0].title === recordTitle, 'Header record form did not persist one trimmed title');
    const templateTitle = t.prefix + '-from-default';
    const schema = await openSchema(t, page);
    await t.action('Create an actual default row template through the database schema editor', async () => {
      await schema.getByRole('button', { name: '行模板', exact: true }).click();
      await schema.getByRole('button', { name: '添加行模板', exact: true }).click();
      const card = schema.locator('.ax-schema-card');
      await card.getByRole('textbox', { name: '记录标题', exact: true }).fill(templateTitle);
      await card.getByRole('textbox', { name: '备注', exact: true }).fill('Default note body');
      await card.getByRole('checkbox', { name: '设为默认模板', exact: true }).check();
      await schema.getByRole('button', { name: '保存', exact: true }).click();
    });
    await t.until(() => database(t, id), value => value.advancedConfig.templates.some(template =>
      template.id === value.advancedConfig.defaultTemplateId && template.defaultTitle === templateTitle), 'Template did not become the saved default');
    await schema.waitFor({ state: 'hidden' });
    await t.action('Use the default template directly from the primary header button', newRecord);
    const templated = await t.until(() => items(t, id), values => values.length === 2 && values.some(value =>
      value.title === templateTitle && value.notes === 'Default note body'), 'Default template did not create its title and notes');
    t.assert(!await quick.isVisible() && !await page.locator('.ax-item-detail').isVisible(), 'Default template opened a title or detail dialog');
    await tableRow(page, templateTitle).waitFor();
    await t.navigate(page, 'notes', null);
    await t.action('Return from Notes to the last standalone database via the actual sidebar menu', async () => {
      await page.getByRole('region', { name: '笔记与页面', exact: true }).getByRole('button', { name: '页面选项', exact: true }).click();
      await page.getByRole('menuitem', { name: '数据库', exact: true }).click();
      await t.until(() => t.selected(page), selected => selected === id, 'Notes sidebar did not reopen the most recently used database');
      await tableRow(page, templateTitle).waitFor();
    });
    t.evidence('title_first_and_default_template_records', { saved, templated });
  }},
];
