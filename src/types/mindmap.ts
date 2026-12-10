import type { EpochSeconds, HexColor, UUID } from './common';

/** AexusCore/Models/MindMapModels.swift. */
export type MindMapStructure =
  | 'mindMap' | 'logicChart' | 'braceMap' | 'orgChart' | 'treeChart' | 'timeline' | 'fishbone';
export type MindMapMarker =
  | 'priority1' | 'priority2' | 'priority3' | 'priority4' | 'priority5'
  | 'task0' | 'task25' | 'task50' | 'task75' | 'task100'
  | 'star' | 'flag' | 'idea' | 'fire' | 'heart' | 'question' | 'warning' | 'check';
export type MindMapNodeShape = 'roundedRect' | 'capsule' | 'rectangle' | 'underline' | 'diamond' | 'hexagon';
export type MindMapBranchSide = 'auto' | 'left' | 'right';
export interface MindMapPoint {
  x: number;
  y: number;
}
export interface MindMapNodeTaskInfo {
  startDate: EpochSeconds;
  endDate: EpochSeconds;
  /** Integer percentage, 0 through 100. */
  progress: number;
  assignee: string;
  isMilestone: boolean;
}
export interface MindMapNodeModel {
  id: UUID;
  parentId?: UUID | null;
  title: string;
  noteText: string;
  quoteText?: string | null;
  sourcePageIndex?: number | null;
  marker?: MindMapMarker | null;
  stickerRaw?: string | null;
  labels: string[];
  /** Historical field name; stores a MindMapNodeShape raw value. */
  shapeHex?: string | null;
  colorHex?: HexColor | null;
  hyperlinkURL?: string | null;
  equationLatex?: string | null;
  calloutText?: string | null;
  isCollapsed: boolean;
  sortOrder: number;
  preferredSide: MindMapBranchSide;
  floatingPosition?: MindMapPoint | null;
  taskInfo?: MindMapNodeTaskInfo | null;
  linkedNoteId?: UUID | null;
  linkedStudyDocumentId?: UUID | null;
  linkedStudyExcerptId?: UUID | null;
  linkedBlockPageId?: UUID | null;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
export interface MindMapBoundary {
  id: UUID;
  rootNodeId: UUID;
  nodeIds: UUID[];
  title: string;
  colorHex: HexColor;
  isDashed: boolean;
}
export interface MindMapSummary {
  id: UUID;
  parentNodeId: UUID;
  targetNodeIds: UUID[];
  title: string;
  colorHex: HexColor;
}
export interface MindMapRelationship {
  id: UUID;
  sourceNodeId: UUID;
  targetNodeId: UUID;
  label: string;
  colorHex: HexColor;
  bendOffset: MindMapPoint;
  isDashed: boolean;
}
export interface MindMapAnnotationsPayload {
  boundaries: MindMapBoundary[];
  summaries: MindMapSummary[];
  relationships: MindMapRelationship[];
  lineStyleRaw: string;
  branchColorModeRaw: string;
  fontFamilyRaw: string;
  numberingStyleRaw: string;
  branchWeightRaw: string;
  showDotGrid: boolean;
  showMiniMap: boolean;
  directionRaw?: string | null;
}
export interface MindMapDocument {
  id: UUID;
  title: string;
  icon: string;
  folderId?: UUID | null;
  structureRaw: string;
  themeId: string;
  rootNodeId: UUID;
  nodes: MindMapNodeModel[];
  annotations: MindMapAnnotationsPayload;
  linkedStudyDocId?: UUID | null;
  linkedNoteId?: UUID | null;
  isFavorite: boolean;
  nodeCount: number;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
}
export interface MindMapDocumentSummary {
  id: UUID;
  title: string;
  icon: string;
  folderId?: UUID | null;
  structureRaw: string;
  themeId: string;
  linkedStudyDocId?: UUID | null;
  linkedNoteId?: UUID | null;
  isFavorite: boolean;
  createdAt: EpochSeconds;
  updatedAt: EpochSeconds;
  storedNodeCount: number;
}
