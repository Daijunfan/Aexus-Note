import * as fs from 'node:fs/promises';
import path from 'node:path';
import { array, noteText, same, sha } from './runtime.mjs';
import { ensureMaster, passwordSubmit } from './notes.mjs';
import { canvas, newPad, reloadPad, frameFor, padReady, codePanel, applyDSL, xmlFacts, vertices, edges, download } from './pad-helpers.mjs';

function source(t, label = 'Alpha') {
  return 'aexus-canvas v1\nkind: diagram\ntitle: "' + t.prefix + '"\ndirection: LR\n\npage auditPage "Audit Page" {\n' +
    '  node auditA "' + label + '" [x:80, y:100, w:160, h:64, shape:roundedRect, fill:#E5F0DB]\n' +
    '  node auditB "Beta" [x:340, y:100, w:160, h:64, shape:roundedRect]\n' +
    '  edge auditA -> auditB : "actual edge" [id:auditEdge]\n}\n';
}
async function addShape(t, page, kind = '圆角卡片') {
  const toolbar = page.getByRole('toolbar', { name: '画布工具', exact: true });
  const primary = toolbar.getByRole('button', { name: kind, exact: true });
  if (await primary.isVisible()) {
    await t.action('Insert actual offline Draw.io ' + kind + ' through the visible primary toolbar', () => primary.click());
    return;
  }
  // In the DSL split layout, PadToolbar collapses shapes into its real portal menu.
  await t.action('Insert actual offline Draw.io ' + kind + ' through the compact Insert Shape menu', async () => {
    await toolbar.getByRole('button', { name: '插入形状', exact: true }).click();
    const menu = page.getByRole('menu', { name: '插入形状', exact: true });
    await menu.getByRole('menuitem', { name: kind, exact: true }).click();
  });
}
async function point(p, name) {
  const label = (await frameFor(p)).locator('.geDiagramContainer').getByText(name, { exact: true }).first();
  await label.waitFor({ state: 'visible' });
  const b = await label.boundingBox();
  return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
}
async function drag(p, name, target) {
  const origin = await point(p, name);
  await p.mouse.move(origin.x, origin.y);
  await p.mouse.down();
  try { await p.mouse.move(target.x, target.y, { steps: 18 }); }
  finally { await p.mouse.up(); }
}
export const padCases = [
  { id: 'P01', title: 'Blank Pad quick start, real Draw.io insert, XML snapshot and DSL projection', async run(t) {
    const { page, id, value } = await newPad(t);
    const guide = page.locator('.pad-blank-guide');
    await guide.getByText('拖入笔记，或添加形状', { exact: true }).waitFor();
    await t.action('Insert a real rounded card using the blank canvas guide', () => guide.getByRole('button', { name: '添加形状', exact: true }).click());
    await guide.waitFor({ state: 'hidden' });
    await t.flush(page);
    const saved = await t.until(() => canvas(t, id), value => value.nodeCount === 1 && value.updatedAt > 0, 'Actual shape insert did not persist one node');
    const facts = await xmlFacts(page, saved.xmlContent), nodes = vertices(facts);
    t.assert(nodes.length === 1 && facts.length === saved.pageCount && edges(facts).length === saved.edgeCount, 'Independent XML shape/page/edge counts differ from stored metadata');
    t.assert(/(?:^|;)arcSize=16;/.test(nodes[0].style), 'The blank canvas guide did not insert the rounded card preset');
    const geometry = nodes[0].geometry;
    t.assert(geometry && Number.isFinite(Number(geometry.x)) && Number.isFinite(Number(geometry.y)) &&
      Number(geometry.width) > 0 && Number(geometry.height) > 0, 'Actual shape geometry did not persist');
    const editor = await codePanel(t, page);
    const code = await editor.inputValue();
    t.assert((code.match(/^\s*node\s/gm) ?? []).length === 1, 'Actual Canvas insertion did not project one DSL node');
    const fresh = await reloadPad(t, id), freshCode = await codePanel(t, fresh);
    t.assert(!await fresh.locator('.pad-blank-guide').isVisible(), 'The blank canvas guide reappeared after loading a nonempty Pad');
    t.assert((await freshCode.inputValue()).includes(nodes[0].id), 'Fresh actual DSL pane lost persisted cell identity');
    t.evidence('offline_canvas_snapshot', { beforeUpdatedAt: value.updatedAt, saved, independentXML: facts, actualDSL: code });
    t.result.scope = 'Actual offline iframe interaction and persistence; no native graphics FPS or pixel equivalence claim.';
  }},
  { id: 'P02', title: 'Actual DSL edits apply to offline canvas and reload XML', async run(t) {
    const { page, id } = await newPad(t);
    await applyDSL(t, page, source(t, 'Alpha before'));
    let saved = await t.until(() => canvas(t, id), value => value.xmlContent.includes('Alpha before') && value.nodeCount === 2 && value.edgeCount === 1,
      'Actual DSL apply did not persist two-node canvas');
    let frame = await frameFor(page); await frame.getByText('Alpha before', { exact: true }).first().waitFor();
    const editor = page.getByRole('textbox', { name: '画布 DSL 代码', exact: true });
    // The reference codec resolves a non-empty styleRaw before the shorthand fill.
    // Edit only auditA and keep the projected fill and its raw Draw.io style consistent.
    const alphaLine = text => text.split(/\r?\n/).find(line => /^\s*node\s+auditA\s/.test(line)) ?? '';
    const projected = await t.until(() => editor.inputValue(), text => {
      const line = alphaLine(text);
      return line.includes('Alpha before') && /\bfill:\s*#E5F0DB\b/i.test(line) && /\bfillColor=#E5F0DB;/i.test(line);
    }, 'Actual Draw.io projection did not return auditA with its initial fill and raw style');
    const originalLine = alphaLine(projected);
    const editedLine = originalLine.replace('Alpha before', 'Alpha after 中文')
      .replace(/\bfill:\s*#E5F0DB\b/i, 'fill:#FFD6E0').replace(/\bfillColor=#E5F0DB;/i, 'fillColor=#FFD6E0;');
    t.assert(editedLine.includes('Alpha after 中文') && editedLine.includes('fill:#FFD6E0') &&
      editedLine.includes('fillColor=#FFD6E0;'), 'Test did not edit both projected forms of the auditA fill');
    const changed = projected.replace(originalLine, () => editedLine);
    const beforeFacts = await xmlFacts(page, saved.xmlContent);
    const beforeBeta = vertices(beforeFacts).find(value => value.id === 'auditB');
    await applyDSL(t, page, changed);
    saved = await t.until(() => canvas(t, id), value => value.xmlContent.includes('Alpha after 中文'), 'Edited DSL label did not persist');
    const facts = await xmlFacts(page, saved.xmlContent), first = vertices(facts).find(value => value.id === 'auditA');
    t.assert(first && first.value.includes('Alpha after 中文') && first.style.toLowerCase().includes('fillcolor=#ffd6e0'), 'Actual DSL label/style changes are absent from independent XML parse');
    const beta = vertices(facts).find(value => value.id === 'auditB');
    const fill = node => node?.style.match(/(?:^|;)fillColor=([^;]+)/i)?.[1]?.toLowerCase();
    t.assert(vertices(facts).length === 2 && edges(facts).length === 1 && edges(facts)[0].source === 'auditA' &&
      edges(facts)[0].target === 'auditB' && beta?.value === 'Beta' && fill(beforeBeta) && fill(beta) === fill(beforeBeta),
      'Changing one DSL node altered the other node or its edge endpoints');
    frame = await frameFor(page); await frame.getByText('Alpha after 中文', { exact: true }).first().waitFor();
    const fresh = await reloadPad(t, id); const freshEditor = await codePanel(t, fresh);
    const reloadedLine = alphaLine(await freshEditor.inputValue());
    t.assert(reloadedLine.includes('Alpha after 中文') && /\bfill:\s*#FFD6E0\b/i.test(reloadedLine) &&
      /\bfillColor=#FFD6E0;/i.test(reloadedLine), 'Fresh real DSL projection lost the applied label or fill');
    t.evidence('DSL_applied_snapshot', { saved, independentXML: facts, originalLine, editedLine, reloadedLine });
  }},
  { id: 'P03', title: 'Invalid DSL cannot apply; dirty draft warns about actual canvas changes', async run(t) {
    const { page, id } = await newPad(t);
    await applyDSL(t, page, source(t)); await t.flush(page);
    const before = await t.until(() => canvas(t, id), value => value.nodeCount === 2, 'Valid DSL prerequisite did not persist');
    const editor = await codePanel(t, page);
    // The first save completes before the iframe finishes mounting the applied graph.
    const valid = await t.until(() => editor.inputValue(), s => s.includes('style:') && s.includes('Alpha'),
      'The applied source never returned from the XML projection');
    await t.action('Type genuinely invalid DSL into actual source editor', async () => {
      const invalid = 'aexus-canvas v1\nkind: diagram\npage broken "Broken" {\n  node n "unterminated';
      await editor.fill(invalid);
      t.assert(await editor.inputValue() === invalid, 'The editor lost the invalid text before validation');
    });
    await page.locator('.pad-code-diagnostics button.error').first().waitFor();
    const diagnostics = await page.locator('.pad-code-diagnostics').innerText();
    t.assert(/\d+:\d+/.test(diagnostics), 'Actual invalid DSL diagnostics lack line and column');
    t.assert(await page.getByRole('button', { name: '应用到画布', exact: true }).isDisabled(), 'Invalid source left actual Apply button enabled');
    const unchanged = await canvas(t, id);
    t.assert(unchanged.xmlContent === before.xmlContent && unchanged.updatedAt === before.updatedAt, 'Invalid DSL mutated persistent canvas');
    const dirty = valid + '\n// ' + t.prefix + '-unapplied\n';
    await t.action('Leave real valid but unapplied DSL draft and change the actual canvas', async () => {
      await editor.fill(dirty); await addShape(t, page, '圆形');
    });
    const newer = await t.until(() => canvas(t, id), value => value.nodeCount === 3, 'Actual canvas insertion while DSL dirty did not persist');
    await page.locator('.pad-code-update').getByText('画布有新更改', { exact: true }).waitFor();
    t.assert(await editor.inputValue() === dirty, 'Canvas change silently overwrote unapplied source draft');
    await t.action('Explicitly refresh actual source pane from the new canvas', () =>
      page.locator('.pad-code-update').getByRole('button', { name: '刷新', exact: true }).click());
    const refreshed = await t.until(() => editor.inputValue(), text => !text.includes(t.prefix + '-unapplied') &&
      (text.match(/^\s*node\s/gm) ?? []).length === 3, 'Explicit source refresh failed to project new canvas');
    const fresh = await reloadPad(t, id); const freshEditor = await codePanel(t, fresh);
    t.assert((await freshEditor.inputValue()).includes('Alpha'), 'Fresh context lost prior valid canvas while invalid draft was blocked');
    t.evidence('invalid_and_dirty_source', { diagnostics, untouchedToken: before.updatedAt, newerToken: newer.updatedAt, refreshed });
  }},
  { id: 'P04', title: 'Actual own-file Draw.io import and real XML/SVG downloads', async run(t) {
    const { page } = await newPad(t);
    const title = t.prefix + '-own-file';
    const xml = '<mxfile host="manager-own-fixture"><diagram id="audit-import-page" name="Import Page"><mxGraphModel><root>' +
      '<mxCell id="0"/><mxCell id="1" parent="0"/>' +
      '<mxCell id="import-a" value="Import Alpha" vertex="1" parent="1" style="rounded=1;fillColor=#E5F0DB;"><mxGeometry x="80" y="80" width="160" height="64" as="geometry"/></mxCell>' +
      '<mxCell id="import-b" value="Import Beta" vertex="1" parent="1" style="rounded=1;"><mxGeometry x="360" y="80" width="160" height="64" as="geometry"/></mxCell>' +
      '<mxCell id="import-edge" value="XML edge" edge="1" parent="1" source="import-a" target="import-b"><mxGeometry relative="1" as="geometry"/></mxCell>' +
      '</root></mxGraphModel></diagram></mxfile>';
    const directory = path.join(t.h.output, 'fixtures'); await fs.mkdir(directory, { recursive: true });
    const ownPath = path.join(directory, title + '.drawio'); await fs.writeFile(ownPath, xml);
    const before = new Set(array(await t.rpc('canvas.list')).map(value => value.id));
    await t.action('Set actual hidden canvas file input to a synthesized Manager-owned file', () =>
      page.getByLabel('导入画布文件', { exact: true }).setInputFiles(ownPath));
    const id = await t.until(() => t.selected(page), value => typeof value === 'string' && !before.has(value), 'Real import did not create/select a new canvas');
    let saved = await canvas(t, id); await padReady(t, page, title);
    const expected = await xmlFacts(page, xml), imported = await xmlFacts(page, saved.xmlContent);
    t.assert(same(vertices(imported).map(value => value.id).sort(), vertices(expected).map(value => value.id).sort()) &&
      edges(imported)[0]?.source === 'import-a' && edges(imported)[0]?.target === 'import-b', 'Real import lost XML identities or edge endpoints');
    const exported = await download(t, page, '.drawio', async () => {
      await page.getByRole('button', { name: '更多节点流图操作', exact: true }).click();
      await page.getByRole('menuitem', { name: '节点流图 (.drawio)…', exact: true }).click();
    });
    const facts = await xmlFacts(page, exported);
    t.assert(vertices(facts).length === 2 && edges(facts).length === 1 && vertices(facts).some(value => value.value.includes('Import Alpha')),
      'Actual exported XML does not contain imported graph');
    const svg = await download(t, page, 'SVG', async () => {
      await page.getByRole('button', { name: '更多节点流图操作', exact: true }).click();
      await page.getByRole('menuitem', { name: 'SVG…', exact: true }).click();
    });
    const svgFacts = await page.evaluate(source => {
      const doc = new DOMParser().parseFromString(source, 'image/svg+xml');
      return { valid: !doc.querySelector('parsererror') && doc.documentElement.localName === 'svg', labels: doc.documentElement.textContent,
        elements: doc.querySelectorAll('path,rect,ellipse,text,foreignObject').length };
    }, svg);
    t.assert(svgFacts.valid && svgFacts.elements > 0 && svg.includes('Import Alpha'), 'Actual SVG download is empty/invalid or lacks imported node content');
    saved = await canvas(t, id); const fresh = await reloadPad(t, id);
    await (await frameFor(fresh)).getByText('Import Alpha', { exact: true }).first().waitFor();
    t.evidence('own_file_import_export', { path: ownPath, inputSha256: sha(xml), canvasId: id, imported, exported: facts, svgFacts, updatedAt: saved.updatedAt });
  }},
  { id: 'P05', title: 'Actual node binding, split-note edit, locked privacy and non-destructive unbind', async run(t) {
    const note = await t.rpc('note.create', { title: t.prefix + '-public-title', text: t.prefix + '-public-title\nInitial bound note body' }, 'prerequisite_note_for_real_binding_UI');
    const { page, id } = await newPad(t); await ensureMaster(t, page);
    await addShape(t, page); await t.flush(page);
    await t.action('Bind the selected real Draw.io node through the existing Notes picker', async () => {
      await page.locator('.pad-binding-pill').getByRole('button', { name: '绑定笔记', exact: true }).click();
      await page.getByRole('textbox', { name: '搜索笔记', exact: true }).fill(note.title);
      await page.locator('.pad-picker-list').getByRole('button', { name: note.title, exact: true }).click();
    });
    const bindings = await t.until(() => t.rpc('canvas.binding.list', { diagramId: id }), values => array(values).some(value => value.noteId === note.id), 'Actual node binding did not persist');
    await page.getByRole('button', { name: '停靠到右侧分屏', exact: true }).click();
    const secret = t.prefix + '-PRIVATE-SPLIT-BODY';
    const editor = page.locator('.pad-split-pane .ax-editor-prosemirror').first();
    await t.action('Edit the genuine bound Note inside actual Pad split pane', async () => {
      await editor.click(); await editor.press('ControlOrMeta+A'); await editor.press('ArrowRight');
      await editor.press('Enter'); await editor.pressSequentially(secret);
    });
    await t.flush(page);
    await t.until(() => t.rpc('note.get', { id: note.id }), value => noteText(value).includes(secret), 'Actual Pad split note edit did not persist');
    const inspectorButton = page.locator('.ax-toolbar').getByRole('button', { name: /^切换右侧检查器/ });
    await t.action('Use the main toolbar and Inspector shortcut to close and reopen the Pad split', async () => {
      t.assert(await inspectorButton.getAttribute('aria-pressed') === 'true', 'Main toolbar did not reflect the open Pad split');
      await inspectorButton.click();
      await editor.waitFor({ state: 'hidden' });
      await page.keyboard.press('ControlOrMeta+Alt+I');
      await editor.filter({ hasText: secret }).waitFor();
      t.assert(await inspectorButton.getAttribute('aria-pressed') === 'true', 'Main toolbar did not follow the reopened Pad split');
    });
    const origin = array(bindings).find(value => value.noteId === note.id);
    const openNote = () => page.locator('.pad-split-pane').getByRole('button', { name: '在 Notes 中打开', exact: true }).click();
    const returnBar = page.locator('.ax-note-flow-return');
    await t.action('Open the bound note in Notes and return to the original shape', async () => {
      await openNote();
      await t.until(() => t.selected(page), value => value === note.id, 'Split Notes button opened the wrong note');
      await returnBar.getByRole('button', { name: /^返回「节点流图/ }).click();
      await page.locator('.ax-app[data-section="pad"]').waitFor();
      await t.until(() => page.getByRole('toolbar', { name: '画布工具', exact: true }).getByRole('button', { name: '选择', exact: true }).isEnabled(),
        Boolean, 'Pad selection tool did not become ready after returning to the split layout');
      const frame = await frameFor(page);
      await t.until(() => frame.evaluate(() => {
        const bridge = window.AexusDrawioBridge;
        return bridge.ui.editor.graph.getSelectionCell()?.id;
      }), cell => cell === origin.cellId, 'Return did not select the original Draw.io shape');
      const target = await page.evaluate(async () => {
        const state = (await import('/src/store/index.ts')).useWorkspaceStore.getState();
        return state.activeTarget;
      });
      t.assert(target.id === id && target.pageId === origin.pageId && target.subId === origin.cellId, 'Return lost the original Pad, page, or cell');
      t.evidence('node_flow_return_target', { expected: { diagramId: id, pageId: origin.pageId, cellId: origin.cellId }, actual: target });
      await openNote();
      await returnBar.getByRole('button', { name: '隐藏返回栏', exact: true }).click();
      await returnBar.waitFor({ state: 'hidden' });
    });
    await t.navigate(page, 'pad', id);
    await editor.filter({ hasText: secret }).waitFor();
    await t.action('Lock the exact linked note through the Pad toolbar More Actions', async () => {
      await page.locator('.ax-toolbar').getByRole('button', { name: '更多操作', exact: true }).click();
      await page.getByRole('menuitem', { name: /^锁定笔记/ }).click();
      await passwordSubmit(page, t.h.password);
    });
    await t.until(() => t.rpc('note.get', { id: note.id }), value => value.isLocked && !value.document,
      'Pad toolbar did not lock the exact linked note');
    const fresh = await reloadPad(t, id), frame = await frameFor(fresh);
    const matches = array(bindings).filter(value => value.noteId === note.id);
    const binding = matches[0];
    t.assert(matches.length === 1 && binding.pageId && binding.cellId, 'Expected exactly one identified page/cell for the bound note');
    const protectedCanvas = await canvas(t, id);
    const projected = (await xmlFacts(fresh, protectedCanvas.xmlContent)).find(value => value.id === binding.pageId)
      ?.vertices.find(value => value.id === binding.cellId);
    // The XML attribute contains escaped HTML. DOMParser decodes it once, while the binding list exposes plain text.
    const lockedBindings = array(await t.rpc('canvas.binding.list', { diagramId: id }))
      .filter(value => value.pageId === binding.pageId && value.cellId === binding.cellId);
    t.assert(lockedBindings.length === 1 && lockedBindings[0].noteId === note.id && lockedBindings[0].cellLabel === 'Locked Note',
      'Locked binding must preserve the original page, cell and note IDs with a plain-text mask');
    t.assert(projected?.wrapper?.aexusNoteId?.toUpperCase() === note.id.toUpperCase() && projected.value === '<b>Locked Note</b>',
      'Protected XML must preserve the bound cell and contain only the bold Locked Note label');
    t.assert(!protectedCanvas.xmlContent.includes(note.title) && !protectedCanvas.xmlContent.includes(secret),
      'Protected Draw.io XML leaked the old title or private body outside the masked label');
    await t.action('Click the rendered locked Draw.io vertex identified by the original binding', async () => {
      // Read only the bound shape's actual hit area. Click it with the mouse, then inspect the resulting selection.
      const shape = await frame.evaluateHandle(cellId => {
        const graph = window.AexusDrawioBridge.ui.editor.graph;
        const cell = graph.getModel().getCell(cellId);
        return cell && graph.view.getState(cell)?.shape?.node;
      }, binding.cellId);
      try {
        const bounds = await shape.asElement()?.boundingBox();
        t.assert(bounds?.width > 0 && bounds.height > 0, 'Bound Draw.io vertex has no rendered hit area');
        await fresh.mouse.click(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
      } finally { await shape.dispose(); }
      const pill = fresh.locator('.pad-binding-label');
      await pill.waitFor();
      const selected = await frame.evaluate(() => {
        const bridge = window.AexusDrawioBridge, cell = bridge.ui.editor.graph.getSelectionCell();
        return { diagramId: bridge.diagramId, cellId: cell?.id, noteId: cell?.value?.getAttribute?.('aexusNoteId') };
      });
      t.assert(selected.diagramId === id && selected.cellId === binding.cellId && selected.noteId?.toUpperCase() === note.id.toUpperCase(),
        'Click did not select the original bound Draw.io vertex');
      await frame.locator('.geDiagramContainer').getByText('Locked Note', { exact: true }).first().waitFor();
      t.evidence('masked_vertex_selection', { ...selected, pageId: binding.pageId, projectedLabel: projected.value });
      await fresh.locator('.pad-binding-pill').getByRole('button', { name: '编辑笔记', exact: true }).click();
    });
    const split = fresh.locator('.pad-split-pane'), gate = split.locator('form.ax-note-unlock-card');
    await gate.getByRole('heading', { name: '已锁定笔记', exact: true }).waitFor();
    await gate.locator('input[type="password"][aria-label="笔记密码"]').waitFor();
    const visible = [await split.innerText(), await frame.locator('body').innerText(), await fresh.locator('.pad-binding-label').innerText()];
    t.assert(visible.every(text => !text.includes(note.title) && !text.includes(secret)) &&
      !JSON.stringify(await t.rpc('note.get', { id: note.id })).includes(secret), 'Locked linked title/body leaked in Pad, or the body leaked through RPC');
    t.assert(await split.locator('.ax-editor-prosemirror').count() === 0, 'Locked Pad note retained an active editor');
    await t.action('Unbind actual node from existing Notes note without deleting the note', async () => {
      await fresh.getByRole('button', { name: '笔记绑定操作', exact: true }).click();
      await fresh.getByRole('menuitem', { name: '解除绑定', exact: true }).click();
      const prompt = fresh.getByRole('dialog', { name: '解除笔记绑定？' });
      t.assert((await prompt.innerText()).includes('原笔记会保留'), 'Unbinding did not explain that the Notes copy stays');
      await prompt.getByRole('button', { name: '解除绑定', exact: true }).click();
    });
    await t.until(() => t.rpc('canvas.binding.list', { diagramId: id }), values => !array(values).some(value => value.noteId === note.id), 'Actual unbind did not remove stored binding');
    const retained = await t.rpc('note.get', { id: note.id });
    t.assert(retained.id === note.id && !retained.isDeleted && retained.isLocked, 'Unbinding ordinary Notes note deleted or unlocked it');
    t.evidence('binding_and_retained_note', { originalBindings: bindings, retainedNote: retained });
    t.result.scope = 'Existing Notes binding, real split editor persistence, password lock Pad mask, non-destructive unbind. No biometric or detached-note deletion claim.';
  }},
  { id: 'P07', title: 'New draft survives an older XML to DSL projection finishing late', async run(t) {
    const { page, id } = await newPad(t);
    const editor = await codePanel(t, page);
    const before = await canvas(t, id);
    const draft = source(t, '新输入');
    const refresh = page.getByRole('button', { name: '刷新画布代码', exact: true });
    await t.until(() => refresh.isEnabled(), Boolean, 'Initial projection never settled');
    let release, held = false, returned = false;
    const resumed = new Promise(resolve => { release = resolve; });
    const holdFormat = async route => {
      const req = route.request();
      if (req.method() !== 'POST' || req.postDataJSON().operation !== 'canvas.dsl.format') {
        await route.continue(); return;
      }
      // Delay the real response. Never manufacture a successful projection.
      const response = await route.fetch();
      held = true;
      await resumed;
      await route.fulfill({ response });
      returned = true;
    };
    await page.route('**/__aexus_rpc', holdFormat);
    try {
      await t.action('Edit the source while the previous canvas formatting response is pending', async () => {
        await refresh.click();
        await t.until(async () => held, Boolean, 'The real formatter was never called');
        await editor.fill(draft);
        release();
        await t.until(async () => returned, Boolean, 'The real formatting result never reached the browser');
        await t.until(() => page.getByRole('button', { name: '应用到画布', exact: true }).isEnabled(),
          Boolean, 'The new draft was lost or not validated');
        t.assert(await editor.inputValue() === draft, 'Late formatter overwrote the user draft');
        t.assert(await page.locator('.pad-dirty-dot').isVisible(), 'Late formatter cleared the dirty flag');
        const after = await canvas(t, id);
        t.assert(before.xmlContent === after.xmlContent, 'An unapplied draft mutated the canvas');
        t.evidence('delayed_real_projection', { held, returned, retained: true });
      });
    } finally {
      release();
      await page.unroute('**/__aexus_rpc', holdFormat);
    }
  }},
  { id: 'P08', title: 'Create in a Pad folder, switch tools and convert the current note', async run(t) {
    const title = t.prefix + '-source';
    const note = await t.rpc('note.create', { title, text: title + '\nSource content' });
    const page = await t.reloadNote(note.id, title);
    await page.locator('.ax-activity-rail').getByRole('button', { name: /^Pad ·/ }).click();
    const library = page.locator('.pad-library');
    const rename = async value => {
      const field = library.getByRole('textbox', { name: '名称' });
      await t.until(() => field.evaluate(el => el === document.activeElement), Boolean, 'Creating a Pad did not focus the name');
      await page.keyboard.type(value);
      t.assert(await field.inputValue() === value, 'Pad initialization interrupted the inline edit');
      await field.press('Enter'); await field.waitFor({ state: 'hidden' });
    };
    await t.action('Create a folder and a blank Pad with the two direct sidebar buttons', async () => {
      await t.clickVisibleCenter(page, library.getByRole('button', { name: '新建文件夹', exact: true }));
      await rename(t.prefix);
      await t.clickVisibleCenter(page, library.getByRole('button', { name: '新建画板', exact: true }));
      await rename(t.prefix + '-canvas');
    });
    const folder = (await t.rpc('canvas.folder.list')).find(value => value.name === t.prefix);
    const created = await canvas(t, await t.selected(page));
    t.assert(!created.autoBindNewNodes, 'The sidebar enabled automatic note creation');
    t.assert(folder && created.padFolderId === folder.id && created.title === t.prefix + '-canvas', 'Inline rename or parent folder was not persisted');
    await padReady(t, page, created.title);
    const tools = page.getByRole('toolbar', { name: '画布工具' });
    await tools.getByRole('button', { name: '平移', exact: true }).click();
    await t.until(() => tools.locator('.pad-dock-modes').getAttribute('data-tool'), value => value === 'pan', 'Pan mode was not selected');
    await tools.getByRole('button', { name: '选择', exact: true }).click();
    await t.until(() => tools.locator('.pad-dock-modes').getAttribute('data-tool'), value => value === 'select', 'Select mode was not restored');
    await t.action('Convert the previously selected Note using Pad Options', async () => {
      await library.getByRole('button', { name: '画板选项' }).click();
      await page.getByRole('menuitem', { name: '将「' + title + '」转为画板', exact: true }).click();
    });
    const compiled = await t.until(() => t.selected(page), id => id && id !== created.id, 'Converted diagram did not open');
    const bindings = await t.rpc('canvas.binding.list', { diagramId: compiled });
    t.assert(bindings.some(value => value.noteId === note.id), 'New Pad did not preserve its source note binding');
    t.evidence('pad_sidebar', { folder: folder.id, created: created.id, compiled });
  }},
  { id: 'P09', title: 'Nest cards by dragging, undo, move with their parent and detach after reopening', async run(t) {
    const header = 'Research meeting and review of December 2026 dependencies';
    const cell = (id, x, style, y = 70) => '<mxCell id="' + id + '" vertex="1" parent="1" value="' + (id === 'Parent' ? header : id) + '" style="' + style +
      'whiteSpace=wrap;html=1;"><mxGeometry x="' + x + '" y="' + y + '" width="168" height="62" as="geometry"/></mxCell>';
    const xmlContent = '<mxfile><diagram id="sheet" name="Sheet A"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>' +
      cell('Parent', 40, 'rounded=1;spacing=8;fontSize=13;') + cell('Child', 300, 'rounded=1;') + cell('Fixed', 560, 'container=0;') +
      cell('Second', 300, 'rounded=1;', 225) + cell('Third', 560, 'rounded=1;', 225) +
      '</root></mxGraphModel></diagram></mxfile>';
    const { id } = await t.rpc('canvas.create', { title: t.prefix, xmlContent, autoBindNewNodes: false });
    const page = await reloadPad(t, id);
    const read = async (p, parentId) => {
      await t.flush(p);
      const data = await canvas(t, id);
      const cells = vertices(await xmlFacts(p, data.xmlContent));
      const node = key => cells.find(c => c.id === key);
      t.assert(cells.length === 5 && node('Child')?.parentId === parentId, 'Unexpected stored parent, expected ' + parentId);
      return { child: node('Child'), parent: node('Parent'), cells };
    };
    const history = async name => {
      await t.clickVisibleCenter(page, page.getByRole('button', { name: '更多节点流图操作', exact: true }));
      await t.clickVisibleCenter(page, page.getByRole('menuitem', { name: new RegExp('^' + name) }));
    };
    await t.action('Drop one equal-size card into another using the actual iframe', async () => {
      await drag(page, 'Child', await point(page, header));
      const { parent, child } = await read(page, 'Parent');
      const a = parent.geometry, b = child.geometry;
      t.assert(/container=1/.test(parent.style) && +b.y > 0 && +b.y + +b.height <= +a.height && +b.x + +b.width <= +a.width,
        'Parent title or child is clipped');
      const titleVisible = await (await frameFor(page)).evaluate(() => {
        const g = window.AexusDrawioBridge.ui.editor.graph;
        const title = g.view.getState(g.model.getCell('Parent')).text.boundingBox;
        return title.y + title.height <= g.view.getState(g.model.getCell('Child')).y;
      });
      t.assert(titleVisible, 'Wrapped parent title hidden by a nested card');
      await history('撤销');
      t.assert(!/container=1/.test((await read(page, '1')).parent.style), 'Undo left the container conversion behind');
      await history('重做');
      await read(page, 'Parent');
    });
    const fresh = await reloadPad(t, id);
    await t.action('Drop two more siblings onto the title without burying existing cards', async () => {
      for (const name of ['Second', 'Third']) await drag(fresh, name, await point(fresh, header));
      const { cells, parent } = await read(fresh, 'Parent');
      const rows = cells.filter(c => c.parentId === 'Parent').map(c => c.geometry).sort((a, b) => a.y - b.y);
      t.assert(rows.length === 3 && rows.every((row, i) => +row.y >= (i ? +rows[i-1].y + +rows[i-1].height : 24) &&
        +row.y + +row.height <= +parent.geometry.height), 'Nested siblings overlap or cover their parent title');
      await t.capture(fresh, 'siblings');
    });
    const origin = await point(fresh, header), nested = await point(fresh, 'Child');
    await drag(fresh, header, { x: origin.x + 55, y: origin.y - 60 });
    await read(fresh, 'Parent');
    const moved = await point(fresh, 'Child'), owner = await point(fresh, header);
    t.assert(Math.abs(moved.x - nested.x) > 20 && Math.abs((moved.x - nested.x) - (owner.x - origin.x)) < 2,
      'Child did not travel with its parent');
    await fresh.mouse.click(owner.x + 260, owner.y - 40);
    await drag(fresh, 'Child', await point(fresh, 'Fixed'));
    await read(fresh, '1');
    const code = await codePanel(t, fresh);
    t.assert((await code.inputValue()).includes('title: "' + t.prefix + '"'), 'Opening code substituted the page name for the Pad title');
  }},
  { id: 'P10', title: 'Retain unapplied code per Pad through close and navigation without writing invalid XML', async run(t) {
    const { page, id } = await newPad(t);
    const xml = (await canvas(t, id)).xmlContent;
    const editor = await codePanel(t, page);
    const draft = (await editor.inputValue()) + '\nunfinished ' + t.prefix;
    await editor.fill(draft);
    await t.clickVisibleCenter(page, page.getByRole('button', { name: '关闭代码', exact: true }));
    t.assert(await (await codePanel(t, page)).inputValue() === draft, 'Closing the panel dropped unsaved code');
    const other = await t.rpc('canvas.create', { title: t.prefix + '-other' });
    await t.navigate(page, 'pad', other.id); await padReady(t, page, other.title);
    await t.until(() => editor.inputValue(), s => s.includes(other.title) && !s.includes('unfinished'), 'Draft leaked to another Pad');
    await t.navigate(page, 'pad', id); await padReady(t, page, t.prefix);
    t.assert(await editor.inputValue() === draft, 'Returning lost the unfinished draft');
    t.assert((await canvas(t, id)).xmlContent === xml, 'Unapplied code wrote XML');
  }},
  { id: 'P11', title: 'Select, detach and explicitly unbind a nested legacy Note without touching its body', async run(t) {
    const note = await t.rpc('note.create', { text: 'Owner\n' + t.prefix });
    const xmlContent = '<mxfile><diagram id="sheet" name="Sheet"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>' +
      '<mxCell id="host" vertex="1" parent="1" value="Host" style="container=1;rounded=1;verticalAlign=top;"><mxGeometry x="100" y="120" width="340" height="180" as="geometry"/></mxCell>' +
      '<mxCell id="nested" vertex="1" parent="host" value="Owner" aexusNoteId="' + note.id +
      '" aexusNoteTitle="Owner" aexusLinkedNoteTitle="Owner" data-aexus-note-title="Owner" style="rounded=1;strokeWidth=1.6;"><mxGeometry x="30" y="60" width="160" height="52" as="geometry"/></mxCell></root></mxGraphModel></diagram></mxfile>';
    const { id } = await t.rpc('canvas.create', { title: t.prefix, xmlContent, autoBindNewNodes: false });
    const page = await reloadPad(t, id);
    const frame = await frameFor(page);
    const child = frame.locator('.geDiagramContainer').getByText('Owner', { exact: true }).first();
    await child.click();
    const binding = page.getByRole('button', { name: '笔记绑定操作', exact: true });
    await binding.waitFor();
    await t.clickVisibleCenter(page, page.getByRole('button', { name: '样式排版', exact: true }));
    const style = page.locator('.pad-style-inspector');
    await style.waitFor();
    t.assert(await style.locator('.pad-style-weight[aria-pressed=true]').count() === 1, 'Multiple active stroke widths');
    await t.capture(page, 'arrange');
    await t.clickVisibleCenter(page, style.getByRole('button', { name: '移出容器', exact: true }));
    await t.flush(page);
    const data = await canvas(t, id);
    const moved = vertices(await xmlFacts(page, data.xmlContent)).find(row => row.id === 'nested');
    t.assert(moved.parentId === '1' && +moved.geometry.x === 130 && +moved.geometry.y === 180 &&
      moved.wrapper.aexusNoteId === note.id, 'Detaching moved the shape, lost its binding or failed to remove the parent');
    await t.clickVisibleCenter(page, binding);
    await t.clickVisibleCenter(page, page.getByRole('menuitem', { name: '解除绑定', exact: true }));
    await page.getByRole('dialog', { name: '解除笔记绑定？' }).getByRole('button', { name: '解除绑定', exact: true }).click();
    await t.until(() => t.rpc('canvas.binding.list', { diagramId: id }), rows => !rows.length, 'Legacy binding returned after unlinking');
    t.assert(!(await canvas(t, id)).xmlContent.includes(note.id), 'Unbound note ID remains in serialized content');
    const code = await (await codePanel(t, page)).inputValue();
    t.assert(!code.includes('note:[['), 'An unlinked title remained as a live DSL reference');
    await applyDSL(t, page, code.replace('"Host"', '"Host Edited"'));
    await t.until(() => canvas(t, id), v => v.xmlContent.includes('Host Edited'), 'Edit after unlink did not apply');
    t.assert(!(await t.rpc('canvas.binding.list', { diagramId: id })).length, 'Editing the host resurrected its child binding');
    t.assert(noteText(await t.rpc('note.get', { id: note.id })).includes(t.prefix), 'Note body did not survive unbinding');
  }},
  { id: 'P12', title: 'Edit a nested DSL shape and append an unpositioned sibling without changing the first card', async run(t) {
    const { page, id } = await newPad(t);
    const editor = await codePanel(t, page);
    await applyDSL(t, page, 'aexus-canvas v1\nkind: diagram\ntitle: "' + t.prefix +
      '"\nnode outer "Parent" [shape:rect] {\n  node first "First" [shape:roundedRect, fill:#AAFF00]\n}');
    const projected = await t.until(() => editor.inputValue(), s => s.includes('container=1') && s.includes('fillColor=#AAFF00'),
      'New parent was not projected as a container');
    const initial = vertices(await xmlFacts(page, (await canvas(t, id)).xmlContent)).find(v => v.id === 'first');
    await applyDSL(t, page, projected.replace('shape:roundedRect', 'shape:ellipse').replace('fill:#AAFF00', 'fill:#EE00EE')
      .replace(/\n\s*}/, '\n  node second "Second"\n}'));
    const saved = await t.until(() => canvas(t, id), v => v.xmlContent.includes('Second'), 'Sibling did not persist');
    const rows = vertices(await xmlFacts(page, saved.xmlContent));
    const [outer, first, second] = ['outer', 'first', 'second'].map(key => rows.find(v => v.id === key));
    t.assert(first.parentId === outer.id && second.parentId === outer.id && same(first.geometry, initial.geometry) &&
      +first.geometry.y + +first.geometry.height <= +second.geometry.y &&
      +second.geometry.y + +second.geometry.height <= +outer.geometry.height, 'Siblings moved, overlapped or escaped the parent');
    t.assert(first.style.includes('ellipse') && first.style.includes('fillColor=#EE00EE'), 'Raw style erased the semantic changes');
    const reloaded = await reloadPad(t, id);
    const line = (await (await codePanel(t, reloaded)).inputValue()).split('\n').find(row => row.includes('node first '));
    t.assert(line?.includes('shape:ellipse') && line.includes('fill:#EE00EE'), 'Reopening lost the child shape or fill');
  }},
  { id: 'P13', title: 'Resolve group and node notes and expand a third level without covering a sibling', async run(t) {
    const group = await t.rpc('note.create', { text: t.prefix + 'Group' });
    const root = await t.rpc('note.create', { text: t.prefix + 'Root' });
    const { page, id } = await newPad(t);
    const editor = await codePanel(t, page);
    await applyDSL(t, page, 'aexus-canvas v1\nkind: diagram\ntitle: "' + t.prefix +
      '"\ngroup lane "' + group.title + '" [note:[[' + group.title + ']]] {\n  node host "' + root.title +
      '" [shape:rect, note:[[' + root.title + ']]] {\n    node first "First Child"\n  }\n}');
    const loaded = await t.until(() => editor.inputValue(), s => s.includes(group.id) && s.includes(root.id),
      'The unique group or node title did not resolve');
    await applyDSL(t, page, loaded.replace(/(node first .*?\])\n/, '$1\n    node second "Second Child"\n'));
    const second = await t.until(() => editor.inputValue(), s => /node second .*?style:/.test(s), 'Missing second child');
    await applyDSL(t, page, second.replace(/(node first .*?\])\n/, '$1 {\n      node deep "Grandchild"\n    }\n'));
    const saved = await t.until(() => canvas(t, id), d => d.xmlContent.includes('Grandchild'), 'Missing grandchild');
    const cells = vertices(await xmlFacts(page, saved.xmlContent));
    const byId = id => cells.find(c => c.id === id);
    const a = byId('first').geometry, b = byId('second').geometry, g = byId('deep').geometry;
    t.assert(byId('deep').parentId === 'first' && +g.y + +g.height <= +a.height &&
      +a.y + +a.height <= +b.y && +b.y + +b.height <= +byId('host').geometry.height, 'Third level overlapped the adjacent card');
    const bindings = await t.rpc('canvas.binding.list', { diagramId: id });
    t.assert([group, root].every(n => bindings.some(b => b.noteId === n.id)), 'Incremental DSL edit lost a note binding');
  }},
  { id: 'P14', title: 'Preserve sibling order, header hit areas and circular bounds when growing a branch', async run(t) {
    const cell = (name, x, y, style = 'rounded=1;') =>
      `<mxCell id="${name}" value="${name}" vertex="1" parent="1" style="${style}html=1;"><mxGeometry x="${x}" y="${y}" width="148" height="${name === 'Circle' ? 148 : 60}" as="geometry"/></mxCell>`;
    const xmlContent = '<mxfile><diagram id="sheet" name="Sheet"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>' +
      cell('Root', 40, 80, 'container=1;rounded=1;') + cell('Branch', 320, 80) + cell('Sibling', 520, 80) +
      cell('Leaf', 320, 250) + cell('Circle', 520, 250, 'ellipse;aspect=fixed;') + '</root></mxGraphModel></diagram></mxfile>';
    const { id } = await t.rpc('canvas.create', { title: t.prefix, xmlContent, autoBindNewNodes: false });
    const page = await reloadPad(t, id);
    const read = async () => {
      await t.flush(page);
      const cells = vertices(await xmlFacts(page, (await canvas(t, id)).xmlContent));
      return Object.fromEntries(cells.map(c => [c.id, c]));
    };
    await drag(page, 'Branch', await point(page, 'Root'));
    await drag(page, 'Sibling', await point(page, 'Root'));
    const before = await read();
    t.assert(before.Sibling.parentId === 'Root' && before.Branch.parentId === 'Root', 'The first card obscured the container title');
    await drag(page, 'Leaf', await point(page, 'Branch'));
    const { Branch, Sibling, Leaf } = await read();
    t.assert(Leaf.parentId === 'Branch' && Branch.geometry.y === before.Branch.geometry.y &&
      +Branch.geometry.y + +Branch.geometry.height <= +Sibling.geometry.y, 'Growing a branch reordered or covered its sibling');
    await t.capture(page, 'branch');
    for (const shortcut of ['ControlOrMeta+z', 'ControlOrMeta+Shift+z']) {
      await page.keyboard.press(shortcut);
      const selected = await (await frameFor(page)).evaluate(() => window.AexusDrawioBridge.ui.editor.graph.getSelectionCells().map(cell => cell.id));
      t.assert(same(selected, ['Leaf']), 'Undo or redo selected a sibling displaced by layout');
    }
    await page.keyboard.press('Escape');
    await drag(page, 'Branch', await point(page, 'Circle'));
    const moved = await read(), parent = moved.Circle.geometry, child = moved.Branch.geometry;
    t.assert(moved.Branch.parentId === 'Circle' && moved.Leaf.parentId === 'Branch', 'Reparenting lost the branch');
    const radius = parent.width / 2;
    const farthest = (start, length) => Math.max(Math.abs(start - radius), Math.abs(+start + +length - radius));
    t.assert(parent.width === parent.height && Math.hypot(farthest(child.x, child.width), farthest(child.y, child.height)) <= radius,
      'The fixed circle was distorted or a card crossed its outline');
    await t.capture(page, 'circle');
  }},
  { id: 'P15', title: 'Quick shapes remain individually reachable for direct drag nesting', async run(t) {
    const { page, id } = await newPad(t);
    await page.getByRole('button', { name: '添加形状', exact: true }).click();
    await addShape(t, page, '胶囊');
    await t.flush(page);
    const read = async () => vertices(await xmlFacts(page, (await canvas(t, id)).xmlContent));
    const [first, second] = await read();
    const a = first.geometry, b = second.geometry;
    t.assert(+a.y + +a.height <= +b.y || +b.y + +b.height <= +a.y || +a.x + +a.width <= +b.x ||
      +b.x + +b.width <= +a.x, 'Quick shape insertion hid an existing target');
    await t.capture(page, 'separate');
    await drag(page, '起止 / 阶段', await point(page, '核心模块'));
    await t.flush(page);
    t.assert((await read()).find(c => c.id === second.id)?.parentId === first.id, 'New toolbar shapes failed to nest');
    await t.capture(page, 'nested');
  }},
  { id: 'P16', title: 'Pad-only note lifetime, right-click confirmation and explicit creation in Notes', async run(t) {
    const { page, id } = await newPad(t);
    const padNotes = () => t.rpc('canvas.detached.list', { diagramId: id });
    const notes = () => t.rpc('note.list');
    const before = (await notes()).length;
    const click = name => page.getByRole('button', { name, exact: true }).click();
    await addShape(t, page); await t.flush(page);
    t.assert((await notes()).length === before && !(await padNotes()).length && !(await canvas(t,id)).xmlContent.includes('aexusNoteId'),
      'A plain shape created a note or stored a binding');
    await click('Pad 独立笔记');
    const editor = page.locator('.pad-floating-note-window .ax-editor-prosemirror').first();
    await editor.click(); await editor.press('ControlOrMeta+a'); await editor.press('ArrowRight');
    await editor.press('Enter'); await page.keyboard.insertText(t.prefix);
    await click('关闭笔记小窗 (Esc)'); await t.flush(page);
    const [local] = await padNotes();
    t.assert(local && noteText(local).includes(t.prefix) && (await notes()).length === before && (await canvas(t,id)).xmlContent.includes(local.id), 'A Pad-only note leaked into Notes or was not saved');
    const frame = await frameFor(page);
    const menu = async () => {
      const pt = await point(page, local.title);
      await page.mouse.click(pt.x, pt.y, { button: 'right' });
      await frame.getByText('解除笔记绑定', { exact: true }).first().click();
    };
    await menu();
    const prompt = page.getByRole('dialog', { name: '解除笔记绑定？' });
    t.assert((await prompt.innerText()).includes('永久删除'), 'Missing deletion warning');
    await t.capture(page, 'warning');
    await prompt.getByRole('button', { name: '取消' }).click(); await t.flush(page);
    t.assert((await padNotes())[0].id === local.id && (await canvas(t,id)).xmlContent.includes(local.id), 'Cancel removed the binding');
    await menu();
    await prompt.getByRole('button', { name: '解除绑定', exact: true }).click();
    await prompt.waitFor({ state: 'hidden' });
    t.assert(!(await padNotes()).length && !(await canvas(t,id)).xmlContent.includes(local.id), 'Unbinding retained an orphaned Pad-only note');
    await click('绑定笔记');
    const title = t.prefix + '-ordinary';
    await page.getByRole('textbox', { name: '搜索笔记', exact: true }).fill(title);
    await click('在 Notes 中新建「' + title + '」');
    await page.getByRole('button', { name: '在 Notes 页面中打开' }).waitFor();
    await click('关闭笔记小窗 (Esc)'); await t.flush(page);
    const stored = await notes(), normal = stored.find(n => n.title === title);
    t.assert(stored.length === before + 1 && normal && (await canvas(t,id)).xmlContent.includes(normal.id), 'Explicit Notes creation did not bind exactly one note');
  }},
];
