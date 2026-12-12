import { same, noteText } from './runtime.mjs';
import { ensureMaster, passwordSubmit } from './notes.mjs';
import { topology, mapNode, mapFixture, reloadMap, observedTransform, pointerDrag, connect } from './map-helpers.mjs';

export const mapCases = [
  { id: 'G01', title: 'Real modifier-wheel zoom preserves an off-center cursor world anchor', async run(t) {
    const { page, id, nodes } = await mapFixture(t);
    const persisted = await topology(t, id);
    const positions = graph => graph.nodes.map(({ id, x, y }) => [id, x, y]);
    t.assert(same(positions(persisted), positions({ nodes })), 'Saved world positions differ from requested fixture');
    const before = await observedTransform(page, persisted.nodes[0]);
    // The platform dispatches wheel input at integer CSS client coordinates.
    const anchor = { x: Math.round(before.canvas.x + before.canvas.width * 0.76) - before.canvas.x,
      y: Math.round(before.canvas.y + before.canvas.height * 0.27) - before.canvas.y };
    const world = { x: (anchor.x - before.offsetX) / before.zoom, y: (anchor.y - before.offsetY) / before.zoom };
    const actualWheel = page.evaluate(() => new Promise(resolve => {
      window.addEventListener('wheel', e => resolve({ x: e.clientX, y: e.clientY, dx: e.deltaX, dy: e.deltaY, mode: e.deltaMode, ctrl: e.ctrlKey }), { once: true, capture: true, passive: true });
      setTimeout(() => resolve(null), 3000);
    }));
    await t.action('Perform real Ctrl+wheel at an off-center canvas cursor', async () => {
      await page.mouse.move(before.canvas.x + anchor.x, before.canvas.y + anchor.y);
      await page.keyboard.down('Control'); await page.mouse.wheel(0, -35); await page.keyboard.up('Control');
    });
    const after = await t.until(() => observedTransform(page, nodes[0]), value => value.zoom !== before.zoom, 'Actual modifier-wheel did not change zoom');
    const event = await actualWheel;
    t.evidence('real_modifier_wheel_event', event);
    t.assert(event?.ctrl && Math.abs(event.x - before.canvas.x - anchor.x) < 0.001 && Math.abs(event.y - before.canvas.y - anchor.y) < 0.001, 'Actual dispatched mouse anchor does not match the requested CSS point');
    const projected = { x: world.x * after.zoom + after.offsetX, y: world.y * after.zoom + after.offsetY };
    const error = Math.hypot(projected.x - anchor.x, projected.y - anchor.y);
    t.evidence('independent_cursor_anchor_measurement', { before, after, anchor, world, projected, cssPixelError: error,
      numericalRoundingAllowanceCSSPixels: 0.02, oracle: 'Rendered card center and width relative to its layout width, plus independently persisted world coordinates.' });
    t.assert(error <= 0.02, 'Cursor-anchored zoom failed; world point moved ' + error + ' CSS px under the stationary off-center pointer');
    await t.action('Option-wheel at the same pointer zooms around the canvas center', async () => {
      await page.keyboard.down('Alt'); await page.mouse.wheel(0, 25); await page.keyboard.up('Alt');
    });
    const centered = await t.until(() => observedTransform(page, nodes[0]), value => value.zoom < after.zoom, 'Option-wheel did not zoom out');
    const cx = after.canvas.width / 2, cy = after.canvas.height / 2;
    const ratio = centered.zoom / after.zoom;
    t.assert(Math.hypot(centered.left - cx - (after.left - cx) * ratio, centered.top - cy - (after.top - cy) * ratio) <= .02,
      'Option-wheel moved the world point at the canvas center');
    const saved = await topology(t, id);
    t.evidence('actual_world_graph_before_and_after_zoom', { before: persisted, after: saved });
    t.assert(same(positions(saved), positions(persisted)) && same(saved.nodes, persisted.nodes) &&
      same(saved.edges, persisted.edges) && saved.updatedAt === persisted.updatedAt,
      'Viewport zoom modified the saved world graph or revision');
    await reloadMap(t, id);
    t.result.scope = 'Cursor and center anchoring and persistence only. No frame-rate, trackpad hardware or pixel-parity claim.';
  }},
  { id: 'G02', title: 'Actual wheel/pointer pan, zoom bounds and Fit preserve graph data', async run(t) {
    const { page, id, value, nodes } = await mapFixture(t, { edge: true });
    const before = await observedTransform(page, nodes[0]);
    const at = { x: before.canvas.x + 70, y: before.canvas.y + 70 };
    const edgeFollows = (a, b, dx, dy) => a.edge && b.edge &&
      Math.hypot(a.edge.x - b.edge.x + dx, a.edge.y - b.edge.y + dy) < 0.02 &&
      Math.abs(a.edge.width - b.edge.width) < 0.02 && Math.abs(a.edge.height - b.edge.height) < 0.02;
    const actualWheel = page.evaluate(() => new Promise(resolve => {
      window.addEventListener('wheel', e => resolve({ x: e.clientX, y: e.clientY, dx: e.deltaX, dy: e.deltaY, mode: e.deltaMode, ctrl: e.ctrlKey }), { once: true, capture: true, passive: true });
      setTimeout(() => resolve(null), 3000);
    }));
    await t.action('Pan actual Map with ordinary wheel', async () => { await page.mouse.move(at.x, at.y); await page.mouse.wheel(72, 51); });
    const wheel = await t.until(() => observedTransform(page, nodes[0]), result => Math.abs(result.offsetX - before.offsetX) > 1, 'Ordinary wheel did not pan actual Map');
    const event = await actualWheel;
    t.evidence('real_ordinary_wheel_event', { event, before, wheel });
    t.assert(event && !event.ctrl && event.mode === 0 && event.dx > 0 && event.dy > 0, 'No real two-axis pixel-wheel input delivered');
    t.assert(Math.abs(wheel.zoom - before.zoom) < 0.000001 && Math.abs(wheel.offsetX - before.offsetX + event.dx) < 0.02 &&
      Math.abs(wheel.offsetY - before.offsetY + event.dy) < 0.02, 'Ordinary wheel changed zoom or failed expected independent pan displacement');
    t.assert(edgeFollows(before, wheel, -event.dx, -event.dy), 'Rendered edge did not follow two-axis wheel pan');
    await t.action('Drag actual empty Map background to pan', () => pointerDrag(page, at, { x: at.x + 83, y: at.y + 47 }));
    const dragged = await t.until(() => observedTransform(page, nodes[0]),
      result => Math.abs(result.offsetX - wheel.offsetX - 83) < 0.02 && Math.abs(result.offsetY - wheel.offsetY - 47) < 0.02,
      'Background pointer drag did not settle at its released position');
    t.assert(Math.abs(dragged.zoom - wheel.zoom) < 0.000001 && Math.abs(dragged.offsetX - wheel.offsetX - 83) < 0.02 &&
      Math.abs(dragged.offsetY - wheel.offsetY - 47) < 0.02, 'Background drag did not retain zoom and expected screen-space translation');
    t.assert(edgeFollows(wheel, dragged, 83, 47), 'Rendered edge did not follow background pointer drag');
    const controls = page.locator('.map-zoom-pill');
    await t.action('Exercise actual zoom controls up to the maximum clamp', async () => {
      for (let i = 0; i < 20; i += 1) await controls.getByRole('button', { name: '放大', exact: true }).click();
    });
    await t.until(() => observedTransform(page, nodes[0]), view => Math.abs(view.zoom - 2.2) < 0.000001,
      'Actual Map maximum zoom differs from 2.2');
    await t.action('Exercise actual zoom controls down to the minimum clamp', async () => {
      for (let i = 0; i < 20; i += 1) await controls.getByRole('button', { name: '缩小', exact: true }).click();
    });
    await t.until(() => observedTransform(page, nodes[0]), view => Math.abs(view.zoom - 0.35) < 0.000001,
      'Actual Map minimum zoom differs from 0.35');
    await t.action('Fit actual graph to viewport', () => page.getByRole('button', { name: '适应画布', exact: true }).click());
    for (const node of nodes) {
      const visible = await observedTransform(page, node), { box, canvas } = visible;
      t.assert(box.x >= canvas.x && box.y >= canvas.y && box.x + box.width <= canvas.x + canvas.width &&
        box.y + box.height <= canvas.y + canvas.height, 'Actual Fit leaves a node outside canvas');
    }
    const saved = await topology(t, id);
    t.assert(same(saved.nodes, value.nodes) && same(saved.edges, value.edges), 'View navigation mutated persistent graph');
    await reloadMap(t, id);
    t.evidence('independent_pan_observations', { before, wheel, dragged });
  }},
  { id: 'G03', title: 'Real Map node drag, rename and connection creation persist', async run(t) {
    const { page, id, nodes } = await mapFixture(t);
    const before = await observedTransform(page, nodes[0]), { box } = before;
    const start = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
    await t.action('Drag an actual Map node by known screen-space displacement', () => pointerDrag(page, start, { x: start.x + 48, y: start.y + 32 }));
    let saved = await t.until(() => topology(t, id), value => value.nodes.find(node => node.id === nodes[0].id).x !== nodes[0].x, 'Node pointer drag did not persist');
    const moved = saved.nodes.find(node => node.id === nodes[0].id);
    t.assert(Math.abs(moved.x - nodes[0].x - 48 / before.zoom) < 0.03 && Math.abs(moved.y - nodes[0].y - 32 / before.zoom) < 0.03,
      'Node drag world displacement differs from independent screen/zoom conversion');
    const title = t.prefix + '-renamed中文';
    await t.action('Double-click actual node and commit real inline title editor', async () => {
      await mapNode(page, nodes[0].id).dblclick();
      await page.getByRole('textbox', { name: '节点标题', exact: true }).fill(title);
      await page.getByRole('textbox', { name: '节点标题', exact: true }).press('Enter');
    });
    await t.until(() => topology(t, id), value => value.nodes.some(node => node.id === nodes[0].id && node.title === title), 'Actual inline Map title did not persist');
    const handles = mapNode(page, nodes[0].id).locator('.map-node-connector');
    t.assert(await handles.count() === 1, 'Expected the single trailing Swift connector');
    await connect(t, page, nodes[0].id, nodes[1].id);
    saved = await t.until(() => topology(t, id), value => value.edges.some(edge => edge.sourceNodeId === nodes[0].id && edge.targetNodeId === nodes[1].id), 'Actual connector drag did not persist edge');
    t.assert(saved.edges.length === 1, 'First connector drag created extra edges');
    await connect(t, page, nodes[0].id, nodes[1].id); await t.flush(page);
    t.assert((await topology(t, id)).edges.length === 1, 'Repeated real connector drag duplicated existing directed edge');
    const transform = await observedTransform(page, moved), bounds = transform.canvas;
    const empty = { x: bounds.x + bounds.width * 0.65, y: bounds.y + bounds.height * 0.78 };
    await connect(t, page, nodes[0].id, null, empty);
    await page.getByRole('textbox', { name: '节点标题', exact: true }).fill(t.prefix + '-created-by-connector');
    await page.getByRole('textbox', { name: '节点标题', exact: true }).press('Enter');
    saved = await t.until(() => topology(t, id), value => value.nodes.length === 3 && value.edges.length === 2 &&
      value.nodes.some(node => node.title === t.prefix + '-created-by-connector'), 'Dropping actual connector in empty space did not create durable node+edge');
    const fresh = await reloadMap(t, id);
    t.assert(await fresh.locator('.map-node').count() === 3 && await fresh.locator('.map-edges g').count() === 2,
      'Fresh Map lost actual nodes or edges');
    t.evidence('persisted_map_gesture_result', saved);
  }},
  { id: 'G04', title: 'Actual Map note binding/privacy/navigation and keyboard deletion focus guard', async run(t) {
    const note = await t.rpc('note.create', { title: t.prefix + '-public-note', text: t.prefix + '-public-note\n' + t.prefix + '-PRIVATE-MAP-BODY' },
      'prerequisite_note_for_real_Map_binding_UI');
    const { page, id, nodes, edges } = await mapFixture(t, { edge: true });
    await ensureMaster(t, page);
    await t.action('Bind an actual Map node through the real Notes picker', async () => {
      await mapNode(page, nodes[0].id).click();
      await page.getByRole('toolbar', { name: '节点操作', exact: true }).getByRole('button', { name: '绑定笔记', exact: true }).click();
      await page.getByRole('textbox', { name: '搜索 Notes 笔记', exact: true }).fill(note.title);
      await page.locator('.map-binding-results').getByRole('button', { name: note.title, exact: true }).click();
    });
    await t.until(() => topology(t, id), value => value.nodes[0].noteBinding.kind === 'linkedNote' && value.nodes[0].noteBinding.noteId === note.id,
      'Actual Map binding did not persist');
    // Binding automatically opens the selected pane. A second badge click toggles it closed.
    const boundEditor = page.locator('.map-note-pane .ax-note-editor[data-note-id="' + note.id + '"] .ax-editor-prosemirror').first();
    await boundEditor.waitFor({ state: 'visible' });
    await t.until(() => boundEditor.innerText(), text => text.includes(t.prefix + '-PRIVATE-MAP-BODY'),
      'Binding did not automatically open the exact saved note body');
    const badge = mapNode(page, nodes[0].id).locator('.map-node-binding');
    await t.action('Toggle the automatically opened Map note pane closed and reopen it via the node badge', async () => {
      await badge.click(); await page.locator('.map-note-pane').waitFor({ state: 'hidden' });
      await badge.click(); await boundEditor.waitFor({ state: 'visible' });
    });
    await t.until(() => boundEditor.innerText(), text => text.includes(t.prefix + '-PRIVATE-MAP-BODY'),
      'Reopening the bound note badge did not restore the correct note');
    await t.action('Navigate to actual Notes editor through bound-note Open in Notes control', () =>
      page.locator('.map-note-pane').getByRole('button', { name: '在 Notes 页面中打开', exact: true }).click());
    await t.until(() => t.selected(page), value => value === note.id, 'Bound-note actual navigation selected wrong Note');
    const destination = page.locator('.ax-note-pane .ax-note-editor[data-note-id="' + note.id + '"]');
    await destination.waitFor();
    await t.until(() => destination.innerText(), text => text.includes(t.prefix + '-PRIVATE-MAP-BODY'),
      'Bound-note navigation did not render the actual body');
    // An editor can mount before the asynchronously loaded Notes tree reveals
    // its selected row. Let this navigation finish before opening More Actions.
    const row = page.locator('.ax-sidebar-tree [role=treeitem][aria-selected=true]').filter({
      has: page.locator('.ax-tree-label').getByText(note.title, { exact: true }),
    });
    const arrival = await t.until(() => row.evaluate(el => {
      const tree = el.closest('[role=tree]'), bounds = tree.getBoundingClientRect(), rect = el.getBoundingClientRect();
      return { id: el.id, active: tree.getAttribute('aria-activedescendant'), scrollTop: tree.scrollTop,
        visible: rect.height > 0 && rect.bottom > bounds.top && rect.top < bounds.bottom };
    }), state => state.id && state.active === state.id && state.visible,
      'Notes did not reveal the selected bound note in its actual sidebar');
    t.evidence('bound_note_navigation_complete', { id: note.id, arrival });
    await t.navigate(page, 'map', id);
    // Returning from Notes to the same map must preserve the open split.
    await badge.waitFor({ state: 'visible' });
    t.assert(await badge.getAttribute('aria-expanded') === 'true', 'The bound pane was lost on return from Notes');
    await boundEditor.waitFor({ state: 'visible' });
    t.assert((await boundEditor.innerText()).includes(t.prefix + '-PRIVATE-MAP-BODY'), 'Wrong bound note after returning from Notes');
    await t.action('Password-lock the exact linked note through the Map toolbar More Actions', async () => {
      await page.locator('.ax-toolbar').getByRole('button', { name: '更多操作', exact: true }).click();
      await page.getByRole('menuitem', { name: /^锁定笔记/ }).click(); await passwordSubmit(page, t.h.password);
    });
    await t.until(() => t.rpc('note.get', { id: note.id }), value => value.isLocked && !value.document,
      'Map toolbar did not lock the exact linked note');
    const lockedMap = await reloadMap(t, id);
    await mapNode(lockedMap, nodes[0].id).locator('.map-node-binding').click();
    await lockedMap.locator('.map-locked-note').waitFor();
    t.assert(!(await lockedMap.locator('.map-note-pane').innerText()).includes(t.prefix + '-PRIVATE-MAP-BODY') &&
      await lockedMap.locator('.map-note-pane .ax-editor-prosemirror').count() === 0, 'Locked linked Note body/editor leaked into Map pane');
    await lockedMap.getByRole('button', { name: '关闭笔记面板', exact: true }).click();
    // The locked binding on A projects its title to "Locked Note". Exercise
    // editable content on B while requiring the A mask and binding to survive.
    const [linked, editable] = nodes;
    const protectedNode = graph => graph.nodes.some(n => n.id === linked.id && n.isRedacted === true &&
      n.title === 'Locked Note' && n.noteBinding.kind === 'linkedNote' && n.noteBinding.noteId === note.id);
    const prior = await topology(t, id);
    t.assert(protectedNode(prior) && prior.nodes.some(n => n.id === editable.id && n.noteBinding.kind === 'none' &&
      n.title === editable.title), 'Locked Map projection or unbound edit target differs from fixture');
    const renamed = t.prefix + '-safe-editor';
    const editCard = mapNode(lockedMap, editable.id);
    await t.action('Delete selected text in the unbound node title editor and type a replacement', async () => {
      await editCard.locator('.map-node-title').dblclick();
      const input = editCard.getByRole('textbox', { name: '节点标题', exact: true });
      t.assert(await input.inputValue() === editable.title, 'Editing the wrong node title');
      await input.press('ControlOrMeta+A'); await input.press('Delete');
      t.assert(await input.inputValue() === '', 'Delete did not act on real inline title text');
      const during = await topology(t, id);
      t.assert(during.nodes.length === 2 && protectedNode(during) && during.edges[0]?.id === edges[0].id &&
        during.nodes.some(n => n.id === editable.id), 'Text-editor Delete removed or changed the selected graph entity');
      await input.fill(renamed); await input.press('Enter');
    });
    const recovered = await t.until(() => topology(t, id), graph => graph.nodes.some(n => n.id === editable.id &&
      n.title === renamed && n.noteBinding.kind === 'none'), 'Inline editor recovery did not persist on the exact unbound node');
    t.assert(protectedNode(recovered) && recovered.edges[0]?.id === edges[0].id &&
      !JSON.stringify(recovered).includes(t.prefix + '-PRIVATE-MAP-BODY'), 'Editing B exposed A or changed its binding/edge');
    await editCard.getByText(renamed, { exact: true }).waitFor();
    t.evidence('protected_and_editable_nodes', { linked: linked.id, editable: editable.id, recovered });
    await t.action('Delete actual selected edge with platform primary-modifier Delete', async () => {
      await lockedMap.locator('.map-edge-label', { hasText: edges[0].label }).click();
      await lockedMap.locator('.map-canvas').focus(); await lockedMap.keyboard.press('ControlOrMeta+Delete');
    });
    let saved = await t.until(() => topology(t, id), value => value.edges.length === 0, 'Actual selected-edge keyboard deletion did not persist');
    t.assert(saved.nodes.length === 2, 'Selected-edge Delete removed nodes');
    await mapNode(lockedMap, linked.id).locator('.map-node-title').hover();
    await connect(t, lockedMap, linked.id, editable.id);
    await t.until(() => topology(t, id), value => value.edges.length === 1 &&
      value.edges[0].sourceNodeId === linked.id && value.edges[0].targetNodeId === editable.id &&
      protectedNode(value), 'Reconnect did not persist the exact directed edge and protected binding');
    await t.action('Delete actual selected node with platform primary-modifier Delete', async () => {
      await mapNode(lockedMap, linked.id).locator('.map-node-title').click();
      await mapNode(lockedMap, linked.id).locator('.map-node-title').waitFor();
      t.assert(await mapNode(lockedMap, linked.id).evaluate(el => el.classList.contains('is-selected')), 'Bound node was not selected for deletion');
      await lockedMap.keyboard.press('ControlOrMeta+Delete');
    });
    saved = await t.until(() => topology(t, id), value => value.nodes.length === 1 && value.edges.length === 0, 'Node Delete did not remove its incident edge');
    const retained = await t.rpc('note.get', { id: note.id });
    t.assert(!retained.isDeleted && retained.isLocked, 'Map node deletion deleted/unlocked ordinary linked Note');
    const fresh = await reloadMap(t, id);
    t.assert(await fresh.locator('.map-node').count() === 1 && saved.nodes[0]?.id === editable.id &&
      saved.nodes[0].title === renamed && !(await mapNode(fresh, linked.id).count()), 'Fresh Map lost the edited survivor or resurrected the deleted node');
    await mapNode(fresh, editable.id).getByText(renamed, { exact: true }).waitFor();
    t.evidence('keyboard_delete_and_retained_note', { saved, retained });
  }},
  { id: 'G05', title: 'Map context menus create, bind, open and unbind notes directly', async run(t) {
    const { page, id, nodes } = await mapFixture(t);
    const menu = page.getByRole('dialog', { name: '图谱操作', exact: true });
    const context = node => mapNode(page, node.id).locator('.map-node-title').click({ button: 'right' });
    const action = name => menu.getByRole('button', { name, exact: true }).click();
    const readBinding = node => async () => (await topology(t, id)).nodes.find(item => item.id === node.id)?.noteBinding;
    const pane = page.locator('.map-note-container');
    await t.action('Verify the empty canvas opens the Swift action list', async () => {
      await page.locator('.map-canvas').click({ button: 'right', position: { x: 46, y: 70 } });
      await menu.waitFor();
      t.assert(same(await menu.getByRole('button').allTextContents(), ['新建节点', '自动整理布局', '适应画布', '拓扑代码…']),
        'Blank canvas context menu differs from the Swift action order');
      await page.keyboard.press('Escape');
    });
    await t.action('Create a regular Note straight from the first node context menu', async () => {
      await context(nodes[0]); await action('在 Notes 中新建笔记并绑定');
    });
    const linked = await t.until(readBinding(nodes[0]), value => value?.kind === 'linkedNote', 'Direct create did not bind a regular Note');
    const note = await t.rpc('note.get', { id: linked.noteId });
    t.assert(note.title === nodes[0].title, 'Context creation did not use the current node title');
    await pane.waitFor();
    await t.action('Open the already open note and then unbind it from the context menu', async () => {
      await context(nodes[0]); await action('打开绑定笔记');
      t.assert(await pane.isVisible(), 'Open Bound Note closed the already open split');
      await context(nodes[0]); await action('解除笔记绑定');
    });
    await t.until(readBinding(nodes[0]), value => value?.kind === 'none', 'Regular note context unbind did not persist');
    t.assert(!(await t.rpc('note.get', { id: note.id })).isDeleted, 'Regular Notes unbind deleted the note');
    await t.action('Use Bind Existing Note from the same context menu', async () => {
      await context(nodes[0]); await action('绑定已有 Notes 笔记…');
      const picker = page.getByRole('dialog', { name: '节点笔记绑定', exact: true });
      await picker.getByRole('textbox', { name: '搜索 Notes 笔记', exact: true }).fill(note.title);
      await picker.getByRole('button', { name: note.title, exact: true }).click();
    });
    await t.until(readBinding(nodes[0]), value => value?.noteId === note.id, 'Existing Note picker did not persist the selected Note ID');
    await t.action('Create a detached Map note directly on the other node', async () => {
      await context(nodes[1]); await action('创建独立 Map 笔记（与 Notes 解耦）');
    });
    const detached = await t.until(readBinding(nodes[1]), value => value?.kind === 'detachedMapNote', 'Detached note creation did not bind the second node');
    t.assert((await t.rpc('topology.detached.get', { id: detached.mapNoteId })).title === nodes[1].title,
      'Detached note was not created with the second node title');
    await t.action('Confirm the detached note deletion from its node context menu', async () => {
      await context(nodes[1]); await action('解除绑定并删除 Map 笔记…');
      await page.getByRole('button', { name: '解除绑定并删除', exact: true }).click();
    });
    const cleared = await t.until(readBinding(nodes[1]), value => value?.kind === 'none', 'Confirmed detached note unbind did not persist');
    await pane.waitFor({ state: 'hidden' });
    await t.action('Undo the detached note unbind from the actual Map canvas', async () => {
      await page.locator('.map-canvas').focus(); await page.keyboard.press('ControlOrMeta+z');
    });
    const restored = await t.until(readBinding(nodes[1]), value => value?.mapNoteId === detached.mapNoteId, 'Undo did not restore the same detached note identity');
    t.evidence('node_context_bindings', { linked, detached, cleared, restored });
  }},
  { id: 'G06', title: 'Map context position, repeated creation, rename keyboard focus and drag cancellation', async run(t) {
    const { page, id, nodes } = await mapFixture(t);
    const canvas = page.locator('.map-canvas');
    const field = page.getByRole('textbox', { name: '节点标题', exact: true });
    const view = await observedTransform(page, nodes[0]);
    const point = { x: Math.round(view.canvas.width * 0.74), y: Math.round(view.canvas.height * 0.18) };
    await t.action('Create a node at an off-center canvas context click', async () => {
      await canvas.click({ button: 'right', position: point });
      await page.locator('.map-popover').getByRole('button', { name: '新建节点', exact: true }).click();
      await field.fill('At cursor'); await field.press('Enter');
    });
    const graph = await t.until(() => topology(t, id), value => value.nodes.some(node => node.title === 'At cursor'), 'Context node did not save');
    const node = graph.nodes.find(value => value.title === 'At cursor');
    const actual = await observedTransform(page, node);
    t.assert(Math.abs(actual.left - point.x) < 2 && Math.abs(actual.top - point.y) < 2, 'Context menu ignored the pointer location');
    await t.action('Reopen and cancel the node title, then abort an in-progress node drag', async () => {
      await page.keyboard.press('F2'); await field.fill('Cancelled'); await field.press('Escape');
      await field.waitFor({ state: 'hidden' });
      t.assert(await canvas.evaluate(el => document.activeElement === el), 'Canvas did not recover focus after Escape');
      const x = actual.canvas.x + actual.left, y = actual.canvas.y + actual.top;
      await page.mouse.move(x,y); await page.mouse.down();
      await page.mouse.move(x-96, y+80, { steps: 8 }); await page.keyboard.press('Escape'); await page.mouse.up();
    });
    await t.flush(page);
    t.assert(same((await topology(t,id)).nodes, graph.nodes), 'Cancelled gesture or rename changed saved graph');
    const reverted = await observedTransform(page, node);
    t.assert(Math.abs(reverted.left - actual.left) < 1 && Math.abs(reverted.top - actual.top) < 1, 'Cancelled drag left a stale preview');
    await t.action('Double-click empty space just under a card without overlapping it', async () => {
      const card = await mapNode(page, nodes[0].id).boundingBox();
      await page.mouse.dblclick(card.x + card.width / 2, card.y + card.height + 9);
      await field.fill('Below'); await field.press('Enter');
    });
    await t.action('Create four more nodes with the toolbar and check they remain readable', async () => {
      for (const title of ['One','Two','Three','Four']) {
        await page.locator('.map-header').getByRole('button', { name: '新建节点', exact: true }).click();
        await field.fill(title); await field.press('Enter');
      }
    });
    const saved = await t.until(() => topology(t, id), value => value.nodes.length === 8 && value.nodes.some(node => node.title === 'Four'), 'Rapid node creation lost an edit');
    const fresh = await reloadMap(t, id);
    const boxes = await fresh.locator('.map-node').evaluateAll(cards => cards.map(el => el.getBoundingClientRect().toJSON()));
    t.assert(boxes.every((box, i) => boxes.slice(i+1).every(other => box.right <= other.left || box.left >= other.right ||
      box.bottom <= other.top || box.top >= other.bottom)), 'New nodes overlap after reload');
    t.evidence('node_positions_after_reload', saved.nodes.map(({ title,x,y }) => ({title,x,y})));
  }},
];
