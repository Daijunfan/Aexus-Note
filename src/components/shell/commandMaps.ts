import { NATIVE_EDITOR_MENU_COMMANDS } from '../editor/commands';
import { TEXT_COLORS } from '../editor/model';
import type { EditorCommandName } from '../editor/types';
import type { ShellCommand } from './useShellCommands';

/** Shared menu-ID -> NoteEditor command mapping used by main, detached and quick-note windows. */
export const EDITOR_MENU_COMMANDS = NATIVE_EDITOR_MENU_COMMANDS;

const HIGHLIGHT_MENU_COLORS = ['purple', 'pink', 'orange', 'mint', 'blue', 'none'] as const;
const DATABASE_MENU_VIEWS = ['Table', 'Board', 'List'] as const;
const TEXT_COLOR_MENU_NAMES = ['graphite', 'red', 'orange', 'amber', 'green', 'teal', 'blue', 'indigo', 'purple', 'pink'] as const;
const TEXT_COLOR_ALIASES: Readonly<Record<string, string>> = { red: 'crimson', orange: 'coral', green: 'emerald', blue: 'cobalt', pink: 'rose' };

/** Populate standard editor, formatting, highlight, database, and text color menu handlers. */
export function assignEditorCommandHandlers(
  handlers: Record<string, ShellCommand>,
  command: (name: EditorCommandName, value?: unknown) => boolean,
  options: { swallowUnhandledUndoRedo?: boolean } = {},
): void {
  for (const [id, name] of Object.entries(EDITOR_MENU_COMMANDS)) {
    handlers[id] = () => {
      const active = document.activeElement;
      if ((name === 'undo' || name === 'redo') && active instanceof HTMLElement && /^(INPUT|TEXTAREA)$/.test(active.tagName)) {
        document.execCommand(name);
        return true;
      }
      const handled = command(name);
      if (!handled && options.swallowUnhandledUndoRedo && (name === 'undo' || name === 'redo')) return true;
      return handled;
    };
  }
  for (const color of HIGHLIGHT_MENU_COLORS) {
    handlers['format.highlight.' + color] = () => command('highlight', color === 'none' ? null : color);
  }
  for (const view of DATABASE_MENU_VIEWS) {
    handlers['format.database' + view] = () => command('database', view.toLowerCase());
  }
  for (const color of TEXT_COLOR_MENU_NAMES) {
    const key = TEXT_COLOR_ALIASES[color] ?? color;
    handlers['format.color.' + color] = () => command('textColor', TEXT_COLORS.find((item) => item[0] === key)?.[2]);
  }
  handlers['format.color.default'] = () => command('textColor', null);
  handlers['format.color.custom'] = () => command('format');
}

/** Global workspace commands forwarded to the main window from secondary windows. */
export const SECONDARY_MAIN_COMMANDS = [
  'file.newNote', 'file.newPage', 'file.newQuickNote', 'file.newFolder', 'file.newSmartFolder', 'file.fromTemplate', 'file.quickOpen',
  'file.import', 'file.importFolder', 'file.exportAll', 'file.backup', 'file.restore',
  'app.settings', 'edit.searchNotes', 'edit.searchEverything',
  'view.notes', 'view.pages', 'view.pad', 'view.map', 'view.tags', 'view.attachments', 'view.sidebarAttachments', 'view.trash',
  'view.sidebar', 'view.inspector', 'view.focus', 'view.list', 'view.gallery',
  'window.quickNote', 'help.shortcuts', 'help.welcome', 'help.loadShowcase',
] as const;

/** Global commands forwarded from Settings to native menu routing (matching src-tauri/src/menu.rs). */
export const SETTINGS_FORWARDED_COMMANDS = [
  'file.quickOpen', 'file.newNote', 'file.newPage', 'file.newQuickNote', 'file.fromTemplate',
  'file.newFolder', 'file.newSmartFolder', 'file.import', 'file.importFolder',
  'file.exportAll', 'file.backup', 'file.restore', 'file.closeLocked',
  'window.quickNote', 'help.welcome', 'help.shortcuts', 'help.loadShowcase',
  'edit.link', 'edit.searchNotes', 'edit.searchEverything',
  'view.list', 'view.gallery', 'view.attachments', 'view.sidebarAttachments', 'view.map',
  'view.pages', 'view.pad', 'view.notes', 'view.tags', 'view.trash',
  'view.language.system', 'view.language.zhHans', 'view.language.en',
] as const;
