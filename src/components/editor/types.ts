import type { ReactNode } from "react";

export type JsonRecord = Record<string, unknown>;
export type SegmentKind = "richText" | "noteBlocks" | "table" | "attachment" | "sketch" | "audio" | "bookmark" | "divider" | "database" | "drawioDiagram" | "latex";
export type ExternalBlockKind = "attachment" | "audio" | "database" | "drawioDiagram";
export type ParagraphStyle = "title" | "heading" | "subheading" | "body" | "monostyled" | "blockQuote" | "checklist" | "bulletList" | "dashedList" | "numberedList";
export interface NoteReference { id: string; title: string; folderName?: string }
export interface FormatAnchor { element: HTMLButtonElement; onOpenChange: (open: boolean) => void }
export interface TaskCategoryReference { id: string; name: string; colorHex?: string; icon?: string }
export interface AttachmentReference { id?: string; url: string; name?: string; mimeType?: string }
export interface CreatedAttachment { id: string; url?: string; name?: string; mimeType?: string }
export interface EmbedContext {
  kind: "database" | "drawioDiagram";
  id: string;
  segment: unknown;
  readOnly: boolean;
  /** Pass a replacement segment, or null to remove this embedded block. */
  onChange: (segment: unknown) => void;
}
export interface NoteEditorProps {
  noteId: string;
  document: unknown;
  revision?: number;
  onOpenEntity?: (id: string, kind: string) => void;
  onCatalogChange?: () => void;
  /** Native note subId: resolve a segment first, then a paragraph after content becomes available. */
  scrollTargetId?: string;
  readOnly?: boolean;
  fontSize?: number;
  zoom?: number;
  onChange: (document: unknown) => void;
  onOpenNote?: (id: string, subId?: string) => void;
  onError?: (message: string) => void;
  availableNotes?: readonly NoteReference[];
  availableTags?: readonly string[];
  taskCategories?: readonly TaskCategoryReference[];
  onCreateTaskCategory?: (name: string, icon: string, colorHex: string) => TaskCategoryReference | null | Promise<TaskCategoryReference | null>;
  onSelectTag?: (tag: string) => void;
  onCreateNote?: (title: string) => string | null | Promise<string | null>;
  onCreateAttachment?: (file: File) => Promise<CreatedAttachment>;
  resolveAttachment?: (id: string) => Promise<AttachmentReference | null>;
  onOpenEmbed?: (kind: "database" | "drawioDiagram", id: string) => void;
  renderEmbed?: (context: EmbedContext) => ReactNode;
  /** Runs inside the editor workspace write barrier; create the entity without nesting another barrier. */
  onRequestInsertBlock?: (kind: ExternalBlockKind, options?: { preferredViewType?: string }) => unknown | null | Promise<unknown | null>;
  enableMarkdownShortcuts?: boolean;
  enableMathNotes?: boolean;
  sortCheckedItemsToBottom?: boolean;
  className?: string;
}

export type EditorCommandName =
  | "bold" | "italic" | "underline" | "strike" | "strikethrough" | "inlineCode"
  | "title" | "heading" | "subheading" | "body" | "monostyled" | "quote"
  | "checklist" | "bullet" | "dashed" | "numbered" | "indent" | "outdent"
  | "noteBlocks" | "visualLink" | "bookmark" | "table" | "link" | "divider" | "latex" | "sketch" | "audio" | "attachment"
  | "database" | "drawioDiagram" | "find" | "undo" | "redo" | "focus"
  | "highlight" | "textColor" | "textColorPreview" | "clearFormatting" | "alignLeft" | "alignCenter" | "alignRight"
  | "fontIncrease" | "fontDecrease" | "fontReset" | "checkAll" | "uncheckAll" | "deleteChecked"
  | "collapseAll" | "expandAll" | "moveLineUp" | "moveLineDown" | "task" | "format";
export interface EditorCommandDetail {
  noteId: string;
  command: EditorCommandName;
  value?: unknown;
}
export interface EditorScrollDetail { noteId: string; paragraphId: string }
