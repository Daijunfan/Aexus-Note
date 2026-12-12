import { button, fixtureNote } from './utility-helpers.mjs';

export const U13 = {
  id: 'U13', title: 'Overflow menu stays inside a short viewport and keyboard focus reaches both ends',
  async run(t) {
    const source = await fixtureNote(t, 'bounded-menu');
    const page = await t.reloadNote(source.id, source.title);
    const original = page.viewportSize();
    const trigger = button(page, '更多操作');
    const menu = page.getByRole('menu', { name: '更多操作', exact: true });
    const measure = () => menu.evaluate(root => {
      const items = [...root.querySelectorAll('button:not(:disabled)')];
      const item = document.activeElement;
      const a = root.getBoundingClientRect(), b = item.getBoundingClientRect();
      const hit = document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2);
      return {
        bounded: a.left >= 0 && a.top >= 0 && a.right <= innerWidth && a.bottom <= innerHeight,
        focused: items.indexOf(item), count: items.length,
        reachable: b.top >= a.top - 1 && b.bottom <= a.bottom + 1 && item.contains(hit),
        overflowing: root.scrollHeight > root.clientHeight, scrollTop: root.scrollTop,
      };
    });
    try {
      await page.setViewportSize({ width: 1060, height: 420 });
      await t.action('Open with the keyboard and inspect the last and first enabled actions', async () => {
        await trigger.press('ArrowDown');
        await menu.waitFor();
        await page.keyboard.press('End');
        const end = await t.until(measure, v => v.count > 2 && v.focused === v.count - 1 &&
          v.bounded && v.overflowing && v.reachable && v.scrollTop > 0, 'Last item was clipped or inaccessible');
        await page.setViewportSize({ width: 918, height: 335 });
        const resized = await t.until(measure, v => v.bounded && v.focused === v.count - 1 && v.reachable,
          'Resize lost the focused item or the popup escaped the viewport');
        await page.keyboard.press('Home');
        const home = await t.until(measure, v => v.focused === 0 && v.reachable &&
          v.bounded && v.scrollTop < end.scrollTop, 'First enabled item remained offscreen');
        t.evidence('bounded_menu', { home, end, resized });
        await page.keyboard.press('Escape');
        await menu.waitFor({ state: 'hidden' });
        t.assert(await trigger.evaluate(el => el === document.activeElement), 'Escape did not restore trigger focus');
      });
    } finally {
      await page.setViewportSize(original);
    }
  },
};

export const U14 = {
  id: 'U14', title: 'Live sidebar resize, reversible inspector motion and narrow-window focus',
  async run(t) {
    const note = await fixtureNote(t, 'panel-motion');
    const page = await t.reloadNote(note.id, note.title);
    const toolbar = page.locator('.ax-toolbar');
    const inspector = button(toolbar, /^切换右侧检查器/);
    const panel = page.locator('.ax-inspector-host');
    const sidebar = page.locator('.ax-sidebar-host');
    const original = page.viewportSize();
    const bounds = await sidebar.boundingBox();
    try {
      await t.action('Resize without saving during the gesture, then release', async () => {
        const from = t.result.rpc.length;
        const x = bounds.x + bounds.width - 2;
        await page.mouse.move(x, 180);
        await page.mouse.down();
        await page.mouse.move(x + 48, 180, { steps: 6 });
        const live = await t.until(() => sidebar.boundingBox(), b => Math.abs(b.width - bounds.width - 48) <= 1,
          'Sidebar did not follow the pointer');
        t.assert(!t.result.rpc.slice(from).some(r => r.operation === 'settings.update' && r.payload.sidebarWidth),
          'Dragging wrote intermediate widths to the store');
        await page.mouse.up();
        await t.until(() => t.rpc('settings.get'), v => v.sidebarWidth === Math.round(live.width), 'Width was not persisted');
      });
      await t.action('Toggle the dock, resize to a drawer and dismiss with Escape', async () => {
        await page.setViewportSize({ width: 1440, height: 900 });
        if (await inspector.getAttribute('aria-pressed') !== 'true') await t.clickVisibleCenter(page, inspector);
        await page.locator('.ax-inspector-host:not(.ax-inspector-drawer)').waitFor();
        await t.clickVisibleCenter(page, inspector);
        await t.clickVisibleCenter(page, inspector);
        await page.locator('.ax-inspector-host:not([inert]) .ax-note-inspector').waitFor();
        await page.setViewportSize({ width: 900, height: 610 });
        await page.locator('.ax-inspector-drawer').waitFor();
        await page.keyboard.press('Escape');
        await panel.waitFor({ state: 'detached' });
        t.assert(await inspector.getAttribute('aria-pressed') === 'false', 'Drawer did not dismiss');
        await page.emulateMedia({ reducedMotion: 'reduce' });
        await t.clickVisibleCenter(page, inspector);
        await panel.waitFor();
        t.assert(await panel.evaluate(e => parseFloat(getComputedStyle(e).animationDuration) === 0),
          'Reduced motion did not disable panel travel');
        await page.keyboard.press('Escape');
        await panel.waitFor({ state: 'detached' });
      });
    } finally {
      await page.mouse.up();
      await page.setViewportSize(original);
      await t.rpc('settings.update', { sidebarWidth: Math.round(bounds.width) });
    }
  },
};
