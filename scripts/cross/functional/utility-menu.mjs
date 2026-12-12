import { button, fixtureNote, primary } from './utility-helpers.mjs';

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
    const settings = await t.rpc('settings.get');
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
        t.assert(await panel.evaluate(e => e.contains(document.activeElement)), 'Drawer did not receive keyboard focus');
        await page.keyboard.press('Tab');
        t.assert(!await page.locator('.ax-sidebar-host :focus, .ax-detail :focus, .ax-rail-host :focus, .ax-sidebar-resizer:focus').count(),
          'Tab moved behind the inspector scrim');
        await page.keyboard.press('Escape');
        await panel.waitFor({ state: 'detached' });
        t.assert(await inspector.getAttribute('aria-pressed') === 'false', 'Drawer did not dismiss');
        t.assert(await inspector.evaluate(e => e === document.activeElement), 'Escape lost the inspector trigger');
        await page.emulateMedia({ reducedMotion: 'reduce' });
        await t.clickVisibleCenter(page, inspector);
        await panel.waitFor();
        t.assert(await panel.evaluate(e => parseFloat(getComputedStyle(e).animationDuration) === 0),
          'Reduced motion did not disable panel travel');
        await page.keyboard.press('Escape');
        await panel.waitFor({ state: 'detached' });
      });
      await t.action('Drag below 100% zoom, then shrink from the visible edge of a narrow window', async () => {
        const mod = await primary(page);
        await page.keyboard.press(mod + '+-');
        await page.keyboard.press(mod + '+-');
        await t.until(() => t.rpc('settings.get'), v => v.zoomScale === 0.8, 'Zoom did not reach 80%');
        const start = await sidebar.boundingBox();
        const x = start.x + start.width - 2;
        await page.mouse.move(x, 180);
        await page.mouse.down();
        await page.mouse.move(x + 35, 180, { steps: 5 });
        const live = await t.until(() => sidebar.boundingBox(), b => b.width === start.width + 35, 'Scaled divider did not follow the pointer');
        await page.mouse.up();
        const saved = await t.until(() => t.rpc('settings.get'), v => Math.round(v.sidebarWidth * 0.91) === live.width,
          'Scaled divider saved the wrong logical width');
        t.assert((await sidebar.boundingBox()).width === live.width, 'Scaled divider jumped on release');
        await page.setViewportSize({ width: 700, height: 610 });
        const capped = await t.until(() => sidebar.boundingBox(), b => b.width < live.width, 'Sidebar did not adapt to the narrow viewport');
        const separator = page.getByRole('separator', { name: '调整侧边栏宽度' });
        await separator.press('ArrowRight');
        await t.flush(page);
        t.assert((await t.rpc('settings.get')).sidebarWidth === saved.sidebarWidth, 'Blocked movement overwrote the saved width');
        await separator.press('ArrowLeft');
        await t.until(() => sidebar.boundingBox(), b => b.width === capped.width - 10, 'First left arrow did not move the visible edge');
        t.evidence('scaled_sidebar_resize', { start: start.width, live: live.width, saved: saved.sidebarWidth, capped: capped.width });
      });
    } finally {
      await page.mouse.up();
      await page.setViewportSize(original);
      await t.rpc('settings.update', { sidebarWidth: settings.sidebarWidth, zoomScale: settings.zoomScale });
    }
  },
};
