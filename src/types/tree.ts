import type { EpochSeconds, UUID } from './common';

/** Mixed Notes/Pages tree from AexusCore/Storage/PageTreeRepository.swift. */
export type PageTreeKind = 'notes' | 'notion';
export type PageTreeSiblingPosition = 'before' | 'after';
export interface PageTreeReference {
  kind: PageTreeKind;
  id: UUID;
}

export interface PageTreeEntry {
  reference: PageTreeReference;
  parent?: PageTreeReference | null;
  originalParent?: PageTreeReference | null;
  folderId: UUID;
  title: string;
  icon: string;
  isDeleted: boolean;
  sortOrder: number;
}

/** Core tree.list/trash.list projection, including native reference compatibility. */
export interface TreeNode extends PageTreeEntry {
  id: UUID;
  kind: PageTreeKind;
  ref: PageTreeReference;
  parent: PageTreeReference | null;
  originalParent: PageTreeReference | null;
  parentNoteId?: UUID | null;
  parentPageId?: UUID | null;
  pageTrashRootId?: UUID | null;
  isLocked: boolean;
  isPinned: boolean;
  isFavorite: boolean;
  snippet: string;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
export type TreeRef = PageTreeReference;
export type PageTreeItem = TreeNode;

export interface PageTreePlacement {
  reference: PageTreeReference;
  parent?: PageTreeReference | null;
  trashRootId?: UUID | null;
}
