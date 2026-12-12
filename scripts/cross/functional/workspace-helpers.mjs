import { array, same } from './runtime.mjs';

export const viewNames = { table: '表格', board: '看板', timeline: '时间线', list: '列表', calendar: '日历', gallery: '画廊' };
export const database = (t, id) => t.rpc('workspace.database.get', { id });
export const item = (t, id) => t.rpc('workspace.item.get', { id });
export const items = async (t, id) => array(await t.rpc('workspace.item.list', { databaseId: id, includeCompleted: true }));
export const tableRow = (page, title) => page.locator('.ax-table-row').filter({ has: page.locator('.ax-table-title', { hasText: title }) });
export const configTab = (db, type) => db.advancedConfig.viewTabs.find(view => view.viewType === type);

export async function newDatabase(t) {
  const page = await t.newPage(); await t.navigate(page, 'pages', null);
  const before = new Set(array(await t.rpc('workspace.database.list')).map(value => value.id));
  await t.action('Create database from the actual Page Tools menu', async () => {
    await page.getByRole('button', { name: '页面工具', exact: true }).click();
    await page.getByRole('menuitem', { name: '新建数据库', exact: true }).click();
  });
  const id = await t.until(() => t.selected(page), value => typeof value === 'string' && !before.has(value), 'New Database UI did not select a new ID');
  await page.locator('.ax-database-title').waitFor();
  await rename(t, page, id, t.prefix);
  const value = await database(t, id);
  t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'workspaceDatabase', id });
  t.evidence('database_created_through_UI', value);
  return { page, id, value };
}

export async function rename(t, page, id, title) {
  await t.action('Rename the actual database title and press Enter', async () => {
    await page.locator('.ax-database-title').click();
    await page.locator('.ax-database-title-input').fill(title);
    await page.locator('.ax-database-title-input').press('Enter');
  });
  return t.until(() => database(t, id), value => value.title === title, 'Database title did not persist');
}

export async function newTableItem(t, page, databaseId, title) {
  const before = new Set((await items(t, databaseId)).map(value => value.id));
  await t.action('Type into the actual Table new row input and submit', async () => {
    const input = page.locator('.ax-table-creator input[aria-label="新记录标题"]');
    await t.clickVisibleCenter(page, input);
    await page.keyboard.insertText(title);
    t.assert(await input.inputValue() === title, 'Table did not receive the exact new title');
    await page.keyboard.press('Enter');
  });
  const created = await t.until(() => items(t, databaseId), values => values.some(value => value.title === title && !before.has(value.id)),
    'Table row creation did not persist');
  const value = created.find(value => value.title === title && !before.has(value.id));
  await tableRow(page, title).waitFor();
  t.evidence('created_workspace_item', value); return value;
}

export async function selectView(t, page, databaseId, type) {
  const db = await database(t, databaseId), tab = configTab(db, type);
  t.assert(tab, 'Required independent saved view missing: ' + type);
  const tabs = page.locator('.ax-view-tabs');
  const currentLabels = await tabs.getByRole('button', { name: '新建自定义数据库视图', exact: true }).isVisible();
  const builtIn = type[0].toUpperCase() + type.slice(1);
  const translated = type === 'timeline' && currentLabels ? '时间轴' : viewNames[type];
  const label = !tab.name || (currentLabels && tab.name === builtIn) ? translated : tab.name;
  await t.action('Select actual saved view ' + type, () => tabs.getByRole('button', { name: label, exact: true }).click());
  await page.locator('.ax-database-content.view-' + type).waitFor();
  await t.until(() => database(t, databaseId), value => value.advancedConfig.activeViewTabId === tab.id &&
    value.advancedConfig.activeViewType === type, 'Saved active view did not persist: ' + type);
}

export async function addView(t, page, databaseId, type) {
  const before = await database(t, databaseId);
  await t.action('Add an independent saved view through the actual Add View menu: ' + type, async () => {
    const opener = page.locator('.ax-view-tabs').getByRole('button', { name: /^(新建自定义数据库视图|添加视图)$/ });
    await opener.waitFor();
    const custom = await opener.getAttribute('aria-label') === '新建自定义数据库视图';
    await opener.click();
    if (custom) {
      const form = page.locator('.ax-add-view-menu');
      await form.getByRole('textbox', { name: '视图名称', exact: true }).fill(t.result.id + '-' + type);
      await form.getByRole('button', { name: '布局', exact: true }).click();
      await page.getByRole('menuitem', { name: type === 'timeline' ? '时间轴' : viewNames[type], exact: true }).click();
      await form.getByRole('button', { name: '创建视图', exact: true }).click();
    } else {
      await page.getByRole('menuitem', { name: viewNames[type], exact: true }).click();
    }
  });
  const value = await t.until(() => database(t, databaseId), value => value.advancedConfig.viewTabs.length === before.advancedConfig.viewTabs.length + 1 &&
    value.advancedConfig.activeViewType === type, 'Adding the saved view did not persist');
  await page.locator('.ax-database-content.view-' + type).waitFor(); return value;
}

export async function ensureSixViews(t, page, id) {
  for (const type of ['board', 'timeline', 'list', 'calendar', 'gallery']) {
    if (!configTab(await database(t, id), type)) await addView(t, page, id, type);
  }
  const saved = await database(t, id);
  t.assert(saved.advancedConfig.viewTabs.length === 6 && new Set(saved.advancedConfig.viewTabs.map(value => value.id)).size === 6,
    'Six independent saved view identities were not persisted');
  return saved;
}

export async function choose(page, trigger, label) {
  await trigger.click(); await page.getByRole('menuitem', { name: label, exact: true }).last().click();
}

export async function openSchema(t, page) {
  await t.action('Open actual database schema editor', async () => {
    await page.getByRole('button', { name: '数据库工具', exact: true }).click();
    await page.getByRole('menuitem', { name: '属性、公式与关联', exact: true }).click();
  });
  return page.locator('.ax-schema-dialog');
}

export async function addNumberProperty(t, page, id, name = 'Points', formula = false) {
  const dialog = await openSchema(t, page);
  await t.action('Create number property in actual schema dialog', async () => {
    await dialog.getByRole('button', { name: '添加属性', exact: true }).click();
    const card = dialog.locator('.ax-schema-card').last();
    await card.getByRole('textbox', { name: '属性名称', exact: true }).fill(name);
    await choose(page, card.locator('button.ax-select').first(), '数字');
    if (formula) {
      await dialog.locator('.ax-segmented').getByRole('button', { name: '公式', exact: true }).click();
      await dialog.getByRole('button', { name: '添加公式', exact: true }).click();
      await dialog.getByRole('textbox', { name: '公式名称', exact: true }).fill('Double');
      await dialog.locator('textarea.ax-formula-input').fill('prop("Points") * 2');
    }
    await dialog.locator('footer').getByRole('button', { name: '保存', exact: true }).click();
  });
  await dialog.waitFor({ state: 'hidden' });
  const db = await t.until(() => database(t, id), db => db.properties.some(value => value.name === name && value.type === 'number') &&
    (!formula || db.advancedConfig.formulas.some(value => value.name === 'Double')), 'Typed property/formula schema did not persist');
  return { db, property: db.properties.find(value => value.name === name), formula: db.advancedConfig.formulas.find(value => value.name === 'Double') };
}

export async function query(t, id, db) {
  const value = db ?? await database(t, id), config = value.advancedConfig;
  return t.rpc('workspace.query', { databaseId: id, config, viewId: config.activeViewTabId, showCompleted: true });
}

export async function reloadDatabase(t, id, type = null) {
  const page = await t.newPage(); await t.navigate(page, 'pages', id);
  await page.locator('.ax-database').waitFor();
  const db = await database(t, id);
  const expectedType = type ?? db.advancedConfig.activeViewType;
  await page.locator('.ax-database-content.view-' + expectedType).waitFor();
  t.evidence('fresh_context_database_reload', { id, activeViewType: expectedType, updatedAt: db.updatedAt });
  return page;
}

export async function rowsMatch(t, page, expected, ordered = false) {
  return t.until(() => page.locator('.ax-table-row .ax-table-title').allTextContents(),
    values => same(ordered ? values : values.slice().sort(), ordered ? expected : expected.slice().sort()), 'Actual displayed row identities/order differs from independent expected result');
}

export async function dragPointer(page, locator, dx, dy = 0) {
  // The committed RPC can precede rendering and the component's busy=false transition.
  await locator.scrollIntoViewIfNeeded();
  await page.waitForFunction(el => !el.matches(':disabled'), await locator.elementHandle());
  const bounds = await locator.boundingBox(); if (!bounds) throw new Error('Actual pointer target has no visible bounds');
  const x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2;
  await page.mouse.move(x, y);
  const hit = await locator.evaluate((el, p) => !el.disabled && el.contains(document.elementFromPoint(p.x, p.y)), { x, y });
  if (!hit) throw new Error('Actual enabled drag control was not hit at the measured center');
  const trace = await locator.evaluateHandle(el => ({ result: new Promise(resolve => {
    const events = [];
    const finish = () => {
      for (const type of names) el.removeEventListener(type, capture, true);
      clearTimeout(timer); resolve(events);
    };
    const capture = e => {
      events.push({ type: e.type, x: e.clientX, y: e.clientY, pointerId: e.pointerId, trusted: e.isTrusted, disabled: el.disabled });
      if (e.type === 'pointerup' || e.type === 'pointercancel') finish();
    };
    const names = ['pointerdown', 'gotpointercapture', 'pointerup', 'pointercancel'];
    const timer = setTimeout(finish, 3000);
    for (const type of names) el.addEventListener(type, capture, true);
  }) }));
  let events;
  try {
    await page.mouse.down();
    try { await page.mouse.move(x + dx, y + dy, { steps: 8 }); } finally { await page.mouse.up(); }
    events = await trace.evaluate(record => record.result);
  } finally { await trace.dispose(); }
  const down = events.find(v => v.type === 'pointerdown'), up = events.find(v => v.type === 'pointerup');
  if (!down?.trusted || !up?.trusted || down.disabled || down.pointerId !== up.pointerId || Math.abs(up.x - down.x - dx) > 1)
    throw new Error('Timeline did not receive the intended trusted pointer gesture: ' + JSON.stringify(events));
  return { bounds, dx, dy, events };
}
