import type { Base64Data, EpochSeconds, HexColor, UUID } from './common';
import type { NoteDocument, TaskPriority } from './document';

export type NoteSortOption = 'manual' | 'dateEdited' | 'dateCreated' | 'title';
export type SortDirection = 'ascending' | 'descending';

/** Body-free metadata projection from AexusCore/Models/NoteSummary.swift. */
export interface NoteSummary {
  id: UUID;
  folderId: UUID;
  title: string;
  snippet: string;
  isPinned: boolean;
  isLocked: boolean;
  isQuickNote: boolean;
  isDeleted: boolean;
  deletedAt?: EpochSeconds | null;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
  tags: string[];
  hasChecklist: boolean;
  hasAttachments: boolean;
  hasTables: boolean;
  hasSketches: boolean;
  hasLinks: boolean;
  hasMath: boolean;
  wordCount: number;
  characterCount: number;
  thumbnailAttachmentId?: UUID | null;
  sortOrder: number;
  /** Mixed-tree placement projected by the core API. */
  parentNoteId?: UUID | null;
  parentPageId?: UUID | null;
  pageTrashRootId?: UUID | null;
  plainText?: string;
}

export interface Note extends NoteSummary {
  /** Core returns null for locked/redacted notes until the session is unlocked. */
  document: NoteDocument | null;
  plainText: string;
  isUnlocked?: boolean;
  isRedacted?: boolean;
  outgoingLinks?: NoteLink[];
  backlinks?: NoteLink[];
}

export interface Folder {
  id: UUID;
  name: string;
  parentId?: UUID | null;
  icon: string;
  colorHex?: HexColor | null;
  sortOrder: number;
  sortPreference?: NoteSortOption | null;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export type AttachmentKind = 'image' | 'pdf' | 'audio' | 'sketch' | 'file';
export interface Attachment {
  id: UUID;
  noteId: UUID;
  kind: AttachmentKind;
  filename: string;
  mimeType: string;
  utTypeIdentifier?: string | null;
  byteSize: number;
  relativePath: string;
  ocrText?: string | null;
  createdAt: EpochSeconds;
}

export interface NoteLink {
  sourceNoteId: UUID;
  targetNoteId: UUID;
  targetTitle: string;
  contextSnippet: string;
  /** Current visible neighbor on scoped reads (note.get, note.links, note.backlinks). */
  relatedTitle?: string;
  relatedFolderId?: UUID;
}

/** Native Codable representation; a history endpoint may provide a separate hydrated document. */
export interface NoteVersion {
  id: UUID;
  noteId: UUID;
  title: string;
  documentJSON: Base64Data;
  plainText: string;
  reason: string;
  createdAt: EpochSeconds;
}

export interface NoteTemplate {
  id: UUID;
  name: string;
  icon: string;
  description: string;
  document: NoteDocument;
  isBuiltIn: boolean;
  attachments?: Attachment[] | null;
}

export type SmartMatchMode = 'all' | 'any';
export type ChecklistFilter = 'any' | 'hasUnchecked' | 'allChecked';
export type SmartFolderRule =
  | { tag: { _0: string } }
  | { createdWithinDays: { _0: number } }
  | { editedWithinDays: { _0: number } }
  | { checklist: { _0: ChecklistFilter } }
  | { hasAttachments: { _0?: AttachmentKind | null } }
  | { inFolder: { _0: UUID } }
  | { isPinned: { _0: boolean } }
  | { isLocked: { _0: boolean } }
  | { isQuickNote: { _0: boolean } }
  | { hasLinks: { _0: boolean } }
  | { textContains: { _0: string } };

export interface SmartFolder {
  id: UUID;
  name: string;
  icon: string;
  matchMode: SmartMatchMode;
  rules: SmartFolderRule[];
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export interface TaskCategory {
  id: UUID;
  name: string;
  icon: string;
  colorHex: HexColor;
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export interface IndexedNoteTask {
  noteId: UUID;
  folderId?: UUID | null;
  noteTitle: string;
  paragraphId: UUID;
  title: string;
  indentLevel: number;
  isChecked: boolean;
  completedAt?: EpochSeconds | null;
  dueDate?: EpochSeconds | null;
  hasTime: boolean;
  priority: TaskPriority;
  isFlagged: boolean;
  categoryId?: UUID | null;
  sortOrder: number;
}
