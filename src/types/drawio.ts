import type { EpochSeconds, HexColor, UUID } from './common';
import type { NoteDocument } from './document';

/** AexusCore/Models/DrawioModels.swift. Pad folders are independent of Notes folders. */
export interface DrawioFolder {
  id: UUID;
  name: string;
  parentId?: UUID | null;
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}

export interface DrawioSummary {
  id: UUID;
  /** Ordinary Notes folder membership. */
  folderId?: UUID | null;
  /** Dedicated Pad folder membership, exposed by the core API. */
  padFolderId?: UUID | null;
  parentDiagramId?: UUID | null;
  childDiagramIds?: UUID[];
  padKind?: 'drawio' | 'code';
  diagramType?: string | null;
  codeSource?: string | null;
  title: string;
  icon: string;
  accentHex: HexColor;
  svgPreview?: string | null;
  isPinned: boolean;
  autoBindNewNodes: boolean;
  syncEdgesToNoteLinks: boolean;
  nodeCount: number;
  edgeCount: number;
  pageCount: number;
  sortOrder: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
export interface DrawioDiagram extends DrawioSummary {
  /** Entire multi-page mxfile/XML document, retaining cell IDs and unknown attributes. */
  xmlContent: string;
}

export interface DrawioNodeBinding {
  diagramId: UUID;
  noteId: UUID;
  pageId: string;
  pageName: string;
  cellId: string;
  cellLabel: string;
  updatedAt: EpochSeconds;
}
export interface DrawioDetachedNote {
  id: UUID;
  diagramId: UUID;
  title: string;
  document: NoteDocument;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
export interface DrawioNoteBacklink {
  diagramId: UUID;
  noteId: UUID;
  diagramTitle: string;
  diagramIcon: string;
  diagramAccentHex: HexColor;
  pageId: string;
  pageName: string;
  cellId: string;
  cellLabel: string;
  svgPreview?: string | null;
  updatedAt: EpochSeconds;
}
export interface DrawioDirectedNoteEdge {
  sourceNoteId: UUID;
  targetNoteId: UUID;
  label: string;
}
export interface DrawioNotePair {
  sourceNoteId: UUID;
  targetNoteId: UUID;
}
export interface DrawioNoteOverlayMetadata {
  noteId: UUID;
  title: string;
  snippet: string;
  folderName: string;
  folderColorHex: HexColor;
  tags: string[];
  wordCount: number;
  checklistDone: number;
  checklistTotal: number;
  hasMath: boolean;
  hasTables: boolean;
  hasAttachments: boolean;
  isPinned: boolean;
  isLocked: boolean;
  isRedacted: boolean;
  isDeleted: boolean;
}
export interface DrawioSpotlightTarget {
  token: UUID;
  diagramId: UUID;
  pageId?: string | null;
  cellId?: string | null;
  noteId?: UUID | null;
}
export interface DrawioPageSummary {
  id: string;
  name: string;
  index: number;
}

export type DrawioEditorChromeStyle = 'compactClean' | 'minimalFloating' | 'classicFull';
export type DrawioExportScale = 1 | 2 | 3;
export type DrawioCanvasLanguage = 'system' | 'zh' | 'en';
export type DrawioFlowDirection = 'LR' | 'TB';
export type DrawioShortcutAction =
  | 'toggleSplitStudio' | 'newDiagram' | 'openTemplateGallery' | 'toggleHeatmap'
  | 'toggleWalkthrough' | 'autoLayoutLR' | 'synthesizeToNote' | 'openPreferences';
/** RawRepresentable Codable integer: command=1, shift=2, option=4, control=8. */
export type DrawioKeyModifiers = number;
export interface DrawioKeyBinding {
  key: string;
  modifiers: DrawioKeyModifiers;
}
export interface DrawioStudioPreferences {
  chromeStyle: DrawioEditorChromeStyle;
  showGrid: boolean;
  defaultAutoBindNewNodes: boolean;
  defaultSyncEdgesToNoteLinks: boolean;
  transparentExportBackground: boolean;
  gridSize: number;
  canvasLanguage: DrawioCanvasLanguage;
  defaultFlowDirection: DrawioFlowDirection;
  exportScale: DrawioExportScale;
  /** Missing entries are explicitly disabled shortcuts. */
  shortcuts: Partial<Record<DrawioShortcutAction, DrawioKeyBinding>>;
}

export type DrawioBuiltInTemplate =
  | 'blankCanvas' | 'scientificPipeline' | 'multiAgentDAG'
  | 'layeredSystemArchitecture' | 'researchPaperMethodology' | 'swimlaneProtocol';
