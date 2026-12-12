import type { HexColor, UUID } from './common';
import type { DrawioPageSummary } from './drawio';
import type { MindMapBranchSide, MindMapMarker, MindMapStructure } from './mindmap';

/** AexusCore/Engines/CanvasDSLModels.swift: the aexus-canvas v1 document format. */
export type CanvasDSLKind = 'mindmap' | 'diagram';
export type CanvasDSLDirection = 'LR' | 'TB' | 'RL' | 'BT';
export type CanvasDSLDiagnosticSeverity = 'error' | 'warning';
export interface CanvasDSLDiagnostic {
  /** Line and column are both one-based. */
  line: number;
  column: number;
  severity: CanvasDSLDiagnosticSeverity;
  message: string;
}
export interface CanvasDSLRect {
  x: number;
  y: number;
  width: number;
  height: number;
  /** Draw.io relative geometry uses fractions of the parent size, plus pixel offsets. */
  relative?: boolean | null;
  offsetX?: number | null;
  offsetY?: number | null;
}
export interface CanvasDSLTaskSchedule {
  /** DSL scheduling uses ISO date text; persistent MindMap task dates use epoch seconds. */
  startDateISO?: string | null;
  endDateISO?: string | null;
  progress?: number | null;
  assignee?: string | null;
  isMilestone: boolean;
}
export interface CanvasDSLNode {
  /** DSL identifiers are strings, not necessarily UUIDs. */
  id: string;
  cellId?: string | null;
  parentId?: string | null;
  title: string;
  noteText: string;
  quoteText?: string | null;
  sourcePageIndex?: number | null;
  shape?: string | null;
  colorHex?: HexColor | null;
  fillHex?: HexColor | null;
  strokeHex?: HexColor | null;
  fontColorHex?: HexColor | null;
  marker?: MindMapMarker | null;
  stickerRaw?: string | null;
  labels: string[];
  hyperlinkURL?: string | null;
  equationLatex?: string | null;
  calloutText?: string | null;
  isCollapsed: boolean;
  isFloating: boolean;
  preferredSide: MindMapBranchSide;
  schedule?: CanvasDSLTaskSchedule | null;
  frame?: CanvasDSLRect | null;
  styleRaw?: string | null;
  linkedNoteId?: UUID | null;
  linkedNoteTitle?: string | null;
  linkedStudyDocumentId?: UUID | null;
  linkedStudyExcerptId?: UUID | null;
  linkedBlockPageId?: UUID | null;
  pageId?: string | null;
  children: CanvasDSLNode[];
}
export interface CanvasDSLGroup {
  id: string;
  cellId?: string | null;
  /** A group can be nested in another group or an ordinary shape on the same page. */
  parentGroupId?: string | null;
  label: string;
  linkedNoteId?: UUID | null;
  linkedNoteTitle?: string | null;
  frame?: CanvasDSLRect | null;
  fillHex?: HexColor | null;
  strokeHex?: HexColor | null;
  styleRaw?: string | null;
  pageId?: string | null;
}
export interface CanvasDSLEdge {
  id: string;
  cellId?: string | null;
  parentId?: string | null;
  sourceId: string;
  targetId: string;
  label: string;
  colorHex?: HexColor | null;
  isDashed: boolean;
  arrow?: string | null;
  bendX?: number | null;
  bendY?: number | null;
  styleRaw?: string | null;
  pageId?: string | null;
}
export interface CanvasDSLBoundary {
  id: string;
  rootNodeId: string;
  nodeIds: string[];
  title: string;
  colorHex: HexColor;
  isDashed: boolean;
}
export interface CanvasDSLSummary {
  id: string;
  parentNodeId: string;
  targetNodeIds: string[];
  title: string;
  colorHex: HexColor;
}
export interface CanvasDSLDocument {
  version: number;
  kind: CanvasDSLKind;
  title: string;
  direction: CanvasDSLDirection;
  structure: MindMapStructure;
  themeId: string;
  lineStyleRaw: string;
  branchColorModeRaw: string;
  numberingStyleRaw: string;
  nodes: CanvasDSLNode[];
  groups: CanvasDSLGroup[];
  edges: CanvasDSLEdge[];
  boundaries: CanvasDSLBoundary[];
  summaries: CanvasDSLSummary[];
  pages: DrawioPageSummary[];
  linkedNoteId?: UUID | null;
  linkedStudyDocId?: UUID | null;
}
export interface CanvasDSLDiff {
  headerChanges: string[];
  addedNodeIds: string[];
  removedNodeIds: string[];
  modifiedNodeIds: string[];
  addedGroupIds: string[];
  removedGroupIds: string[];
  modifiedGroupIds: string[];
  addedEdgeIds: string[];
  removedEdgeIds: string[];
  modifiedEdgeIds: string[];
  annotationChanges: string[];
  /** Human-readable summary appended by the pure canvas API. */
  summary?: string;
}
export type CanvasDSLBuiltInTemplate =
  | 'architecture' | 'flowchart' | 'product-mindmap' | 'study-tree'
  | 'sequence' | 'erd' | 'swot' | 'okr' | 'roadmap';

/** Discussion/spec/canvas-api.md: no document is returned on a syntax error. */
export interface CanvasDSLParseResult {
  valid: boolean;
  document: CanvasDSLDocument | null;
  diagnostics: CanvasDSLDiagnostic[];
}
export interface CanvasDSLTemplateResult {
  document: CanvasDSLDocument;
  dsl: string;
}
export interface CanvasDSLDiagramCompileResult extends CanvasDSLTemplateResult {
  xml: string;
}
