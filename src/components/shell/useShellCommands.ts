import { useEffect, useRef } from 'react';
import { invoke, isTauri } from '@tauri-apps/api/core';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { initializeDesktopIntegration } from '../../api/native';
import { dispatchWorkspaceCommand, isWorkspaceInert, registerWorkspaceCommand, useWorkspaceStore, withWorkspaceWriteBarrier } from '../../store';
import { isMac, isTextInput, message, primaryKey } from '../common/models';
import { isEnglishDocument } from '../common/useLanguage';

export type ShellCommand = () => void | boolean | Promise<void | boolean>;
const overlayCommands = new Set(['edit.link', 'edit.searchEverything', 'file.quickOpen', 'help.shortcuts', 'help.welcome', 'view.inspector', 'view.ai']);
function isWorkspaceOverlay(dialog: Element) {
  return dialog.matches('.ax-search-dialog, .ax-shortcut-dialog');
}

export function useSaveShortcut(onError: (message: string) => void) {
  useEffect(() => {
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || event.repeat || isWorkspaceInert() || !primaryKey(event) || event.altKey || event.shiftKey
        || document.querySelector('[role="dialog"][aria-modal="true"]')) return;
      if (event.key.toLowerCase() === 's') {
        event.preventDefault();
        void withWorkspaceWriteBarrier(() => undefined).catch((failure: unknown) => onError(message(failure)));
      }
    };
    window.addEventListener('keydown', keydown);
    return () => window.removeEventListener('keydown', keydown);
  }, [onError]);
}

export function useShellCommands(handlers: Record<string, ShellCommand>, onError: (message: string) => void) {
  const current = useRef(handlers); current.current = handlers;
  const report = useRef(onError); report.current = onError;
  const names = Object.keys(handlers).sort().join('|');
  useEffect(() => {
    const releases = names.split('|').filter(Boolean).map((id) => registerWorkspaceCommand(id, () => {
      const dialog = document.querySelector('[aria-modal="true"]');
      if (dialog && !(isWorkspaceOverlay(dialog) && overlayCommands.has(id))) {
        if (id === 'edit.undo' || id === 'edit.redo') { document.execCommand(id === 'edit.undo' ? 'undo' : 'redo'); return true; }
        return true;
      }
      return current.current[id]?.();
    }, { priority: -10 }));
    return () => releases.forEach((release) => release());
  }, [names]);
  useEffect(() => {
    let live = true, release: (() => void) | undefined;
    void initializeDesktopIntegration({
      onError: (error) => report.current(error.message),
      onUnhandledCommand: (id) => {
        if (id === 'edit.undo' || id === 'edit.redo') return;
        const english = isEnglishDocument();
        report.current(english ? 'This action is unavailable in the current view.' : '此操作在当前视图暂不可用。');
      },
    }).then((dispose) => { if (live) release = dispose; else dispose(); }).catch((error: unknown) => report.current(String(error)));
    return () => { live = false; release?.(); };
  }, []);
  useEffect(() => {
    const run = (id: string) => {
      if (id === 'app.quit' && isTauri()) {
        void invoke('dispatch_menu_command', { id }).catch((error: unknown) => report.current(String(error)));
        return;
      }
      void dispatchWorkspaceCommand(id).catch((error: unknown) => report.current(String(error)));
    };
    const desktop = isTauri();
    const hasNativeMenu = desktop && (isMac() || (() => {
      try { return getCurrentWindow().label === 'main'; } catch { return true; }
    })());
    const keydown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || isWorkspaceInert()) return;
      const state = useWorkspaceStore.getState(), key = event.key.toLowerCase();
      const primaryOnly = primaryKey(event) && !event.altKey && (isMac() ? !event.ctrlKey : !event.metaKey);
      const zoom = key === '=' || key === '+' || event.code === 'Equal' || event.code === 'NumpadAdd' ? 'view.zoomIn'
        : key === '-' || key === '_' || event.code === 'Minus' || event.code === 'NumpadSubtract' ? 'view.zoomOut'
        : key === '0' && (!event.shiftKey || event.code === 'Numpad0') ? 'view.actualSize' : undefined;
      // The unshifted main keys use the existing native View menu accelerators.
      if (primaryOnly && zoom && (!hasNativeMenu || event.shiftKey || event.code.startsWith('Numpad'))) {
        event.preventDefault(); run(zoom); return;
      }
      if (!isMac() && primaryOnly && !event.shiftKey && key === 'y' && !isTextInput(event.target)) {
        event.preventDefault(); run('edit.redo'); return;
      }
      // On Windows, disabled Win32 menu accelerators and unmapped browser shortcuts
      // fall through to WebView2's built-in Find / Find Next / Print / View Source UI.
      if (!isMac() && primaryOnly) {
        if (key === 'g') { event.preventDefault(); return; }
        const modalOpen = Boolean(document.querySelector('[aria-modal="true"]'));
        if (!event.shiftKey && (key === 'f' || key === 'p' || key === 'u')) {
          const inRichEditor = event.target instanceof HTMLElement && Boolean(event.target.closest('.ax-note-editor, .ax-rich-block, [contenteditable="true"]'));
          if (hasNativeMenu || modalOpen || (key === 'u' && !inRichEditor)) {
            event.preventDefault(); return;
          }
        }
      }
      if (event.repeat) return;
      // Global Cmd+J / Ctrl+J toggles the Right AI Sidebar everywhere (Notes, Pad, Map, editors).
      if (primaryOnly && !event.shiftKey && (key === 'j' || event.code === 'KeyJ')) {
        const blockingModal = document.querySelector('[aria-modal="true"]');
        if (!blockingModal || isWorkspaceOverlay(blockingModal)) {
          event.preventDefault();
          run('view.ai');
          return;
        }
      }
      // Global Ctrl+1..6 (Mac) or Ctrl+Alt+1..6 (Win/Linux) switches primary views (Notes/Pad/Map/Attachments/Tags/Trash).
      const pillarSwitch = isMac()
        ? event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey
        : event.ctrlKey && event.altKey && !event.metaKey && !event.shiftKey;
      if (pillarSwitch && ['1', '2', '3', '5'].includes(key) && !document.querySelector('[aria-modal="true"]')) {
        event.preventDefault();
        run(({ '1': 'view.notes', '2': 'view.pad', '3': 'view.map', '5': 'view.tags' } as Record<string, string>)[key]);
        return;
      }
      if (event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey && (key === 'n' || event.code === 'KeyN')
        && !isTextInput(event.target) && !document.querySelector('[aria-modal="true"]')) {
        event.preventDefault(); run('file.newPage'); return;
      }
      if (!isMac() && event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey
        && (key === 'arrowleft' || key === 'arrowright') && !document.querySelector('[aria-modal="true"]')) {
        event.preventDefault(); run(key === 'arrowleft' ? 'view.back' : 'view.forward'); return;
      }
      if (hasNativeMenu) return;
      const dialog = document.querySelector('[aria-modal="true"]');
      if (dialog) {
        if (!isWorkspaceOverlay(dialog) || !primaryKey(event) || event.altKey || (isMac() && event.ctrlKey)) return;
        const id = event.shiftKey ? key === 'f' && 'edit.searchEverything'
          : ({ k: 'edit.link', o: 'file.quickOpen', '/': 'help.shortcuts' } as Record<string, string>)[key];
        if (id) { event.preventDefault(); run(id); }
        return;
      }
      const textTarget = isTextInput(event.target);
      const auxiliary = isMac() ? event.ctrlKey && !event.metaKey && !event.altKey : event.ctrlKey && event.altKey;
      if (auxiliary && ['1', '2', '3', '4', '5', '6'].includes(key)) {
        event.preventDefault(); run(({ '1': 'view.notes', '2': 'view.pad', '3': 'view.map', '4': 'view.sidebarAttachments', '5': 'view.tags', '6': 'view.trash' } as Record<string, string>)[key]); return;
      }
      if (!primaryKey(event)) return;
      if (['backspace', 'delete'].includes(key) && !event.altKey && !event.shiftKey && !(event.metaKey && event.ctrlKey)) {
        if (textTarget || (state.focusContext !== 'tree' && state.focusContext !== 'canvas')) return;
        event.preventDefault(); run('file.delete'); return;
      }
      if (key === 'k' && !event.altKey && !event.shiftKey && textTarget && window.getSelection()?.isCollapsed === false && event.target instanceof HTMLElement && event.target.closest('.ax-note-editor')) return;
      if (['b', 'i', 'u', 'z', 'y'].includes(key) && !event.altKey && !event.shiftKey && textTarget) return;
      let combo = (event.altKey ? 'alt+' : '') + (event.shiftKey ? 'shift+' : '') + key;
      if (isMac() && event.ctrlKey) combo = 'ctrl+' + combo;
      const map: Record<string, string> = {
        n: 'file.newNote', 'alt+n': 'file.newPage', 'shift+n': 'file.newFolder', w: 'file.close', q: 'app.quit',
        'ctrl+alt+n': 'file.newQuickNote', 'alt+shift+n': 'file.newQuickNote',
        o: 'file.quickOpen', k: 'edit.link', 'shift+f': 'edit.searchEverything', 'alt+f': 'edit.searchNotes',
        f: 'edit.find', p: 'file.print', l: 'file.closeLocked', ',': 'app.settings', '/': 'help.shortcuts',
        '1': 'view.list', '2': 'view.gallery', '3': 'view.attachments', '4': 'view.map', '5': 'view.pad', '7': 'view.pages',
        '[': 'view.back', ']': 'view.forward', 'alt+arrowleft': 'view.back', 'alt+arrowright': 'view.forward',
        'alt+s': 'view.sidebar', 'alt+i': 'view.inspector', 'alt+d': 'view.focus', j: 'view.ai',
        'shift+t': 'format.title', 'shift+h': 'format.heading', 'shift+j': 'format.subheading', 'shift+b': 'format.body', 'shift+m': 'format.monostyled', 'shift+x': 'format.strikethrough',
        "'": 'format.quote', 'shift+l': 'format.checklist', 'alt+k': 'format.insertLink', 'alt+t': 'format.table',
        b: 'format.bold', i: 'format.italic', u: 'format.underline', z: 'edit.undo', 'shift+z': 'edit.redo', y: 'edit.redo',
      };
      const id = map[combo];
      if (id) { event.preventDefault(); run(id); }
    };
    const focus = (event: FocusEvent) => {
      if (!(event.target instanceof HTMLElement)) return;
      const container = event.target.closest<HTMLElement>('[data-workspace-focus]');
      const context = container?.dataset.workspaceFocus;
      if (context === 'tree' || context === 'sidebar' || context === 'editor' || context === 'canvas' || context === 'search' || context === 'dialog') useWorkspaceStore.getState().setFocusContext(context);
    };
    window.addEventListener('keydown', keydown);
    document.addEventListener('focusin', focus);
    return () => { window.removeEventListener('keydown', keydown); document.removeEventListener('focusin', focus); };
  }, []);
}
