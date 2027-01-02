import type { NodeFlowOrigin } from '../../store/navigation';
import type { NoteActionTarget } from '../common/models';

export interface PadDiagram {
  id: string;
  title: string;
  xmlContent: string;
  xmlInspectionError?: string | null;
  xmlUnavailableForPrivacy?: boolean;
  folderId?: string | null;
  padFolderId?: string | null;
  pairedNoteId?: string | null;
  pairedNoteTitle?: string | null;
  parentDiagramId?: string | null;
  padKind?: 'drawio' | 'code';
  diagramType?: string | null;
  codeSource?: string | null;
  icon?: string;
  accentHex?: string;
  svgPreview?: string | null;
  isPinned: boolean;
  autoBindNewNodes: boolean;
  syncEdgesToNoteLinks: boolean;
  nodeCount: number;
  edgeCount: number;
  pageCount: number;
  sortOrder?: number;
  createdAt?: number;
  updatedAt?: number;
  [key: string]: unknown;
}

/** Only the stored core projection can authorize mounting an existing canvas. */
export function isPadUnavailable(diagram: PadDiagram | null): boolean {
  return Boolean(diagram?.xmlInspectionError || diagram?.xmlUnavailableForPrivacy);
}

export interface NoteElementRef {
  elementKind: 'text' | 'image';
  elementId: string;
  label: string;
  preview: string;
  style?: string;
  attachmentId?: string;
  mimeType?: string;
}

export interface PadElementBinding {
  id: string;
  diagramId: string;
  diagramTitle: string;
  pageId: string;
  cellId: string;
  cellLabel: string;
  subDiagramId: string | null;
  subDiagramTitle: string | null;
  subDiagramKind: string | null;
  subDiagramType: string | null;
  noteId: string;
  elementKind: NoteElementRef['elementKind'];
  elementId: string;
  elementLabel: string;
  elementExists: boolean;
  noteLocked?: boolean;
  updatedAt: number;
}

export type PadElementInput = Pick<PadElementBinding, 'diagramId' | 'cellId' | 'noteId' | 'elementKind' | 'elementId'>
  & Partial<Pick<PadElementBinding, 'pageId' | 'cellLabel' | 'subDiagramId' | 'elementLabel'>>;

export interface PadBinding {
  diagramId?: string;
  pageId: string;
  pageName: string;
  cellId: string;
  cellLabel: string;
  noteId: string;
  updatedAt?: number;
}

export interface PadBindingTarget {
  aexusLinkTarget?: string;
  cellId: string;
  pageId: string;
  noteId?: string;
  plainTitle: string;
  unbind?: boolean;
}

export interface PadPage { id: string; name: string; index: number }
export interface PadFloatingNoteTarget { noteId: string; cellId?: string; shapeLabel?: string; pageId?: string }
export type PadTool = 'select' | 'pan' | 'connect';
export type PadShape = 'roundedCard' | 'rectangle' | 'pill' | 'diamond' | 'circle' | 'database' | 'text' | 'container' | 'parallelogram' | 'hexagon' | 'cloud' | 'document' | 'actor' | 'queue' | 'callout';

export interface PadSelection {
  arrange: readonly string[];
  selectionCount: number;
  cellId?: string;
  noteId?: string;
  aexusLinkTarget?: string;
  hasLiveBoundNote: boolean;
  plainTitle: string;
  isVertex: boolean;
  isEdge: boolean;
  fillColor: string;
  strokeColor: string;
  strokeWidth: number;
  isDashed: boolean;
  isRounded: boolean;
  edgeRouting: string;
}

export const emptySelection: PadSelection = {
  arrange: [], selectionCount: 0, hasLiveBoundNote: false, plainTitle: '',
  isVertex: false, isEdge: false, fillColor: '#FFFFFF', strokeColor: '#CBD5E1',
  strokeWidth: 1.6, isDashed: false, isRounded: true, edgeRouting: 'orthogonal',
};

export interface PadSnapshot {
  diagramId: string;
  xmlContent: string;
  svgPreview?: string;
  nodeCount: number;
  edgeCount: number;
  pageCount: number;
  bindings: PadBinding[];
  directedEdges: Array<{sourceNoteId: string; targetNoteId: string; label: string}>;
}

export interface PadNoteSummary {
  id: string;
  title: string;
  folderId?: string | null;
  snippet?: string;
  updatedAt?: number;
  createdAt?: number;
  document?: unknown;
  isLocked?: boolean;
  isUnlocked?: boolean;
  isRedacted?: boolean;
  isDeleted?: boolean;
  hasChecklist?: boolean;
  hasTables?: boolean;
  hasSketches?: boolean;
  hasAttachments?: boolean;
  hasMath?: boolean;
  [key: string]: unknown;
}

export interface DrawioEvent {
  type: string;
  payload: Record<string, unknown>;
  ts?: number;
}

export type DrawioMethod =
  | 'loadDiagram' | 'setLanguage' | 'setDiagramPreferences' | 'setChromeStyle'
  | 'setGridPreferences' | 'setToolMode' | 'insertQuickShape' | 'performCommand'
  | 'selectPageById' | 'insertNewPage' | 'duplicateCurrentPage' | 'renamePageById'
  | 'removePageById' | 'setZoomScale' | 'updateSelectionStyle' | 'applyStylePreset'
  | 'alignOrDistributeSelection' | 'runAutoLayout' | 'editCellLabel'
  | 'bindCellToExistingNote' | 'unbindCell' | 'unbindNotesFromAllPages'
  | 'insertNotesOnCanvas' | 'autoBindAllUnboundPrimaryVertices'
  | 'syncNoteMetadataOverlays' | 'updateNoteTitleFromNative' | 'redactLockedNotesAcrossAllPages'
  | 'focusAndSelectCell' | 'spotlightTarget' | 'flushSnapshotNow' | 'restoreSnapshotDirty'
  | 'captureCurrentSvgPreview' | 'exportRasterPng' | 'getTopologicalWalkthroughSteps'
  | 'projectNoteSpecOntoCell' | 'expandDownstreamChildren'
  | 'setAdvancedShapesDrawerVisible' | 'toggleAdvancedShapesDrawer' | 'fitCanvas' | 'isComposing';

export type Translate = (chinese: string, english: string) => string;

export interface PadWorkspaceProps {
  selectedId?: string | null;
  onSelect?: (id: string | null) => void;
  onOpenNote?: (id: string, origin?: NodeFlowOrigin) => void;
  onSplitVisibilityChange?: (visible: boolean) => void;
  onCodeDiagramModeChange?: (isCodeDiagram: boolean) => void;
  onActionNoteChange?: (note: NoteActionTarget | null) => void;
  isActive?: boolean;
  getTemplateFolderId?: () => Promise<string | null | undefined>;
}

export function normId(id?: string | null): string { return id?.trim().toUpperCase() ?? ''; }

export function record(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

export function stringValue(value: unknown, fallback = ''): string { return typeof value === 'string' ? value : fallback; }
export function numberValue(value: unknown, fallback = 0): number { return typeof value === 'number' && Number.isFinite(value) ? value : fallback; }
export function errorMessage(error: unknown): string { return error instanceof Error ? error.message : String(error); }
export function isPrivateNote(note: PadNoteSummary): boolean { return note.isDeleted === true || note.isRedacted === true || (note.isLocked === true && note.isUnlocked !== true); }

