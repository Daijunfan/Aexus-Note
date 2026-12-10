import type { WorkspaceSection } from '../../types';

export interface SidebarFilter {
  attachmentKind?: string | null;
  trashKind?: 'notes' | 'notion' | null;
}
export interface SidebarCreationDestination { folderId?: string; parent?: { kind: 'notes' | 'notion'; id: string } | null }
export interface SidebarProps {
  section: WorkspaceSection;
  selectedId: string | null;
  attachmentKind?: string | null;
  revision: number;
  defaultSort?: string;
  sortDirection?: string;
  newNoteStartsWith?: string;
  onSelect: (id: string, kind?: string) => void;
  onSectionChange: (section: WorkspaceSection) => void;
  onError?: (message: string) => void;
  onChanged?: () => void;
  onBeforeMutation?: () => Promise<void>;
  onCreationDestinationChange?: (destination: SidebarCreationDestination) => void;
  onFilterChange?: (filter: SidebarFilter) => void;
  onVisibleNotesChange?: (noteIds: string[]) => void;
}
