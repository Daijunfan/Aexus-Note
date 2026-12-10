import { randomUUID } from 'node:crypto';

export const topology = (t, id) => t.rpc('topology.get', { id });
export const mapNode = (page, id) => page.locator('.map-node[data-node-id="' + id + '"]');
export async function mapFixture(t, { edge = false } = {}) {
  const nodes = [
    { id: randomUUID().toUpperCase(), code: 'qaA', title: t.prefix + '-A', x: -230, y: -95, colorHex: '#007AFF', noteBinding: { kind: 'none' } },
    { id: randomUUID().toUpperCase(), code: 'qaB', title: t.prefix + '-B', x: 230, y: 95, colorHex: '#34C759', noteBinding: { kind: 'none' } },
  ];
  const edges = edge ? [{ id: randomUUID().toUpperCase(), sourceNodeId: nodes[0].id, targetNodeId: nodes[1].id, label: t.prefix + '-edge',
    style: 'solid', arrowStyle: 'directed', colorHex: null }] : [];
  const value = await t.rpc('topology.create', { title: t.prefix, nodes, edges }, 'prerequisite_real_graph_for_pointer_navigation_UI');
  t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'topology', id: value.id });
  const page = await reloadMap(t, value.id);
  return { page, id: value.id, value, nodes, edges };
}
export async function reloadMap(t, id) {
  const page = await t.newPage(); await t.navigate(page, 'map', id);
  const value = await topology(t, id);
  await page.locator('.map-canvas').waitFor();
  for (const node of value.nodes) await mapNode(page, node.id).waitFor();
  await page.getByRole('button', { name: '适应画布', exact: true }).click();
  t.evidence('fresh_context_map_reload', { id, updatedAt: value.updatedAt, nodeIds: value.nodes.map(node => node.id) });
  return page;
}
export async function observedTransform(page, node) {
  const result = await mapNode(page, node.id).evaluate(element => {
    const root = element.closest('.map-canvas');
    const canvas = root.getBoundingClientRect(), box = element.getBoundingClientRect();
    // A parent's camera transform changes screen geometry without touching a card's
    // inline world coordinates. The fixed-width card provides an independent ruler.
    const edge = root.querySelector('.map-edges > g > path[fill="none"]')?.getBoundingClientRect();
    return { zoom: box.width / element.offsetWidth,
      left: box.left + box.width / 2 - canvas.left, top: box.top + box.height / 2 - canvas.top,
      edge: edge ? { x: edge.left + edge.width / 2 - canvas.left, y: edge.top + edge.height / 2 - canvas.top,
        width: edge.width, height: edge.height } : null,
      canvas: { x: canvas.x, y: canvas.y, width: canvas.width, height: canvas.height },
      box: { x: box.x, y: box.y, width: box.width, height: box.height } };
  });
  if (![result.zoom, result.left, result.top].every(Number.isFinite) || result.zoom <= 0) throw new Error('Actual rendered node transform is invalid');
  return { ...result, offsetX: result.left - node.x * result.zoom, offsetY: result.top - node.y * result.zoom };
}
export async function pointerDrag(page, source, target) {
  await page.mouse.move(source.x, source.y); await page.mouse.down();
  await page.mouse.move(target.x, target.y, { steps: 10 }); await page.mouse.up();
}
export async function connect(t, page, sourceId, targetId = null, point = null) {
  const source = await mapNode(page, sourceId).getByRole('button', { name: '拖动连接节点', exact: true }).boundingBox();
  const target = targetId ? await mapNode(page, targetId).boundingBox() : null;
  if (!source || (!target && !point)) throw new Error('Actual connector/target is not visible');
  const end = target ? { x: target.x + target.width / 2, y: target.y + target.height / 2 } : point;
  await t.action('Drag actual Map connection handle to ' + (targetId ? 'an existing node' : 'empty canvas'), () =>
    pointerDrag(page, { x: source.x + source.width / 2, y: source.y + source.height / 2 }, end));
}
