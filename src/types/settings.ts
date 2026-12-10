import type { HexColor } from './common';
import type { ParagraphStyle } from './document';
import type { NoteSortOption, SortDirection } from './notes';

export type AppAppearance = 'system' | 'light' | 'dark';
export type AppLanguage = 'system' | 'zhHans' | 'en';

/** AexusCore/Models/NoteMetadataModels.swift; zoomScale is a ratio, not a percentage. */
export interface AppSettings {
  appearance: AppAppearance;
  accentColorHex: HexColor;
  defaultSort: NoteSortOption;
  sortDirection: SortDirection;
  groupByDate: boolean;
  newNoteStartsWith: ParagraphStyle;
  defaultFontSize: number;
  zoomScale: number;
  sortCheckedItemsToBottom: boolean;
  enableMarkdownShortcuts: boolean;
  enableMathNotes: boolean;
  showWordCountBar: boolean;
  useBiometricsForLockedNotes: boolean;
  autoLockMinutes: number;
  taskCompletionGraceDelay: number;
  language: AppLanguage;
}
