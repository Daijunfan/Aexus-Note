import type { EpochSeconds, HexColor, DatabaseViewType, LegacyDatabaseViewType, UUID } from './common';

/** AexusCore/Models/DocumentModels.swift. Optional values may be absent or JSON null. */
export type HighlightColor = 'purple' | 'pink' | 'orange' | 'mint' | 'blue';
export type ParagraphStyle =
  | 'title' | 'heading' | 'subheading' | 'body' | 'monostyled'
  | 'blockQuote' | 'checklist' | 'bulletList' | 'dashedList' | 'numberedList';
export type ParagraphAlignment = 'leading' | 'center' | 'trailing';
export type TaskPriority = 0 | 1 | 2 | 3;

/** Swift's synthesized associated-value enum encoding must remain externally tagged. */
export type InlineLink =
  | { url: { _0: string } }
  | { note: { noteId: UUID; title: string } };

export interface TextRun {
  id: UUID;
  text: string;
  isBold: boolean;
  isItalic: boolean;
  isUnderline: boolean;
  isStrikethrough: boolean;
  isInlineCode: boolean;
  highlight?: HighlightColor | null;
  highlightHex?: HexColor | null;
  textColorHex?: HexColor | null;
  fontSizeDelta: number;
  link?: InlineLink | null;
  visualLink?: VisualLinkSegment | Omit<VisualLinkSegment, 'type' | 'id'> | null;
  tagName?: string | null;
  /** Calculated overlay; do not append it to persisted text. */
  mathResult?: string | null;
  latexExpression?: string | null;
}

export interface TaskMetadata {
  categoryId?: UUID | null;
  dueDate?: EpochSeconds | null;
  hasTime: boolean;
  priority: TaskPriority;
  isFlagged: boolean;
  completedAt?: EpochSeconds | null;
}

export interface RichParagraph {
  id: UUID;
  style: ParagraphStyle;
  runs: TextRun[];
  isChecked: boolean;
  indentLevel: number;
  isCollapsed: boolean;
  codeLanguage?: string | null;
  alignment: ParagraphAlignment;
  taskMeta?: TaskMetadata | null;
}

export interface TableData {
  rows: string[][];
  hasHeaderRow: boolean;
  columnWidths?: number[] | null;
}

export type SketchTool = 'pen' | 'marker' | 'highlighter';
export type SketchPaperStyle = 'blank' | 'lined' | 'grid' | 'dotted';
export type AttachmentDisplaySize = 'small' | 'large';

export interface SketchPoint {
  x: number;
  y: number;
  pressure: number;
}

export interface SketchStroke {
  id: UUID;
  tool: SketchTool;
  colorHex: HexColor;
  lineWidth: number;
  opacity: number;
  points: SketchPoint[];
}

export interface SketchPayload {
  strokes: SketchStroke[];
  paperStyle: SketchPaperStyle;
  previewAttachmentId?: UUID | null;
  canvasHeight: number;
}

export interface RichTextSegment {
  richText: { id: UUID; paragraphs: RichParagraph[] };
}
export interface TableSegment {
  table: { id: UUID; data: TableData };
}
export interface AttachmentSegment {
  attachment: { id: UUID; attachmentId: UUID; displaySize: AttachmentDisplaySize };
}
export interface SketchSegment {
  sketch: { id: UUID; sketchData: SketchPayload };
}
export interface AudioSegment {
  audio: { id: UUID; attachmentId: UUID; duration: number; transcript?: string | null };
}
export interface BookmarkSegment {
  bookmark: { id: UUID; url: string; title?: string | null; descriptionText?: string | null };
}
export interface DividerSegment {
  divider: { id: UUID };
}
export interface DatabaseSegment {
  database: { id: UUID; databaseId: UUID; preferredViewType?: LegacyDatabaseViewType | null; viewType?: DatabaseViewType; height?: number };
}
export interface DrawioDiagramSegment {
  drawioDiagram: { id: UUID; diagramId: UUID; caption?: string | null };
}
export interface LaTeXSegment {
  latex: { id: UUID; expression: string };
}

export type VisualLinkKind = 'note' | 'page' | 'pad' | 'diagram' | 'map' | 'mindmap';
export interface VisualLinkSegment {
  type: 'visualLink';
  id: UUID;
  targetKind: VisualLinkKind;
  targetId: UUID;
  displayMode?: 'card' | 'inline' | 'preview';
  title?: string;
  subtitle?: string;
}
export interface InlineDatabaseSegment {
  type: 'database';
  id: UUID;
  databaseId: UUID;
  viewType?: DatabaseViewType;
  height?: number;
}
export type ExtendedDocumentSegment =
  | VisualLinkSegment | InlineDatabaseSegment
  | { type: 'noteBlocks'; id: UUID; blocks: import('./pages').PageBlock[] }
  | { noteBlocks: { id: UUID; blocks: import('./pages').PageBlock[] } }
  | { type: 'toggle' | 'callout' | 'columns' | 'bookmark' | 'toc'; id: UUID;
      title?: string; text?: string; children?: DocumentSegment[]; [field: string]: unknown };

export type DocumentSegment =
  | ExtendedDocumentSegment
  | RichTextSegment | TableSegment | AttachmentSegment | SketchSegment | AudioSegment
  | BookmarkSegment | DividerSegment | DatabaseSegment | DrawioDiagramSegment | LaTeXSegment;

export interface NoteDocument {
  /** Native document version is 1; SQLite's schema version is independently 7. */
  schemaVersion: number;
  segments: DocumentSegment[];
}
