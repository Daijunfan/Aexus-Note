import type { Dispatch, SetStateAction } from 'react';
import type { LibraryData } from './model';
import type { WorkspaceSection } from '../../types';

export interface SidebarFilter {
  attachmentKind?: string | null;
  trashKind?: 'notes' | 'notion' | null;
}
export interface SidebarCreationDestination { folderId?: string; parent?: { kind: 'notes' | 'notion'; id: string } | null }
export interface SidebarProps {
  library: LibraryData;
  onLibraryChange: Dispatch<SetStateAction<LibraryData>>;
  section: WorkspaceSection;
  selectedId: string | null;
  attachmentKind?: string | null;
  revision: number;
  defaultSort?: string;
  sortDirection?: string;
  newNoteStartsWith?: string;
  noteQuery: string;
  noteSearchIds: ReadonlySet<string> | null;
  onNoteQueryChange: (query: string) => void;
  onNoteDestinationChange: (title: string) => void;
  onSelect: (id: string, kind?: string) => void;
  onReserveSectionIntent?: () => () => boolean;
  onSectionChange: (section: WorkspaceSection, options?: { canCommit?: () => boolean; onCommit?: () => void; intentGuard?: () => boolean }) => void;
  onError?: (message: string) => void;
  onChanged?: () => void;
  onBeforeMutation?: () => Promise<void>;
  onCreationDestinationChange?: (destination: SidebarCreationDestination) => void;
  onFilterChange?: (filter: SidebarFilter) => void;
  onVisibleNotesChange?: (noteIds: string[]) => void;
}
