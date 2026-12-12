import * as fs from 'node:fs/promises';
import path from 'node:path';
import { array, noteText, paragraphs, runs, segment, same, sha } from './runtime.mjs';

const body = page => page.locator('.ax-note-pane .ax-editor-prosemirror').first();
const marker = (t, suffix) => t.prefix + '-' + suffix;
const mod = page => page.evaluate(() => /Mac|iPhone|iPad/.test(navigator.platform) ? 'Meta' : 'Control');
async function typeLines(t, editor, lines, replace = false) {
  await t.action('Type actual editor paragraphs' + (replace ? ' after keyboard Select All/Delete' : ''), async () => {
    await editor.click();
    if (replace) { await editor.press('ControlOrMeta+A'); await editor.press('Backspace'); }
    for (let i = 0; i < lines.length; i += 1) {
      if (i) await editor.press('Enter');
      await editor.pressSequentially(lines[i]);
    }
  });
}
async function atEnd(editor) {
  await editor.click(); await editor.press('ControlOrMeta+A'); await editor.press('ArrowRight');
}
async function slash(t, page, command) {
  const editor = body(page);
  await atEnd(editor);
  if ((await editor.innerText()).trim()) await editor.press('Enter');
  await t.action('Type /' + command + ' and choose its real Notes slash menu item', async () => {
    await editor.pressSequentially('/' + command);
    const option = page.locator('.ax-editor-smart-menu').getByRole('option').filter({
      has: page.locator('strong').filter({ hasText: new RegExp('/' + command + '$') }),
    });
    await option.waitFor({ state: 'visible' }); await option.click();
  });
}
async function settings(t, page, tab) {
  await t.action('Open real Settings / ' + tab, async () => {
    await page.getByRole('button', { name: /^偏好设置$/ }).click();
    await page.locator('.ax-settings-dialog').getByRole('tab', { name: tab, exact: true }).click();
  });
  return page.locator('.ax-settings-dialog');
}
async function closeSettings(page) { await page.locator('.ax-settings-dialog').getByRole('button', { name: '关闭', exact: true }).click(); }
async function inspect(t, page) {
  await t.action('Open actual note Inspector', () => page.locator('.ax-toolbar').getByRole('button', { name: /^切换右侧检查器 \([^)]+I\)$/ }).click());
  await page.locator('.ax-note-inspector').waitFor({ state: 'visible' });
}
export async function passwordSubmit(page, value) {
  const form = page.locator('#ax-password-form');
  const inputs = form.locator('input[type=password]');
  await inputs.first().fill(value);
  if (await inputs.count() === 2) await inputs.nth(1).fill(value);
  await form.locator('input[type=password]').first().press('Enter');
}
async function masterStatus(t, dialog, configured) {
  const status = dialog.getByRole('tabpanel', { name: '笔记锁定', exact: true })
    .locator('.ax-setting-row').filter({ hasText: '笔记密码' }).getByRole('status');
  const expected = configured ? '已设置' : '未设置';
  const label = await t.until(() => status.innerText(), text => text === expected || text === '无法读取' || (!configured && text === '已设置'),
    'Settings / 笔记锁定 did not show the expected password state ' + expected);
  t.evidence('master_status_ui', { label, expected });
  if (label === '无法读取') {
    const failure = t.result.rpc.findLast(entry => entry.source === 'browser_UI' && entry.operation === 'security.status' && !entry.ok);
    throw new Error('Settings / 笔记锁定 could not read security.status: ' + (failure?.error?.message ?? label));
  }
  t.assert(label === expected, 'Unexpected master password state in the isolated database');
}
export async function ensureMaster(t, page) {
  if (t.h.passwordInitialized) {
    const existing = await t.rpc('security.status');
    t.assert(existing.hasMasterPassword === true, 'The previously UI-configured master password disappeared');
    return;
  }
  const dialog = await settings(t, page, '笔记锁定');
  await masterStatus(t, dialog, false);
  await t.action('Configure the master password in actual Settings', async () => {
    await dialog.getByRole('button', { name: '设置密码…', exact: true }).click();
    await page.getByRole('dialog', { name: '设置主密码', exact: true }).locator('#ax-password-form').waitFor();
    await passwordSubmit(page, t.h.password);
    await page.locator('#ax-password-form').waitFor({ state: 'hidden' });
  });
  await masterStatus(t, dialog, true);
  const stored = await t.rpc('security.status');
  t.assert(stored.hasMasterPassword === true, 'Settings did not persist the master password state');
  const configured = await t.rpc('security.verifyPassword', { password: t.h.password });
  t.assert(configured.valid === true, 'Real Settings UI did not configure the test password');
  t.h.passwordInitialized = true;
  await closeSettings(page);
}

const N01 = {
  id: 'N01', title: 'Notes Unicode, bold, undo/redo, navigation and durable reload',
  async run(t) {
    const page = await t.newPage(); const first = await t.createNote(page);
    const text = marker(t, '中文😀-Latin');
    await typeLines(t, first.editor, [text]);
    await t.action('Select actual text and apply platform Bold shortcut', async () => {
      await first.editor.press('ControlOrMeta+A'); await first.editor.press('ControlOrMeta+B');
      await first.editor.locator('strong').first().waitFor();
      await first.editor.press('ControlOrMeta+Z');
      await t.saveNote(page, first.id, n => noteText(n) === text && runs(n).every(r => !r.isBold), 'Undoing Bold removed the typed text');
      await first.editor.press('ControlOrMeta+Shift+Z');
      await first.editor.locator('strong').first().waitFor();
      await first.editor.press('ArrowRight'); await first.editor.pressSequentially('!');
    });
    const final = await t.saveNote(page, first.id, value => noteText(value) === text + '!', 'Typed Unicode/bold content did not persist');
    t.assert(runs(final).filter(run => String(run.text ?? '').trim()).every(run => run.isBold === true), 'Bold is absent in persisted runs');
    await t.action('Undo through actual platform keyboard shortcut', () => first.editor.press('ControlOrMeta+Z'));
    const undone = await t.saveNote(page, first.id, value => noteText(value) === text && runs(value).some(r => r.isBold), 'Undo also removed the preceding formatted text');
    t.evidence('undo_before_redo', { document: undone.document });
    await t.action('Redo through actual platform keyboard shortcut', () => first.editor.press('ControlOrMeta+Shift+Z'));
    const redone = await t.saveNote(page, first.id, value => noteText(value) === text + '!', 'Redo did not restore the typed content');
    t.assert(redone.updatedAt > first.note.updatedAt, 'Note version did not advance');
    const second = await t.createNote(page);
    const tree = page.locator('.ax-sidebar-tree');
    const firstRow = tree.locator('.ax-tree-row[id$="notes:' + first.id + '"] .ax-tree-label').getByText(text + '!', { exact: true });
    await t.action('Reveal the exact first note before editing the second', async () => {
      await tree.locator('.ax-tree-row[aria-selected="true"][id$="notes:' + second.id + '"]').waitFor();
      // Selecting a sibling in another folder retires the first temporary reveal path.
      // Open its ancestors through the real chevrons before starting the save race.
      const opened = [];
      if (!(await firstRow.count()) && redone.folderId && redone.folderId !== second.note.folderId) {
        const folders = new Map(array(await t.rpc('folder.list')).map(f => [f.id, f]));
        const path = [];
        for (let id = redone.folderId; id; id = folders.get(id).parentId) {
          t.assert(folders.has(id) && !path.includes(id), 'Missing or cyclic ancestor in the first note folder path');
          path.unshift(id);
        }
        for (const id of path) {
          const folder = tree.locator('.ax-tree-row[id$="folder:' + id + '"]');
          if (await folder.getAttribute('aria-expanded') === 'false') {
            await folder.locator('.ax-tree-chevron').click();
            opened.push(id);
          }
        }
      }
      t.evidence('note_switch_destinations', { first: redone.folderId, second: second.note.folderId, opened });
      await firstRow.waitFor({ state: 'visible' });
      await firstRow.scrollIntoViewIfNeeded();
      t.assert(await t.selected(page) === second.id, 'Expanding a folder changed the active note');
    });
    await typeLines(t, second.editor, [marker(t, 'second-note')]);
    await t.action('Navigate immediately through actual sidebar row while a save is pending', () => t.clickVisibleCenter(page, firstRow));
    await t.until(() => t.selected(page), id => id === first.id, 'Sidebar did not navigate back');
    const secondSaved = await t.rpc('note.get', { id: second.id });
    t.assert(noteText(secondSaved) === marker(t, 'second-note'), 'Pending second note save was lost or mixed');
    const reopened = await t.reloadNote(first.id, text + '!');
    const untouched = await t.rpc('note.get', { id: first.id });
    await t.navigate(reopened, 'notes', second.id);
    await t.flush(reopened);
    t.assert((await t.rpc('note.get', { id: first.id })).updatedAt === untouched.updatedAt,
      'Navigating away from an untouched editor changed the note timestamp');
    t.result.scope = 'Unicode characters via real keyboard input, not OS IME composition; undo/redo and two-note save barrier.';
  },
};

const N02 = {
  id: 'N02', title: 'Markdown heading, checkbox completion and collapsed-content preservation',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page);
    const heading = marker(t, 'heading'); const hidden = marker(t, 'hidden-body'); const task = marker(t, 'task');
    await typeLines(t, created.editor, ['## ' + heading, hidden, '[] ' + task]);
    await t.action('Check the actual checklist control with the mouse', () => t.clickVisibleCenter(page,
      page.locator('.ax-note-editor [data-aexus-toggle="check"]')));
    const checked = await t.saveNote(page, created.id, value => paragraphs(value).some(p => p.style === 'checklist' && p.isChecked), 'Checklist completion was not persisted');
    const taskParagraph = paragraphs(checked).find(p => p.style === 'checklist');
    t.assert(Number.isFinite(taskParagraph?.taskMeta?.completedAt), 'Completion timestamp is absent');
    await t.action('Collapse the actual heading', () => t.clickVisibleCenter(page,
      page.locator('.ax-note-editor [data-aexus-toggle="fold"]').first()));
    const collapsed = await t.saveNote(page, created.id, value => paragraphs(value).some(p => p.style === 'heading' && p.isCollapsed), 'Heading collapse was not persisted');
    t.assert(noteText(collapsed).includes(hidden) && noteText(collapsed).includes(task), 'Folding deleted hidden content');
    const reopened = await t.reloadNote(created.id, heading);
    await reopened.locator('.ax-editor-folded').first().waitFor({ state: 'hidden' });
    await t.action('Find hidden text without persisting an expanded heading', async () => {
      await body(reopened).press('ControlOrMeta+f');
      const query = reopened.getByRole('textbox', { name: '查找内容', exact: true });
      await query.fill(hidden);
      await body(reopened).locator('.ax-editor-find-match.is-current').first().waitFor();
      await query.press('Escape');
      await reopened.locator('.ax-editor-folded').first().waitFor({ state: 'hidden' });
      await t.flush(reopened);
      t.assert((await t.rpc('note.get', { id: created.id })).updatedAt === collapsed.updatedAt, 'Find changed the saved note');
    });
    await t.action('Expand the real saved heading in a fresh context', () => t.clickVisibleCenter(reopened,
      reopened.locator('.ax-note-editor [data-aexus-toggle="fold"]').first()));
    await t.until(() => body(reopened).innerText(), value => value.includes(hidden) && value.includes(task), 'Expanded saved content is missing');
  },
};

const N03 = {
  id: 'N03', title: 'Notes slash inserts table, LaTeX and sketch segments with no command residue',
  async run(t) {
    const page = await t.newPage();
    for (const [kind, selector] of [['table', '.ax-editor-table-block'], ['latex', '.ax-editor-latex-block'], ['sketch', '.ax-editor-sketch-block']]) {
      const created = await t.createNote(page); const before = marker(t, 'before-' + kind);
      await typeLines(t, created.editor, [before]); await slash(t, page, kind);
      await page.locator(selector).waitFor({ state: 'visible' });
      const saved = await t.saveNote(page, created.id, value => Boolean(segment(value, kind)), 'Slash did not save a real ' + kind + ' segment');
      t.assert(noteText(saved).includes(before) && !noteText(saved).includes('/' + kind), 'Slash consumed unrelated text or left command residue');
      const reopened = await t.reloadNote(created.id, before);
      await reopened.locator(selector).waitFor({ state: 'visible' });
    }
  },
};

const N04 = {
  id: 'N04', title: 'Editable table dimensions, cell values, Tab and original Enter navigation',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page); await slash(t, page, 'table');
    const table = page.locator('.ax-editor-table-block');
    await t.action('Edit real table cells and change structure', async () => {
      await table.locator('[data-cell="0:0"]').fill('A');
      await table.locator('[data-cell="0:1"]').fill('B');
      await table.locator('[data-cell="1:0"]').fill('C');
      await table.getByRole('button', { name: '添加行', exact: true }).click();
      await table.getByRole('button', { name: '添加列', exact: true }).click();
      // The first-row cell exposes its remove button only while the pointer is over it.
      await table.locator('[data-cell="0:3"]').hover();
      await table.getByRole('button', { name: '删除第4列', exact: true }).click();
      await table.getByRole('button', { name: '删除第3行', exact: true }).click();
      await table.getByRole('button', { name: '表头', exact: true }).click();
      await table.locator('[data-cell="1:2"]').fill('D');
      await table.locator('[data-cell="1:2"]').press('Tab');
    });
    let saved = await t.saveNote(page, created.id, value => segment(value, 'table')?.data?.rows?.length === 3, 'Tab from last cell did not append a row');
    t.assert(segment(saved, 'table').data.hasHeaderRow === false, 'Header toggle was not saved');
    t.assert(await table.locator('[data-cell="2:0"]').evaluate(node => document.activeElement === node), 'Tab focus did not move to new first cell');
    await t.action('Press Enter in a nonfinal table row', () => table.locator('[data-cell="0:1"]').press('Enter'));
    await t.until(() => table.locator('[data-cell="1:1"]').evaluate(node => document.activeElement === node), Boolean,
      'Original Enter semantics require same-column movement to the following row');
    await t.action('Press Enter in the last table row', () => table.locator('[data-cell="2:1"]').press('Enter'));
    saved = await t.saveNote(page, created.id, value => segment(value, 'table')?.data?.rows?.length === 4, 'Last-row Enter did not append a row');
    const data = segment(saved, 'table').data;
    t.assert(same(data.rows, [['A', 'B', ''], ['C', '', 'D'], ['', '', ''], ['', '', '']]), 'Table edits changed unrelated cells or inserted Enter newline');
    t.assert(await table.locator('[data-cell="3:1"]').evaluate(node => document.activeElement === node), 'Enter did not focus same column of appended row');
    const reopened = await t.reloadNote(created.id);
    t.assert(await reopened.locator('.ax-editor-table-block textarea').count() === 12, 'Reloaded table dimensions differ');
    t.assert(await reopened.locator('[data-cell="1:2"]').inputValue() === 'D', 'Reloaded cell value differs');
  },
};

const N05 = {
  id: 'N05', title: 'Offline inline/block LaTeX source editing and durable rendering',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page);
    await typeLines(t, created.editor, ['Inline $x^2$ ']);
    const inline = page.locator('.ax-editor-inline-math [role=button]');
    await inline.waitFor({ state: 'visible' });
    await t.action('Edit the real inline LaTeX node', async () => {
      // Target the painted x in KaTeX's visible HTML layer. The inline role also
      // wraps a clipped MathML layer whose bounds need not be a real hit target.
      const base = inline.locator('.katex-html .mathnormal').filter({ hasText: /^x$/ });
      await base.dblclick();
      await page.getByRole('textbox', { name: 'LaTeX 公式', exact: true }).fill('x^3');
      await page.getByRole('textbox', { name: 'LaTeX 公式', exact: true }).press('Enter');
    });
    await slash(t, page, 'latex');
    const block = page.locator('.ax-editor-latex-block');
    await t.action('Edit real block LaTeX source and finish', async () => {
      const source = block.getByRole('textbox', { name: 'LaTeX 公式源代码', exact: true });
      await source.waitFor({ state: 'visible' });
      await t.until(() => source.evaluate(el => el.ownerDocument.activeElement === el), Boolean, 'New equation did not focus its source editor');
      await page.keyboard.type('e^{i\\pi}+1=0');
      t.assert(await source.inputValue() === 'e^{i\\pi}+1=0', 'Block insertion moved typing to another editor');
      await block.getByRole('button', { name: '完成', exact: true }).click();
    });
    const saved = await t.saveNote(page, created.id, value => segment(value, 'latex')?.expression === 'e^{i\\pi}+1=0' &&
      runs(value).some(run => run.latexExpression === 'x^3'), 'Inline or block LaTeX source did not persist');
    t.assert(await page.locator('.ax-note-editor .katex').count() >= 2, 'Both actual offline KaTeX renders are required');
    t.assert(await page.locator('.ax-note-editor .katex-error').count() === 0, 'Valid LaTeX rendered an error');
    const reopened = await t.reloadNote(created.id);
    await reopened.locator('.ax-editor-latex-block .katex').waitFor({ state: 'visible' });
    t.assert((await t.rpc('note.get', { id: created.id })).document && runs(saved).some(run => run.latexExpression === 'x^3'), 'Formula structure missing');
    await t.action('Open saved equation by clicking its rendered preview and close it with Escape', async () => {
      const preview = reopened.getByRole('button', { name: '切换公式编辑', exact: true });
      const source = reopened.getByRole('textbox', { name: 'LaTeX 公式源代码', exact: true });
      await preview.click();
      t.assert(await source.inputValue() === 'e^{i\\pi}+1=0', 'Resuming equation edit lost the saved source');
      await source.press('Escape');
      t.assert(await preview.getAttribute('aria-expanded') === 'false', 'Escape did not close the LaTeX source editor');
    });
    t.result.scope = 'Valid block and inline formula roundtrip; malformed-expression UX is a separate unclaimed edge.';
  },
};

const N06 = {
  id: 'N06', title: 'Math Notes variable evaluation, percentage semantics and recomputation',
  async run(t) {
    const page = await t.newPage(); const dialog = await settings(t, page, '编辑器');
    await t.action('Enable Math Notes through its actual Settings switch', () => dialog.getByRole('switch', { name: '数学笔记', exact: true }).setChecked(true));
    await closeSettings(page);
    t.assert((await t.rpc('settings.get')).enableMathNotes === true, 'Math Notes setting did not persist');
    const created = await t.createNote(page);
    await typeLines(t, created.editor, ['预算 = 100', '预算 + 10% =', '1 / 0 =']);
    await t.until(() => page.locator('[data-math-result]').evaluateAll(nodes => nodes.map(node => node.getAttribute('data-math-result'))),
      values => values.includes('110'), 'Actual Math Notes result did not become110');
    let saved = await t.saveNote(page, created.id, value => runs(value).some(run => run.mathResult === '110'), 'Math result110 did not persist');
    const bad = paragraphs(saved).find(p => (p.runs ?? []).map(run => run.text ?? '').join('').includes('1 / 0'));
    t.assert(bad && !(bad.runs ?? []).some(run => run.mathResult), 'Division by zero acquired a successful result');
    await typeLines(t, created.editor, ['预算 = 200', '预算 + 10% =', '1 / 0 ='], true);
    saved = await t.saveNote(page, created.id, value => runs(value).some(run => run.mathResult === '220'), 'Changed variable did not recalculate to220');
    t.assert(noteText(saved).includes('预算 + 10% =') && !noteText(saved).includes('220'), 'Computed literal was appended to document source');
    const reopened = await t.reloadNote(created.id, '预算 = 200');
    await t.until(() => reopened.locator('[data-math-result]').evaluateAll(nodes => nodes.map(node => node.getAttribute('data-math-result'))),
      values => values.includes('220'), 'Fresh context failed to render result220');
    await t.rpc('settings.update', { enableMathNotes: false }, 'explicit_test_cleanup');
  },
};

const N07 = {
  id: 'N07', title: 'Wiki autocomplete, real navigation and bidirectional index removal',
  async run(t) {
    const page = await t.newPage(); const target = await t.createNote(page); const targetTitle = marker(t, 'wiki-target');
    await typeLines(t, target.editor, [targetTitle]);
    const targetNote = await t.saveNote(page, target.id, value => noteText(value) === targetTitle, 'Wiki target body did not save');
    t.assert(targetNote.title === targetTitle, 'UI-created note title must be the typed first paragraph for autocomplete');
    const source = await t.createNote(page);
    await t.action('Type wiki prefix and choose the actual target suggestion', async () => {
      await source.editor.pressSequentially('[[' + targetTitle);
      await page.locator('.ax-editor-smart-menu').getByRole('option').filter({ hasText: targetTitle }).click();
    });
    let saved = await t.saveNote(page, source.id, value => runs(value).some(run => run.link?.note?.noteId === target.id), 'Wiki target ID did not persist in actual text run');
    const links = array(await t.rpc('note.links', { id: source.id }));
    const backs = array(await t.rpc('note.backlinks', { id: target.id }));
    t.evidence('link_indexes', { links, backlinks: backs });
    t.assert(links.some(link => [link.targetNoteId, link.targetId, link.id].includes(target.id)), 'Outgoing link index lacks target');
    t.assert(backs.some(link => [link.sourceNoteId, link.sourceId, link.id].includes(source.id)), 'Backlink index lacks source');
    // In an editable ProseMirror view, a plain click positions the caret.
    // Follow the link with the same native primary modifier used by AexusInteractions.
    const primary = await mod(page);
    const link = source.editor.locator('.ax-editor-note-link[data-note-id="' + target.id + '"]');
    const before = await t.selected(page);
    t.assert(before === source.id && await link.innerText() === targetTitle, 'Wiki activation must start in the source editor on the exact target label');
    await t.action('Follow the editable Wiki link via ' + primary + '+click', () => link.click({ modifiers: [primary] }));
    const selected = await t.until(() => t.selected(page), id => id === target.id, 'Wiki activation did not navigate to target ID');
    const destination = page.locator('.ax-note-pane .ax-note-editor[data-note-id="' + target.id + '"] .ax-editor-prosemirror').first();
    await destination.waitFor({ state: 'visible' });
    await t.until(() => destination.innerText(), value => value.trim() === targetTitle, 'Wiki destination did not render the exact target body');
    t.evidence('wiki_navigation', { primary, before, selected, expected: target.id });
    const reopened = await t.reloadNote(source.id, targetTitle);
    await t.action('Remove the actual wiki run with keyboard editing', async () => {
      const input = body(reopened); await t.clickVisibleCenter(reopened, input); await input.press('ControlOrMeta+A'); await input.press('Backspace');
      await input.pressSequentially(marker(t, 'link-removed'));
    });
    saved = await t.saveNote(reopened, source.id, value => !runs(value).some(run => run.link?.note?.noteId === target.id), 'Wiki removal did not persist');
    t.assert(noteText(saved).includes('link-removed'), 'Replacement text missing');
    const afterLinks = array(await t.rpc('note.links', { id: source.id }));
    const afterBacks = array(await t.rpc('note.backlinks', { id: target.id }));
    t.assert(!afterLinks.some(link => [link.targetNoteId, link.targetId, link.id].includes(target.id)), 'Outgoing index retained removed wiki link');
    t.assert(!afterBacks.some(link => [link.sourceNoteId, link.sourceId, link.id].includes(source.id)), 'Backlink index retained removed wiki link');
  },
};

const N08 = {
  id: 'N08', title: 'Real sketch pointer strokes, marker/undo and sparse-segment eraser',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page); await slash(t, page, 'sketch');
    const block = page.locator('.ax-editor-sketch-block'); const canvas = block.locator('.ax-editor-sketch-canvas');
    await canvas.scrollIntoViewIfNeeded(); const bounds = await canvas.boundingBox();
    t.assert(bounds && bounds.width > 320 && bounds.height >= 160, 'Sketch has no usable actual bounds');
    const draw = async (y, steps) => {
      await page.mouse.move(bounds.x + 35, bounds.y + y); await page.mouse.down();
      await page.mouse.move(bounds.x + 285, bounds.y + y, { steps }); await page.mouse.up();
    };
    await t.action('Draw a real sparse long pen stroke with one pointer move', () => draw(55, 1));
    let saved = await t.saveNote(page, created.id, value => segment(value, 'sketch')?.sketchData?.strokes?.length === 1, 'Pointer stroke did not persist at pointer-up');
    t.assert(segment(saved, 'sketch').sketchData.strokes[0].points.every(point => Number.isFinite(point.x) && Number.isFinite(point.y)), 'Non-finite stroke coordinates');
    await t.action('Select blue marker and draw a second real stroke', async () => {
      await block.getByRole('button', { name: '画笔颜色：蓝色', exact: true }).click();
      await block.getByRole('button', { name: '马克笔', exact: true }).click();
      await draw(115, 5);
    });
    saved = await t.saveNote(page, created.id, value => segment(value, 'sketch')?.sketchData?.strokes?.length === 2, 'Second stroke missing');
    const second = segment(saved, 'sketch').sketchData.strokes[1];
    t.assert(second.tool === 'marker' && second.colorHex === '#007AFF' && second.opacity === 0.7, 'Selected marker attributes did not persist');
    await t.action('Undo the actual last stroke', () => block.getByRole('button', { name: '撤销最后一笔', exact: true }).click());
    await t.saveNote(page, created.id, value => segment(value, 'sketch')?.sketchData?.strokes?.length === 1, 'Undo did not remove only the second stroke');
    await t.action('Erase the midpoint between sparse sampled endpoints', async () => {
      await block.getByRole('button', { name: '橡皮擦', exact: true }).click();
      await page.mouse.click(bounds.x + 160, bounds.y + 55);
    });
    await t.saveNote(page, created.id, value => segment(value, 'sketch')?.sketchData?.strokes?.length === 0,
      'Original point-to-segment eraser must remove a sparse stroke at its midpoint');
    await block.getByRole('button', { name: '网格', exact: true }).click();
    saved = await t.saveNote(page, created.id, value => segment(value, 'sketch')?.sketchData?.paperStyle === 'grid', 'Paper style did not save');
    const reopened = await t.reloadNote(created.id);
    t.assert(await reopened.locator('.ax-editor-sketch-canvas polyline').count() === 0, 'Erased strokes reappeared after reload');
  },
};

const N09 = {
  id: 'N09', title: 'Manual version snapshot, actual Diff and restore with Before Restore retention',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page); const originalText = marker(t, 'original');
    await typeLines(t, created.editor, [originalText, 'second original line']);
    const before = await t.saveNote(page, created.id, value => noteText(value).includes(originalText), 'Version fixture was not saved');
    const prior = new Set(array(await t.rpc('note.history', { id: created.id })).map(version => version.id));
    await inspect(t, page);
    await t.action('Create a real manual version through Inspector', () => page.locator('.ax-inspector-history').getByRole('button', { name: '保存当前快照', exact: true }).click());
    const versions = await t.until(() => t.rpc('note.history', { id: created.id }), value => array(value).some(version => !prior.has(version.id) && version.reason === 'Manual Snapshot'), 'Snapshot UI did not create a new durable Manual Snapshot');
    const version = array(versions).find(entry => !prior.has(entry.id) && entry.reason === 'Manual Snapshot');
    t.evidence('manual_snapshot_identity', { id: version.id, createdAt: version.createdAt, reason: version.reason, document: version.document });
    await typeLines(t, body(page), [marker(t, 'changed'), 'third appended line'], true);
    await t.saveNote(page, created.id, value => noteText(value).includes('third appended line'), 'Post-snapshot edit missing');
    const timestamp = new Date(version.createdAt * 1000).toISOString();
    const article = page.locator('.ax-inspector-version').filter({ has: page.locator('time[datetime="' + timestamp + '"]') });
    await t.until(() => article.count(), count => count === 1, 'Cannot uniquely associate the created Manual Snapshot with its reloaded actual Inspector time element');
    await t.action('Show actual version Diff', () => article.getByRole('button', { name: '对比', exact: true }).click());
    await page.locator('.ax-inspector-diff-line.is-added').first().waitFor({ state: 'visible' });
    await page.locator('.ax-inspector-diff-line.is-removed').first().waitFor({ state: 'visible' });
    t.evidence('actual_diff', await t.rpc('note.history.diff', { id: created.id, versionId: version.id }));
    await t.action('Restore the real saved version', () => article.getByRole('button', { name: '恢复', exact: true }).click());
    const restored = await t.until(() => t.rpc('note.get', { id: created.id }), value => same(value.document, before.document), 'Restore did not reinstate the exact original document');
    const retained = array(await t.rpc('note.history', { id: created.id }));
    t.assert(retained.some(value => value.reason === 'Before Restore'), 'Overwritten document lacks Before Restore recovery snapshot');
    t.evidence('restored_version', { versionId: version.id, document: restored.document });
    await t.reloadNote(created.id, originalText);
  },
};

const N10 = {
  id: 'N10', title: 'Password lock, exact wrong-password rejection, explicit close and Notes/FTS privacy',
  async run(t) {
    const page = await t.newPage(); await ensureMaster(t, page);
    const created = await t.createNote(page); const secret = marker(t, 'PRIVATE-BODY');
    await typeLines(t, created.editor, [marker(t, 'public-title'), secret]);
    await t.saveNote(page, created.id, value => noteText(value).includes(secret), 'Lock fixture body did not save');
    await t.action('Lock through the actual More Actions menu and password dialog', async () => {
      await page.getByRole('button', { name: '更多操作', exact: true }).click();
      await page.getByRole('menuitem', { name: /^锁定笔记/ }).click();
      await passwordSubmit(page, t.h.password);
    });
    await page.locator('#ax-password-form').waitFor({ state: 'hidden' });
    await page.getByRole('heading', { name: '已锁定笔记', exact: true }).waitFor({ state: 'visible' });
    let locked = await t.rpc('note.get', { id: created.id });
    t.assert(locked.isLocked === true && !JSON.stringify(locked).includes(secret), 'Locked note RPC leaked private body');
    t.assert(await page.locator('.ax-note-pane .ax-note-editor').count() === 0 && !(await page.locator('.ax-app').textContent()).includes(secret),
      'Readable note editor or private body remains in the DOM while locked');
    const search = await t.rpc('search', { query: secret, limit: 100 });
    const hits = Object.fromEntries(Object.entries(search).filter(([key]) => !['query', 'total'].includes(key)));
    t.evidence('locked_search_hits', { queryVerified: search.query === secret, total: search.total, hits });
    t.assert(search.query === secret && !JSON.stringify(hits).includes(secret) && !JSON.stringify(hits).includes(created.id), 'Locked private body remained in actual search result data');
    t.expectError({ operation: 'note.unlock', id: created.id, code: 'usage_error', message: /^Incorrect password or corrupted encrypted note$/ });
    const gate = page.locator('.ax-note-pane form.ax-note-unlock-card');
    const field = gate.getByLabel('笔记密码', { exact: true });
    await t.action('Reveal, conceal and submit one incorrect password through the inline lock screen', async () => {
      await field.fill(t.h.password + '-incorrect');
      await gate.getByRole('button', { name: '显示密码' }).click();
      t.assert(await field.getAttribute('type') === 'text', 'Reveal button did not reveal the entry');
      await gate.getByRole('button', { name: '隐藏密码' }).click();
      t.assert(await field.getAttribute('type') === 'password', 'Conceal button did not secure the entry');
      await field.press('Enter');
    });
    await gate.getByRole('alert').waitFor({ state: 'visible' });
    await t.until(() => field.evaluate(el => el.value === '' && document.activeElement === el), Boolean,
      'Incorrect password must clear the password and restore focus');
    locked = await t.rpc('note.get', { id: created.id });
    t.assert(!JSON.stringify(locked).includes(secret), 'Wrong password exposed the private body');
    await t.action('Unlock with the correct test password', async () => {
      await field.fill(t.h.password);
      await gate.getByRole('button', { name: '解锁笔记' }).click();
    });
    await gate.waitFor({ state: 'hidden' });
    await t.until(() => body(page).innerText(), value => value.includes(secret), 'Correct password did not restore the real document');
    const dialog = await settings(t, page, '笔记锁定');
    await t.action('Explicitly close all lock sessions through actual Settings control', () =>
      dialog.locator('.ax-setting-row').filter({ hasText: '立即锁定所有笔记' }).getByRole('button', { name: '锁定', exact: true }).click());
    await closeSettings(page);
    await page.getByRole('heading', { name: '已锁定笔记', exact: true }).waitFor({ state: 'visible' });
    locked = await t.rpc('note.get', { id: created.id });
    t.assert(!JSON.stringify(locked).includes(secret), 'Explicit close left a readable backend session');
    t.assert(await page.locator('.ax-note-pane .ax-note-editor').count() === 0 && !(await page.locator('.ax-app').textContent()).includes(secret),
      'Explicit close left the editor or private body in the DOM');
    const reopened = await t.newPage(); await t.navigate(reopened, 'notes', created.id);
    await reopened.getByRole('heading', { name: '已锁定笔记', exact: true }).waitFor({ state: 'visible' });
    t.result.scope = 'Password path, actual shared Rust session close, Notes body and FTS privacy. No biometric prompt or microphone; Pad/Map masks are P05.';
  },
};

const N11 = {
  id: 'N11', title: 'Genuine competing write yields CAS conflict and preserves recoverable draft',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page); const initial = marker(t, 'initial');
    await typeLines(t, created.editor, [initial]);
    const saveStart = t.result.rpc.length;
    const base = await t.saveNote(page, created.id, value => noteText(value) === initial, 'CAS fixture did not persist');
    await t.until(async () => {
      await Promise.allSettled([...t.pending]);
      return t.result.rpc.slice(saveStart).some(entry => entry.source === 'browser_UI' && entry.operation === 'note.get' &&
        entry.payload?.id === created.id && entry.updatedAt === base.updatedAt);
    }, Boolean, 'Autosave refresh must finish on the acknowledged version before starting the competing writer');
    const externalTitle = marker(t, 'external-title');
    const external = await t.rpc('note.update', { id: created.id, title: externalTitle, expectedUpdatedAt: base.updatedAt }, 'explicit_real_competing_writer_setup');
    t.evidence('competing_writer_actual_result', { title: external.title, document: external.document, updatedAt: external.updatedAt });
    t.expectError({ operation: 'note.update', id: created.id, code: 'conflict', message: /^conflict: note .* changed \(expected / });
    const draft = marker(t, 'local-draft');
    await typeLines(t, created.editor, [draft], true);
    await page.locator('.ax-draft-recovery').waitFor({ state: 'visible' });
    const stored = await t.rpc('note.get', { id: created.id });
    t.assert(stored.title === external.title && same(stored.document, external.document) && stored.updatedAt === external.updatedAt,
      'Stale UI write altered the exact document/title/token acknowledged to the competing writer');
    t.assert((await body(page).innerText()).includes(draft), 'Conflict discarded the actual local editor draft');
    await t.action('Recover the retained actual draft as a new note', () => page.locator('.ax-draft-recovery').getByRole('button', { name: '保存草稿为新笔记', exact: true }).click());
    const newId = await t.until(() => t.selected(page), id => id && id !== created.id, 'Draft recovery did not select a new real note');
    const recovered = await t.rpc('note.get', { id: newId });
    t.assert(noteText(recovered) === draft, 'Recovered new note does not contain the actual local draft');
    t.assert((await t.rpc('note.get', { id: created.id })).title === externalTitle, 'Draft recovery altered the original competing note');
    t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'note', id: newId, reason: 'UI draft recovery' });
    await t.reloadNote(newId, draft);
    t.result.scope = 'Real external RPC competing writer and stale UI autosave; no mocked conflict response. Save-as-new recovery verified.';
  },
};

const N12 = {
  id: 'N12', title: 'Actual file upload, owned bytes, document reference and fresh-context attachment card',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page);
    await typeLines(t, created.editor, [marker(t, 'attachment-owner')]);
    await t.saveNote(page, created.id, value => noteText(value).includes('attachment-owner'), 'Attachment note did not save');
    const bytes = Buffer.from(marker(t, 'file-bytes-中文') + '\n', 'utf8');
    const filename = marker(t, 'attachment') + '.txt';
    const fixture = path.join(t.h.output, filename); await fs.writeFile(fixture, bytes);
    await t.action('Use the actual editor file input with an isolated real byte file', () => page.locator('.ax-note-editor input[type=file]').setInputFiles(fixture));
    const saved = await t.until(async () => {
      try { await t.flush(page); } catch (error) {
        if (!/附件正在保存|Wait for the attachment|attachment.*saving/i.test(String(error.message))) throw error;
      }
      return t.rpc('note.get', { id: created.id });
    }, value => Boolean(segment(value, 'attachment')?.attachmentId), 'Real upload did not persist an attachment segment');
    const attachmentId = segment(saved, 'attachment').attachmentId;
    const attachment = await t.rpc('attachment.get', { id: attachmentId, includeData: true });
    t.assert(attachment.noteId === created.id && attachment.filename === filename, 'Actual attachment owner/name differs');
    t.assert(typeof attachment.dataBase64 === 'string' && sha(Buffer.from(attachment.dataBase64, 'base64')) === sha(bytes), 'Stored attachment bytes differ from actual input');
    const reopened = await t.reloadNote(created.id, 'attachment-owner');
    await reopened.locator('.ax-editor-attachment strong').filter({ hasText: filename }).waitFor({ state: 'visible' });
    t.evidence('attachment_bytes', { id: attachmentId, filename, byteLength: bytes.length, sha256: sha(bytes) });
    t.result.scope = 'Actual browser file input, import, document linkage, byte integrity and reload card; microphone recording is excluded.';
  },
};

const N13 = {
  id: 'N13', title: 'In-note Find and Replace navigates matches, retains its query and persists actual replacements',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page);
    await typeLines(t, created.editor, ['Anchor first', 'anchor second', 'ANCHOR third']);
    const find = page.getByRole('search', { name: '查找与替换', exact: true });
    const query = find.getByRole('textbox', { name: '查找内容', exact: true });
    const active = created.editor.locator('.ax-editor-find-match.is-current');
    await t.action('Open Find with the actual editor shortcut and navigate the real highlights', async () => {
      await created.editor.press('ControlOrMeta+f');
      await query.fill('Anchor');
      await find.getByText('第 1 / 3 项', { exact: true }).waitFor();
      await find.getByRole('button', { name: '上一个匹配项', exact: true }).click();
      await t.until(() => active.first().textContent(), value => value === 'ANCHOR', 'Previous did not wrap to the last match');
      await find.getByRole('button', { name: '下一个匹配项', exact: true }).click();
      await t.until(() => active.first().textContent(), value => value === 'Anchor', 'Next did not wrap to the first match');
      await query.press('Escape');
      await find.waitFor({ state: 'hidden' });
      t.assert(await active.count() === 0, 'Closing Find retained active highlights');
      await created.editor.press('ControlOrMeta+f');
      t.assert(await query.inputValue() === 'Anchor', 'Reopening Find lost its current query');
    });
    await t.action('Expand Replace and apply the replacement to all three stored matches', async () => {
      await find.getByRole('button', { name: '展开/收起替换', exact: true }).click();
      const replace = find.getByRole('textbox', { name: '替换内容', exact: true });
      await replace.fill('Anchor+');
      await replace.press('Enter'); await replace.press('Enter');
      await t.saveNote(page, created.id, n => noteText(n) === 'Anchor+ first\nAnchor+ second\nANCHOR third', 'Replace kept targeting its own replacement');
      await replace.fill('Changed');
      await find.getByRole('button', { name: '全部替换', exact: true }).click();
      await find.getByText('0 项匹配', { exact: true }).waitFor();
      await find.getByRole('button', { name: '完成', exact: true }).click();
    });
    const expected = 'Changed+ first\nChanged+ second\nChanged third';
    await t.saveNote(page, created.id, value => noteText(value) === expected, 'Replacement did not persist all three changed paragraphs');
    await created.editor.press('ControlOrMeta+z');
    await t.saveNote(page, created.id, n => noteText(n) === 'Anchor+ first\nAnchor+ second\nANCHOR third', 'Undo All also undid earlier replacements');
    await created.editor.press('ControlOrMeta+Shift+z');
    await t.saveNote(page, created.id, n => noteText(n) === expected, 'Redo All missed a match');
    await t.reloadNote(created.id, expected);
  },
};

const N14 = {
  id: 'N14', title: 'Aa is anchored to the toolbar and applies paragraph, alignment, indent and color controls',
  async run(t) {
    const page = await t.newPage(); const created = await t.createNote(page);
    const content = marker(t, 'formatted');
    await typeLines(t, created.editor, [content]);
    await t.saveNote(page, created.id, value => noteText(value) === content, 'Typography fixture did not persist');
    await created.editor.press('ControlOrMeta+A');
    const trigger = page.getByRole('button', { name: '文本样式与颜色 (Aa)', exact: true });
    const panel = page.getByRole('dialog', { name: '文本格式', exact: true });
    const button = name => panel.getByRole('button', { name, exact: true });
    await t.action('Open Aa from the real toolbar and exercise each List command', async () => {
      await t.clickVisibleCenter(page, trigger);
      await panel.waitFor();
      const bounds = await t.until(() => panel.boundingBox(), rect => rect && Math.abs(rect.width - 396) < 0.1, 'Aa panel did not reach native logical width');
      const anchor = await trigger.boundingBox();
      t.assert(bounds.y >= anchor.y + anchor.height && bounds.y - anchor.y - anchor.height < 14
        && anchor.x + anchor.width / 2 > bounds.x && anchor.x + anchor.width / 2 < bounds.x + bounds.width,
      'Aa panel is not attached to the toolbar control');
      for (const [name, style] of [['项目符号列表', 'bulletList'], ['短划线列表', 'dashedList'], ['编号列表', 'numberedList'], ['引用块', 'blockQuote'], ['清单', 'checklist']]) {
        await t.clickVisibleCenter(page, button(name));
        await created.editor.locator('[data-style="' + style + '"]').waitFor();
        t.assert(await button(name).getAttribute('aria-pressed') === 'true', 'Aa did not mark the active ' + name + ' button');
      }
    });
    await t.action('Use real Aa indent, alignment, highlight and color controls', async () => {
      for (const name of ['增加缩进', '增加缩进', '减少缩进', '居中对齐', '绯红', '紫色', '自定义文字颜色']) {
        await t.clickVisibleCenter(page, button(name));
      }
      const hex = page.getByRole('textbox', { name: 'Hex color', exact: true });
      await hex.waitFor();
      t.assert((await hex.inputValue()).toUpperCase() === '#DC2626', 'Custom text picker lost the selected red');
      await hex.press('Enter');
      await hex.waitFor({ state: 'hidden' });
      await t.clickVisibleCenter(page, trigger);
      await panel.waitFor({ state: 'hidden' });
    });
    const saved = await t.saveNote(page, created.id, value => paragraphs(value).some(p => p.style === 'checklist' &&
      p.indentLevel === 1 && p.alignment === 'center' && (p.runs ?? []).some(r => r.text === content && r.highlight === 'purple' && r.textColorHex?.toUpperCase() === '#DC2626')),
    'Aa commands did not persist the selected paragraph and text attributes');
    t.evidence('persisted_typography', paragraphs(saved));
  },
};

const N15 = {
  id: 'N15', title: 'Zoom keys resize selected runs independently and stop at 100% when crossing the workspace scale',
  async run(t) {
    await t.rpc('settings.update', { zoomScale: 0.95 }, 'explicit_isolated_test_setup');
    const page = await t.newPage(); const created = await t.createNote(page);
    const content = 'Alpha beta';
    const sizeRuns = value => runs(value).filter(run => run.text).map(run => [run.text, run.fontSizeDelta ?? 0, run.isBold === true]);
    const workspaceZoom = async () => (await t.rpc('settings.get')).zoomScale;
    await t.until(workspaceZoom, value => value === .95, 'Initial workspace zoom differs');
    await typeLines(t, created.editor, [content]);
    const selectAll = () => created.editor.press('ControlOrMeta+A');
    await t.action('Resize only the selected word using the actual shifted Zoom In shortcut', async () => {
      const point = await created.editor.evaluate(element => {
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          const start = node.textContent?.indexOf('Alpha') ?? -1;
          if (start < 0) continue;
          const range = document.createRange(); range.setStart(node, start); range.setEnd(node, start + 5);
          const rect = range.getBoundingClientRect();
          return { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 };
        }
        throw new Error('First word has no painted hit area');
      });
      await page.mouse.dblclick(point.x, point.y);
      await t.until(() => page.evaluate(() => window.getSelection()?.toString()), value => value === 'Alpha', 'The first word was not selected');
      await created.editor.press('ControlOrMeta+B');
      await created.editor.press('ControlOrMeta+Shift+Equal');
    });
    await t.saveNote(page, created.id, value => same(sizeRuns(value), [['Alpha', 2, true], [' beta', 0, false]]),
      'Zoom In did not preserve the unselected run and selected word formatting');
    t.assert(await workspaceZoom() === .95, 'Selected text resized the workspace');
    await t.action('Enlarge mixed sizes by one step per run and shrink them independently', async () => {
      await selectAll();
      await created.editor.press('ControlOrMeta+Equal');
      await t.saveNote(page, created.id, value => same(sizeRuns(value), [['Alpha', 4, true], [' beta', 2, false]]),
        'Mixed font sizes did not retain their relative difference');
      await selectAll();
      await created.editor.press('ControlOrMeta+Minus');
      await t.saveNote(page, created.id, value => same(sizeRuns(value), [['Alpha', 2, true], [' beta', 0, false]]),
        'Zoom Out did not shrink each selected run independently');
    });
    await t.action('Reset custom sizes in the selection, then use empty-selection workspace zoom', async () => {
      await selectAll();
      await created.editor.press('ControlOrMeta+0');
      await t.saveNote(page, created.id, value => same(sizeRuns(value), [['Alpha', 0, true], [' beta', 0, false]]),
        'Actual Size did not reset the selected custom size');
      t.assert(await workspaceZoom() === .95, 'Resetting a custom selection also reset the workspace');
      await created.editor.press('ArrowRight');
      await created.editor.press('ControlOrMeta+Equal');
      await t.until(workspaceZoom, value => value === 1, 'Zoom In skipped 100% when crossing from below');
      await created.editor.press('ControlOrMeta+Equal');
      await t.until(workspaceZoom, value => value === 1.1, 'Zoom In did not continue after stopping at 100%');
    });
    await t.rpc('settings.update', { zoomScale: 1.05 }, 'explicit_isolated_test_setup');
    const fresh = await t.reloadNote(created.id, content);
    const editor = body(fresh);
    await t.until(() => editor.evaluate(element => getComputedStyle(element).getPropertyValue('--ax-editor-zoom').trim()), value => value === '1.05',
      'Fresh context did not load the above-100% setting');
    await t.action('Stop at Actual Size when zooming down, then reset from standard selection', async () => {
      await editor.click();
      await editor.press('ControlOrMeta+Minus');
      await t.until(workspaceZoom, value => value === 1, 'Zoom Out skipped 100% when crossing from above');
      await editor.press('ControlOrMeta+Minus');
      await t.until(workspaceZoom, value => value === .9, 'Zoom Out did not continue after stopping at 100%');
      await editor.press('ControlOrMeta+A');
      await editor.press('ControlOrMeta+0');
      await t.until(workspaceZoom, value => value === 1, 'Default-sized selection did not fall through to workspace reset');
    });
  },
};

const N16 = {
  id: 'N16', title: 'Composition commits exactly once and leaves the caret before the suffix',
  async run(t) {
    const page = await t.newPage();
    const { id, editor } = await t.createNote(page);
    await editor.click();
    await editor.pressSequentially('AB');
    await editor.press('ArrowLeft');
    await t.saveNote(page, id, n => noteText(n) === 'AB', 'Initial text did not persist');
    if (t.engine === 'chromium') {
      const cdp = await page.context().newCDPSession(page);
      try {
        for (const text of ['z', 'zh', 'zhong', '中文']) {
          await cdp.send('Input.imeSetComposition', { text, selectionStart: text.length, selectionEnd: text.length });
        }
        await t.until(() => editor.innerText(), value => value === 'A中文B', 'The live composition moved the insertion point');
        await page.waitForTimeout(950);
        t.assert(noteText(await t.rpc('note.get', { id })) === 'AB', 'Uncommitted text reached storage');
        await cdp.send('Input.insertText', { text: '中文' });
      } finally { await cdp.detach(); }
      t.result.scope = 'Chromium composition via DevTools. No OS input method or candidate panel.';
    } else {
      await page.keyboard.insertText('中文');
      t.result.scope = 'WebKit text insertion at a nonterminal caret. No simulated OS IME claim.';
    }
    await editor.pressSequentially('x');
    await t.saveNote(page, id, n => noteText(n) === 'A中文xB', 'Composition lost or duplicated text, or displaced the caret');
    await t.reloadNote(id, 'A中文xB');
  },
};

const N17 = {
  id: 'N17', title: 'HTML paste preserves emphasis, undo boundaries and persisted inline styles',
  async run(t) {
    const page = await t.newPage();
    const { id, editor } = await t.createNote(page);
    await editor.click();
    await editor.pressSequentially('prefix');
    await t.saveNote(page, id, n => noteText(n) === 'prefix', 'Failed to save prefix');
    await editor.evaluate(node => {
      const data = new DataTransfer();
      data.setData('text/plain', '富文本格式');
      data.setData('text/html', '<p><strong>富文本</strong><em>格式</em></p>');
      node.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
    });
    const intact = n => noteText(n) === 'prefix富文本格式' &&
      runs(n).some(r => r.text === '富文本' && r.isBold) && runs(n).some(r => r.text === '格式' && r.isItalic);
    await t.saveNote(page, id, intact, 'HTML text or emphasis was lost');
    await editor.press('ControlOrMeta+z');
    await t.saveNote(page, id, n => noteText(n) === 'prefix', 'Undoing paste also removed earlier typing');
    await editor.press('ControlOrMeta+Shift+z');
    await t.saveNote(page, id, intact, 'Redo lost the original emphasis');
    const fresh = await t.reloadNote(id, 'prefix富文本格式');
    t.assert(await body(fresh).innerText() === 'prefix富文本格式', 'Pasted text changed after reload');
    t.result.scope = 'DataTransfer HTML and plain text through the browser paste handler, without changing the system clipboard.';
  },
};

const N18 = {
  id: 'N18', title: 'Multiline rich paste joins the exact caret edges and moving a line preserves its selection',
  async run(t) {
    const page = await t.newPage(), { id, editor } = await t.createNote(page);
    await typeLines(t, editor, ['AB']);
    await t.action('Replace freshly typed text and undo only that replacement', async () => {
      await editor.press('ControlOrMeta+a'); await editor.pressSequentially('replacement');
      await editor.press('ControlOrMeta+z');
      await t.saveNote(page, id, n => noteText(n) === 'AB', 'Undoing a replacement erased the original typing');
      await t.until(() => page.evaluate(() => getSelection()?.toString().trim()), v => v === 'AB', 'Undo did not restore the selection');
      await editor.press('ArrowRight');
    });
    await editor.press('ArrowLeft');
    await t.until(() => page.evaluate(() => getSelection()?.focusOffset), v => v === 1, 'Caret missed the middle of AB');
    await t.action('Paste two formatted paragraphs and continue typing before the original suffix', async () => {
      // Deliver the paste shortcut's modifier keydown to synchronize the editor selection.
      const modifier = await mod(page);
      await page.keyboard.down(modifier);
      await editor.evaluate(node => {
        const data = new DataTransfer();
        data.setData('text/plain', 'first\nsecond');
        data.setData('text/html', '<p><strong>first</strong></p><p><em>second</em></p>');
        node.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
      });
      await page.keyboard.up(modifier);
      await editor.pressSequentially('!');
    });
    const pasted = n => noteText(n) === 'Afirst\nsecond!B' && runs(n).some(r => r.text === 'first' && r.isBold)
      && runs(n).some(r => r.text.startsWith('second') && r.isItalic);
    await t.saveNote(page, id, pasted, 'Rich paste broke the original paragraph edges, caret or marks');
    await editor.press('Shift+ArrowLeft');
    await editor.press('ControlOrMeta+Alt+ArrowUp');
    await t.until(() => page.evaluate(() => getSelection()?.toString()), v => v === '!', 'Moving a line lost its selection');
    await t.saveNote(page, id, n => noteText(n) === 'second!B\nAfirst', 'Move Up lost content');
    await editor.press('ControlOrMeta+z');
    await t.saveNote(page, id, pasted, 'Undoing Move Up also removed recent typing');
    await t.reloadNote(id, 'Afirst\nsecond!B');
  },
};

const N19 = {
  id: 'N19', title: 'Continuous typing, repeated deletion and changing marks at a caret undo separately',
  async run(t) {
    const page = await t.newPage(), { id, editor } = await t.createNote(page);
    await editor.click();
    await page.keyboard.type('Alpha');
    await editor.press('Backspace');
    await editor.press('Backspace');
    await page.keyboard.type('ine');
    const step = async (shortcut, expected) => {
      await editor.press(shortcut);
      return t.saveNote(page, id, n => noteText(n) === expected, `Expected ${expected} after ${shortcut}`);
    };
    await step('ControlOrMeta+z', 'Alp');
    await step('ControlOrMeta+z', 'Alpha');
    await step('ControlOrMeta+Shift+z', 'Alp');
    await step('ControlOrMeta+Shift+z', 'Alpine');
    await editor.press('ArrowRight');
    await page.keyboard.type(' plain');
    await editor.press('ControlOrMeta+b');
    await page.keyboard.type('bold');
    await step('ControlOrMeta+z', 'Alpine plain');
    const restored = await step('ControlOrMeta+Shift+z', 'Alpine plainbold');
    t.assert(runs(restored).some(r => r.text === 'bold' && r.isBold), 'Redo changed the bold run');
  },
};

export const noteCases = [N01, N02, N03, N04, N05, N06, N07, N08, N09, N10, N11, N12, N13, N14, N15, N16, N17, N18, N19];
