import * as fs from 'node:fs/promises';
import path from 'node:path';
import { inflateRawSync } from 'node:zlib';
import { array, sha } from './runtime.mjs';

export const canvas = (t, id) => t.rpc('canvas.get', { id });
export async function frameFor(page) {
  const element = await page.locator('iframe.pad-drawio-frame').elementHandle();
  const frame = await element?.contentFrame();
  if (!frame) throw new Error('Actual offline Draw.io iframe is unavailable');
  return frame;
}
export async function padReady(t, page, title) {
  await page.locator('.pad-workspace-header h2', { hasText: title }).waitFor();
  await page.locator('.pad-loading-cover').waitFor({ state: 'hidden', timeout: Math.max(t.h.args.timeout, 30000) });
  // The code split can move shape buttons into a menu. Select is present at every width.
  await t.until(() => page.getByRole('toolbar', { name: '画布工具', exact: true }).getByRole('button', { name: '选择', exact: true }).isEnabled(),
    Boolean, 'Actual offline Draw.io frame never became interactive', Math.max(t.h.args.timeout, 30000));
  const frame = await frameFor(page), url = new URL(frame.url());
  t.assert(['127.0.0.1', 'localhost'].includes(url.hostname) && /drawio/i.test(url.pathname), 'Draw.io is not served from actual local offline resources');
  await frame.locator('.geDiagramContainer svg').first().waitFor({ state: 'visible' });
  t.evidence('real_offline_iframe', { url: frame.url(), title, svgCount: await frame.locator('.geDiagramContainer svg').count() });
  return frame;
}
export async function newPad(t) {
  const page = await t.newPage(); await t.navigate(page, 'pad', null);
  const before = new Set(array(await t.rpc('canvas.list')).map(value => value.id));
  await t.action('Create actual Node Flow through the Pad header menu', async () => {
    await t.clickVisibleCenter(page, page.getByRole('button', { name: '更多节点流图操作', exact: true }));
    await t.clickVisibleCenter(page, page.getByRole('menuitem', { name: '新建节点流图', exact: true }));
    await page.getByRole('textbox', { name: '新建节点流图', exact: true }).fill(t.prefix);
    await page.locator('.pad-modal').getByRole('button', { name: '创建', exact: true }).click();
  });
  const id = await t.until(() => t.selected(page), value => typeof value === 'string' && !before.has(value), 'Actual Pad creation did not select a new ID');
  let value = await canvas(t, id);
  await padReady(t, page, value.title);
  if (value.autoBindNewNodes) {
    await t.action('Disable automatic note creation through the actual Pad menu for isolated canvas testing', async () => {
      await page.getByRole('button', { name: '更多节点流图操作', exact: true }).click();
      await page.getByRole('menuitemcheckbox', { name: '关闭自动创建笔记', exact: true }).click();
    });
    value = await t.until(() => canvas(t, id), value => value.autoBindNewNodes === false, 'Explicit Pad test setup did not persist auto-bind preference');
  }
  t.h.created.push({ case: t.result.id, engine: t.engine, kind: 'canvas', id });
  return { page, id, value };
}
export async function reloadPad(t, id) {
  const page = await t.newPage(); await t.navigate(page, 'pad', id);
  const value = await canvas(t, id); await padReady(t, page, value.title);
  t.evidence('fresh_context_pad_reload', { id, updatedAt: value.updatedAt }); return page;
}
export async function codePanel(t, page) {
  if (!await page.locator('.pad-code-editor').count()) {
    await t.action('Open actual Canvas DSL split pane', () => t.clickVisibleCenter(page, page.getByRole('button', { name: '画布代码 (DSL)', exact: true })));
  }
  const editor = page.getByRole('textbox', { name: '画布 DSL 代码', exact: true });
  await t.until(() => editor.inputValue(), value => value.startsWith('aexus-canvas v1'), 'Real XML to DSL projection did not populate the actual editor');
  return editor;
}
export async function applyDSL(t, page, source) {
  const editor = await codePanel(t, page);
  await t.action('Type real Canvas DSL and apply through the actual validation-gated button', async () => {
    await editor.fill(source);
    const apply = page.getByRole('button', { name: '应用到画布', exact: true });
    await t.until(() => apply.isEnabled(), Boolean, 'Actual DSL never passed validation');
    await apply.click();
  });
}
export async function xmlFacts(page, xml) {
  const pages = await page.evaluate(source => {
    const doc = new DOMParser().parseFromString(source, 'application/xml');
    if (doc.querySelector('parsererror')) throw new Error('Independent XML parser rejected persisted/exported XML');
    const diagrams = [...doc.querySelectorAll('diagram')];
    if (!diagrams.length) return [{ id: '', name: '', xml: source, compressed: false }];
    return diagrams.map(node => ({ id: node.getAttribute('id'), name: node.getAttribute('name'),
      xml: node.querySelector('mxGraphModel') ? new XMLSerializer().serializeToString(node.querySelector('mxGraphModel')) : node.textContent,
      compressed: !node.querySelector('mxGraphModel') }));
  }, xml);
  const output = [];
  for (const value of pages) {
    const source = value.compressed ? decodeURIComponent(inflateRawSync(Buffer.from(value.xml.trim(), 'base64')).toString('utf8')) : value.xml;
    output.push(await page.evaluate(({ source, id, name }) => {
      const doc = new DOMParser().parseFromString(source, 'application/xml');
      if (doc.querySelector('parsererror')) throw new Error('Independent page XML parser rejected the graph model');
      const cells = [...doc.querySelectorAll('mxCell')].map(cell => {
        const parent = cell.parentElement, wrapper = parent && !['root', 'mxGraphModel'].includes(parent.tagName) ? parent : null;
        const geometry = cell.querySelector('mxGeometry');
        return { id: wrapper?.getAttribute('id') || cell.getAttribute('id'), value: wrapper?.getAttribute('label') || cell.getAttribute('value') || '',
          parentId: cell.getAttribute('parent'), vertex: cell.getAttribute('vertex') === '1', edge: cell.getAttribute('edge') === '1', source: cell.getAttribute('source'), target: cell.getAttribute('target'),
          style: cell.getAttribute('style') || '', geometry: geometry ? Object.fromEntries([...geometry.attributes].map(attr => [attr.name, attr.value])) : null,
          wrapper: wrapper ? Object.fromEntries([...wrapper.attributes].map(attr => [attr.name, attr.value])) : null };
      });
      return { id, name, vertices: cells.filter(cell => cell.vertex), edges: cells.filter(cell => cell.edge), cells };
    }, { source, id: value.id, name: value.name }));
  }
  return output;
}
export const vertices = pages => pages.flatMap(page => page.vertices);
export const edges = pages => pages.flatMap(page => page.edges);
export async function download(t, page, label, click) {
  const waiting = page.waitForEvent('download');
  await t.action('Download actual ' + label + ' through product export UI', click);
  const file = await waiting, error = await file.failure();
  t.assert(!error, 'Actual export download failed: ' + error);
  const name = path.basename(file.suggestedFilename()).replace(/[^a-z0-9_.-]/gi, '_');
  const directory = path.join(t.h.output, 'downloads'); await fs.mkdir(directory, { recursive: true });
  const target = path.join(directory, t.engine + '-' + t.result.id + '-' + name);
  await file.saveAs(target);
  const bytes = await fs.readFile(target);
  t.evidence('real_download', { label, path: target, size: bytes.length, sha256: sha(bytes) });
  return bytes.toString('utf8');
}
