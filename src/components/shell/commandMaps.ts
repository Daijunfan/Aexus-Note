import { NATIVE_EDITOR_MENU_COMMANDS } from '../editor/commands';

/** Shared menu-ID -> NoteEditor command mapping used by main, detached and quick-note windows. */
export const EDITOR_MENU_COMMANDS = NATIVE_EDITOR_MENU_COMMANDS;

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
