import type { EpochSeconds, UUID } from './common';
import type { TextRun } from './document';

/** AexusCore/Models/BlockPageModels.swift; raw values are persisted unchanged. */
export type BlockColorTone =
  | 'default' | 'gray' | 'brown' | 'orange' | 'yellow'
  | 'green' | 'blue' | 'purple' | 'pink' | 'red';
export type BlockPageFontStyle = 'default' | 'serif' | 'mono';
export type BlockPageCoverPreset =
  | 'paper' | 'ocean' | 'sage' | 'dusk' | 'amber' | 'royal'
  | 'rose' | 'graphite' | 'sunset' | 'sand' | 'aurora' | 'midnight';
export type BlockCodeLanguage =
  | 'text' | 'swift' | 'python' | 'typescript' | 'javascript'
  | 'rust' | 'go' | 'sql' | 'json' | 'yaml' | 'html' | 'css'
  | 'shellscript' | 'markdown' | 'mermaid';
export type SlashCommandCategory = 'all' | 'basic' | 'layout' | 'database' | 'embeds' | 'advanced';
export type PageBlockType =
  | 'paragraph' | 'heading1' | 'heading2' | 'heading3' | 'todo'
  | 'bulletList' | 'numberedList' | 'toggle' | 'callout' | 'quote'
  | 'codeBlock' | 'equation' | 'divider' | 'columnList' | 'subpageLink'
  | 'syncedBlock' | 'inlineDatabase' | 'mindMapEmbed' | 'tableOfContents'
  | 'bookmark' | 'simpleTable';

export interface PageColumn {
  id: UUID;
  widthRatio: number;
  blocks: PageBlock[];
}

export interface PageBlock {
  id: UUID;
  type: PageBlockType;
  text: string;
  calloutIcon: string;
  codeLanguage: string;
  richRuns: TextRun[];
  isChecked: boolean;
  isExpanded: boolean;
  showLineNumbers: boolean;
  wrapCode: boolean;
  indentLevel: number;
  colorTone: BlockColorTone;
  textColorTone: BlockColorTone;
  columns: PageColumn[];
  children: PageBlock[];
  targetPageId?: UUID | null;
  syncedSourceId?: UUID | null;
  inlineDatabaseId?: UUID | null;
  embeddedEntityId?: UUID | null;
  embeddedDocumentId?: UUID | null;
  embeddedPageIndex?: number | null;
  bookmarkURL?: string | null;
  /** simpleTable uses tableRowsJSON (JSON text) and tableHasHeaderRow ("1"/"0"). */
  metadata: Record<string, string>;
}

export interface BlockPageMetadata {
  id: UUID;
  parentPageId?: UUID | null;
  /** Mixed-tree fields supplied by the core API, separate from block document JSON. */
  parentNoteId?: UUID | null;
  pageTrashRootId?: UUID | null;
  folderId?: UUID | null;
  linkedNoteId?: UUID | null;
  title: string;
  icon: string;
  coverStyle?: string | null;
  isFavorite: boolean;
  isTemplate: boolean;
  isFullWidth: boolean;
  isDeleted: boolean;
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export interface BlockPage extends BlockPageMetadata {
  blocks: PageBlock[];
  /** _fontStyle, _smallText, _description and _syncedSource are native property keys. */
  properties: Record<string, string>;
}

/** Native summary plus body-free computed fields exposed by pages.list. */
export interface BlockPageSummary extends BlockPageMetadata {
  isSyncedSource?: boolean;
  properties?: Record<string, string>;
  snippet?: string;
  plainText?: string;
  stats?: BlockPageStats;
  headings?: BlockHeadingOutlineItem[];
}

export interface BlockHeadingOutlineItem {
  id: UUID;
  level: number;
  title: string;
}

export interface BlockPageStats {
  words: number;
  characters: number;
  readingMinutes: number;
  blockCount: number;
  todoCompleted: number;
  todoTotal: number;
}

export interface BlockPageTreeNode {
  page: BlockPage;
  children: BlockPageTreeNode[];
}

export interface SyncedBlockReference {
  sourceId: UUID;
  pageId: UUID;
  blockId: UUID;
  pageTitle: string;
  pageIcon: string;
}

/** Editor-only navigation state; no additional fields are written to PageBlock. */
export interface FlattenedBlockEntry {
  block: PageBlock;
  parentBlockId?: UUID | null;
  columnId?: UUID | null;
  depth: number;
  siblingIndex: number;
}

export type BlockInsertPosition = 'before' | 'after' | 'insideEnd';
export type BlockMoveDirection = 'up' | 'down';
export type BlockDropEdge = 'above' | 'below';
