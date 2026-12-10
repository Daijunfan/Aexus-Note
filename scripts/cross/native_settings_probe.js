/* Run with the isolated, hidden debug audit environment. Both real webviews run this script. */
(async function nativeSettingsProbe() {
  const tauri = window.__TAURI_INTERNALS__;
  const label = tauri.metadata.currentWindow.label;
  const invoke = (command, args) => tauri.invoke(command, args);
  const request = (operation, payload = {}) => invoke('request', { operation, payload });
  const windows = () => invoke('plugin:window|get_all_windows');
  const settingsEvent = 'aexus://audit-settings-ready';
  const expect = (condition, description) => {
    if (!condition) throw new Error(description);
  };
  const wait = async (condition, description) => {
    const deadline = Date.now() + 12000;
    while (Date.now() < deadline) {
      const result = await condition();
      if (result) return result;
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    throw new Error('Timed out: ' + description);
  };
  const assertHidden = async name => {
    expect(await invoke('plugin:window|is_visible', { label: name }) === false, name + ' became visible');
  };
  try {
    await assertHidden(label);
    if (label === 'settings') {
      const pane = await wait(() => document.querySelector('main.ax-settings-window'), 'native Settings scene');
      expect(!document.querySelector('.ax-app, .ax-dialog-backdrop'), 'Settings rendered within the workspace');
      const tabs = await wait(() => {
        const candidates = [...pane.querySelectorAll('[role=tab]')];
        return candidates[0]?.textContent.trim() === 'General' && candidates;
      }, 'localized Settings tabs');
      expect(tabs.map(tab => tab.textContent.trim()).join(',') === 'General,Editor,Lock,Data', 'Wrong Settings tab order');
      for (const tab of [...tabs.slice(1), tabs[0]]) {
        tab.click();
        await wait(() => tab.getAttribute('aria-selected') === 'true'
          && pane.querySelector('[role=tabpanel]')?.getAttribute('aria-labelledby') === tab.id, 'activate ' + tab.textContent);
      }
      const dark = await wait(() => [...pane.querySelectorAll('button[role=radio]')]
        .find(button => button.textContent.trim() === 'Dark'), 'Theme selector');
      dark.click();
      await wait(() => dark.getAttribute('aria-checked') === 'true'
        && document.documentElement.dataset.resolvedTheme === 'dark', 'Settings appearance update');
      tabs[2].click();
      const setPassword = await wait(() => [...pane.querySelectorAll('button')]
        .find(button => button.textContent.trim() === 'Set Password…'), 'Settings password action');
      setPassword.click();
      await assertHidden('settings');
      await invoke('plugin:event|emit_to', {
        target: { kind: 'AnyLabel', label: 'main' }, event: settingsEvent, payload: true,
      });
      return;
    }
    expect(label === 'main', 'Unexpected audit webview');
    const status = await request('status');
    expect(/(?:^|[\\/])aexus-cross-manager-[^\\/]+[\\/]/.test(status.databasePath), 'Expected the isolated audit database');
    await request('settings.update', { language: 'en', appearance: 'light' });
    let childVerified = false;
    await invoke('plugin:event|listen', {
      target: { kind: 'Any' }, event: settingsEvent,
      handler: tauri.transformCallback(event => { childVerified = event.payload === true; }),
    });
    const open = await wait(() => document.querySelector('.ax-rail-utility[aria-label="Settings"]'), 'Settings launcher');
    open.click();
    await wait(async () => (await windows()).includes('settings'), 'create native Settings window');
    open.click();
    await wait(() => childVerified, 'Settings webview interactions');
    expect((await windows()).filter(name => name === 'settings').length === 1, 'Repeated Settings launches created extra windows');
    expect(!document.querySelector('.ax-settings-dialog'), 'Settings left an in-workspace modal');
    await wait(() => document.documentElement.dataset.resolvedTheme === 'dark', 'main window appearance propagation');
    const password = await wait(() => document.querySelector('#ax-password-form'), 'password prompt in the main workspace');
    const cancel = [...password.closest('[role=dialog]').querySelectorAll('button')].find(button => button.textContent.trim() === 'Cancel');
    expect(cancel, 'Main password dialog has no Cancel action');
    cancel.click();
    const previousNote = document.querySelector('.ax-note-editor')?.dataset.noteId;
    const newNote = await wait(() => document.querySelector('.ax-toolbar button[aria-label^="New Note"]'), 'main toolbar New Note');
    newNote.click();
    await wait(() => {
      const id = document.querySelector('.ax-note-editor')?.dataset.noteId;
      return id && id !== previousNote;
    }, 'create a note while Settings remains open');
    await assertHidden('settings');
    await assertHidden('main');
    await invoke('plugin:window|close', { label: 'settings' });
    await wait(async () => !(await windows()).includes('settings'), 'Settings window close');
    expect((await request('settings.get')).appearance === 'dark', 'Appearance was not persisted');
    await invoke('audit_report', { result: { ok: true, stage: 'native-settings-window', checks: [
      'independent-hidden-window', 'window-reuse', 'four-tabs', 'appearance-persistence-and-propagation',
      'password-prompt-returns-to-main', 'main-remains-usable', 'native-close',
    ] } });
  } catch (error) {
    await invoke('audit_report', { result: { ok: false, stage: 'native-settings-window', label, error: String(error) } });
  }
})();
