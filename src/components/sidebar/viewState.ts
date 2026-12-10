import type { NoteScope } from './model';

/** Session-only presentation state; never stores document bodies or attachments. */
export interface TreeSidebarViewState {
  scope: NoteScope;
  noteScope: Exclude<NoteScope, 'tree'>;
  query: string;
  showTreeSearch: boolean;
  /** User-opened branches only. An external reveal is local to the current selection. */
  expanded: string[];
  focused: string | null;
}
export interface TagsSidebarViewState {
  selectedTags: string[];
  selectedFolderId: string | null;
  query: string;
}
