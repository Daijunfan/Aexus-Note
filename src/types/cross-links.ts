import type { VisualLinkKind } from './document';
import type { EpochSeconds, UUID } from './common';

/** Persisted relation vocabulary, distinct from the five sidebar EntityKind values. */
export type CrossLinkEntityKind =
  | 'note' | 'blockPage' | 'workspaceDatabase' | 'workspaceItem'
  | 'mindMap' | 'mindMapNode' | 'drawioDiagram';
export type CrossLinkRelationType =
  | 'reference' | 'derivedFrom' | 'excerptSource' | 'embed'
  | 'synced' | 'compiledTo' | 'taskSync';
export interface CrossLinkEndpoint {
  kind: CrossLinkEntityKind;
  entityId: UUID;
  subId?: string | null;
}
export interface EntityCrossLink {
  id: UUID;
  sourceKind: CrossLinkEntityKind;
  sourceId: UUID;
  sourceSubId?: string | null;
  targetKind: CrossLinkEntityKind;
  targetId: UUID;
  targetSubId?: string | null;
  /** Native storage retains custom relation names as well as the known enum values. */
  relationType: string;
  createdAt: EpochSeconds;
}
export type CrossLinkDirection = 'outgoing' | 'incoming';
export interface ResolvedCrossLinkSummary {
  link: EntityCrossLink;
  direction: CrossLinkDirection;
  counterpart: CrossLinkEndpoint;
  title: string;
  subtitle: string;
  iconName: string;
  isRedactedLocked: boolean;
}

/** Parsed aexus:// navigation target; never stored as extra entity fields. */
export interface AexusEntityURI {
  kind: CrossLinkEntityKind;
  entityId: UUID;
  subId?: string | null;
  pageIndex?: number | null;
  drawioPageId?: string | null;
  title?: string | null;
}

export interface EntityPreviewRequest { kind: VisualLinkKind; id: UUID }
export interface EntityPreview extends EntityPreviewRequest {
  title: string;
  subtitle: string;
  badge: string;
  pageKind?: string;
  padKind?: 'drawio' | 'code';
  mapKind?: 'topology' | 'mindmap';
  skeletonKey?: string;
  previewSvg?: string;
  deleted: boolean;
}
export type MapNoteBinding =
  | { kind: 'none' }
  | { kind: 'note' | 'linkedNote'; noteId: UUID }
  | { kind: 'detachedMapNote'; mapNoteId: UUID };
export interface TopologyUpdateOptions { retainDetachedIds?: UUID[] }
export interface TopologyUpdateResult { prunedDetachedNoteIds: UUID[] }

export interface MapBindingRef {
  mapId: UUID;
  mapTitle: string;
  mapKind: 'topology' | 'mindmap';
  nodeId: string;
  nodeLabel: string;
  noteId: UUID;
}
export interface PairedPad {
  id: UUID;
  title: string;
  icon: string;
  accentHex: string;
  nodeCount: number;
  subDiagramCount: number;
}
interface PadCell {
  pageId: string;
  cellId: string;
  subDiagramId?: UUID | null;
  subDiagramTitle?: string | null;
  subDiagramKind?: string | null;
  subDiagramType?: string | null;
}
export interface PadCellRef extends PadCell {
  pageName: string;
  label: string;
  boundElementId?: string | null;
  boundElementKind?: 'text' | 'image' | null;
  boundElementLabel?: string | null;
}
export interface PadElement {
  elementKind: 'text' | 'image';
  elementId: string;
  elementLabel: string;
}
export interface PadElementBinding extends PadElement, PadCell {
  id: UUID;
  noteId: UUID;
  diagramId: UUID;
  diagramTitle: string;
  cellLabel: string;
  elementExists: boolean;
  noteLocked?: boolean;
  updatedAt: EpochSeconds;
}
export interface PadElementActions {
  pairedPad?: PairedPad | null;
  elementBindings?: readonly PadElementBinding[];
  onBindElement?: (element: PadElement, anchor: DOMRect) => void;
  onUnbindElement?: (binding: PadElementBinding) => void;
  onOpenPadCell?: (binding: PadElementBinding) => void;
}
export type OpenEntity = (id: string, kind: string, subId?: string) => void;
