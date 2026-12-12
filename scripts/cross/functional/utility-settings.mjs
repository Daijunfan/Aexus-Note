import { button, fixtureNote, noteEditor, primary, uiRPC } from './utility-helpers.mjs';
const setting = (t, key, expected) => t.until(async () => (await t.rpc('settings.get'))[key],
  v => v === expected, key + ' was not durably saved to ' + expected);
const dialog = page => page.locator('.ax-settings-dialog');
const visual = (page, id) => noteEditor(page, id).evaluate(node => {
  const root = document.documentElement;
  return { appearance: root.dataset.resolvedTheme,
    accent: getComputedStyle(root).getPropertyValue('--notes-accent').trim().toUpperCase(),
    font: parseFloat(getComputedStyle(node.querySelector('.ax-editor-paragraph')).fontSize),
    zoom: parseFloat(getComputedStyle(node).getPropertyValue('--ax-editor-zoom')),
    language: root.lang };
});
export const U11 = {
  id: 'U11', title: 'Settings shortcuts, theme/locale, accent, editor font and persisted zoom',
  async run(t) {
    t.result.scope = 'Preferences and live browser styles only. No native picker, backup restore, database opening, OS authentication or real OS menus.';
    const old = await t.rpc('settings.get');
    // Start one keyboard step below the target independently of earlier editor cases.
    await t.rpc('settings.update', { zoomScale: 1 }, 'explicit_isolated_test_setup');
    const source = await fixtureNote(t, 'typography');
    const page = await t.reloadNote(source.id, source.title);
    const before = await visual(page, source.id), panel = dialog(page), mod = await primary(page);
    t.evidence('before_settings_UI', before);
    const blue = old.accentColorHex?.toUpperCase() !== '#007AFF';
    const accent = blue ? '#007AFF' : '#34C759';
    try {
      await t.action('Switch to English and back through Settings, then choose Dark and a distinct accent', async () => {
        await button(page, '偏好设置').click();
        await panel.getByRole('radio', { name: 'English', exact: true }).click();
        await setting(t, 'language', 'en');
        await panel.getByRole('tab', { name: 'General', exact: true }).waitFor();
        await panel.getByRole('radio', { name: '简体中文', exact: true }).click();
        await setting(t, 'language', 'zhHans');
        await panel.getByRole('radio', { name: '深色', exact: true }).click();
        await setting(t, 'appearance', 'dark');
        await button(panel.locator('.ax-settings-accents'), blue ? '蓝色' : '绿色').click();
        await setting(t, 'accentColorHex', accent);
      });
      await t.action('Switch between Data and Editor tabs with actual platform keyboard shortcuts', async () => {
        await page.keyboard.press(mod + '+4');
        await panel.getByRole('tab', { name: '数据与备份', selected: true }).waitFor();
        await button(panel, '创建备份…').waitFor();
        await page.keyboard.press(mod + '+2');
        await panel.getByRole('tab', { name: '编辑器', selected: true }).waitFor();
      });
      await t.action('Increase body size and zoom with actual slider keyboard controls', async () => {
        await panel.getByRole('slider', { name: '正文字号' }).press('End');
        await setting(t, 'defaultFontSize', 28);
        await panel.getByRole('slider', { name: '工作区缩放' }).press('ArrowRight');
        await setting(t, 'zoomScale', 1.05);
      });
      await t.capture(page, 'settings-editor-dark');
      await button(panel, '关闭').click(); await panel.waitFor({ state: 'hidden' });
      await uiRPC(t, 'settings.update', e => e.payload.appearance === 'dark');
      const predicate = v => v.appearance === 'dark' && v.accent === accent && v.zoom === 1.05 &&
        v.font > before.font && v.language.toLowerCase().startsWith('zh');
      const changed = await t.until(() => visual(page, source.id), predicate, 'Editor did not apply saved appearance and typography');
      const fresh = await t.reloadNote(source.id, source.title);
      const reloaded = await t.until(() => visual(fresh, source.id),
        value => predicate(value) && Math.abs(value.font - changed.font) < .01, 'Fresh context failed to restore theme, accent, font or zoom');
      t.evidence('actual_settings_UI', { changed, reloaded });
      await t.capture(fresh, 'preferences-reloaded');
    } finally {
      const restore = Object.fromEntries(['appearance', 'accentColorHex', 'language', 'defaultFontSize', 'zoomScale'].map(k => [k, old[k]]));
      await t.rpc('settings.update', restore, 'restore_isolated_appearance_and_locale_after_UI_assertions');
      const current = await t.rpc('settings.get');
      t.assert(Object.entries(restore).every(([k, v]) => v === current[k]), 'Isolated preference cleanup was incomplete');
    }
  },
};
